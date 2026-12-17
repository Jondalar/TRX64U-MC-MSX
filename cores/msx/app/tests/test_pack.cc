// SPDX-License-Identifier: GPL-3.0-or-later
// S5 of the MSX core (docs/specs/msx-architecture.md 4.1, docs/specs/msx.md S5): the pack writer (app/lib/msxpack.cc, table app/lib/machines.inc) writes, byte for
// byte, the packs of MSX_MiSTer's own tools (the vendored createComp.py and createDev.py, run by app/tools/s5_oracle.py). Run from the repository root
// (ci/lint.sh does); needs python3.
//   S5.1  the table is the vendored tree's: `mkmachines.py --check` is green; 252 machines, the four out ones absent, C-BIOS first and built in
//   S5.2  every variant of s5_oracle.py (the 24 C-BIOS machines with the real files; every machine with generated stand-in ROMs of usual sizes, of odd sizes and
//         empty files, and with every third ROM not offered): each machine's pack equals the oracle's byte for byte, streamed in chunks of changing size; a pack
//         the oracle does not write is not written either (missing ROM: named with its file name and SHA1; error: the same refusal)
//   S5.3  both firmware packs (EN, JP), with all, some and none of the firmware ROMs offered, equal createDev.py's; the ROMs that are not offered are named
//   S5.4  a missing file is named: Sony HB-10's BIOS, by the name and the SHA1 its definition gives
//   S5.5  controls: one byte of an expected pack changed, two records of it swapped, one byte cut off, one byte of a firmware pack changed, a table file that
//         is not current: each is caught
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include <filesystem>
#include <fstream>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <vector>
#include "msxpack.h"

namespace fs = std::filesystem;
using namespace msxpack;

static int fails;
#define CHECK(c) do { const bool ok_ = (c); if (!ok_) printf("FAIL line %d: %s\n", __LINE__, #c); else printf("ok   line %d: %s\n", __LINE__, #c); fails += !ok_; } while (0)
#define CHECKV(c, ...) do { const bool ok_ = (c); if (!ok_) { printf("FAIL line %d: %s: ", __LINE__, #c); printf(__VA_ARGS__); printf("\n"); } fails += !ok_; } while (0)

typedef std::vector<uint8_t> Bytes;

static bool slurp(const std::string &path, Bytes &out)
{
    std::ifstream f(path, std::ios::binary);
    if (!f) return false;
    out.assign(std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>());
    return true;
}

// ---- the ROM files the writer is offered: index.txt of an oracle directory
struct Files {
    struct F { std::string path; uint32_t size; };
    std::map<std::string, uint32_t> by_sha1;     // -> index into list
    std::vector<F> list;
    std::set<std::string> hidden;                 // sha1s taken away for a control
    std::map<uint32_t, FILE *> open_;
    ~Files() { for (auto &p : open_) fclose(p.second); }
    bool load(const std::string &dir)
    {
        std::ifstream f(dir + "/index.txt");
        if (!f) return false;
        std::string line;
        while (std::getline(f, line)) {
            const size_t a = line.find(' '), b = line.find(' ', a + 1);
            if (a == std::string::npos || b == std::string::npos) return false;
            by_sha1[line.substr(0, a)] = (uint32_t)list.size();
            list.push_back({line.substr(b + 1), (uint32_t)strtoul(line.substr(a + 1, b - a - 1).c_str(), nullptr, 10)});
        }
        return true;
    }
};

static bool io_find(void *ctx, const char *, const char *sha1, uint32_t *size, uint32_t *token)
{
    Files *f = (Files *)ctx;
    auto it = f->by_sha1.find(sha1);
    if (it == f->by_sha1.end() || f->hidden.count(sha1)) return false;
    *token = it->second;
    *size = f->list[it->second].size;
    return true;
}

static uint32_t io_read(void *ctx, uint32_t token, uint32_t off, uint8_t *dst, uint32_t len)
{
    Files *f = (Files *)ctx;
    FILE *&fp = f->open_[token];
    if (!fp) fp = fopen(f->list[token].path.c_str(), "rb");
    if (!fp || fseek(fp, (long)off, SEEK_SET)) return 0;
    return (uint32_t)fread(dst, 1, len, fp);
}

static Io make_io(Files &f) { return Io{&f, io_find, io_read}; }

// the whole pack, read in chunks of the given sizes in turn
static bool drain(Writer &w, Bytes &out, const std::vector<uint32_t> &caps)
{
    std::vector<uint8_t> buf(70000);
    for (size_t i = 0;; i++) {
        const uint32_t cap = caps[i % caps.size()];
        const uint32_t n = writer_read(&w, buf.data(), cap);
        if (!n) break;
        out.insert(out.end(), buf.begin(), buf.begin() + n);
    }
    return !writer_error(&w);
}

// first difference of two byte strings, or -1
static long diff(const Bytes &a, const Bytes &b)
{
    const size_t n = a.size() < b.size() ? a.size() : b.size();
    for (size_t i = 0; i < n; i++) if (a[i] != b[i]) return (long)i;
    return a.size() == b.size() ? -1 : (long)n;
}

static std::set<std::string> lines_of(const std::string &path)
{
    std::set<std::string> s;
    std::ifstream f(path);
    std::string l;
    while (std::getline(f, l)) if (!l.empty()) s.insert(l);
    return s;
}

static int run(const std::string &cmd)
{
    const int r = system(cmd.c_str());
    return r;
}

static std::string tmpdir;

static bool oracle(const char *variant, const std::string &dir)
{
    return run("python3 -I cores/msx/app/tools/s5_oracle.py --variant " + std::string(variant) + " --out '" + dir + "' > '" + dir + ".log' 2>&1") == 0;
}

static const std::vector<std::vector<uint32_t>> CAPS = {{4096}, {511}, {65536}, {7, 1000, 3}};

static void machines(const char *variant, int &compared, int &refused)
{
    const std::string dir = tmpdir + "/" + variant;
    CHECKV(oracle(variant, dir), "the oracle run for %s (log %s.log)", variant, dir.c_str());
    Files files;
    CHECK(files.load(dir));
    Io io = make_io(files);
    for (uint32_t i = 0; i < machine_count(); i++) {
        MachineInfo mi;
        machine_info(i, &mi);
        const std::string base = dir + "/packs/" + mi.id;
        Bytes want;
        const bool has_msx = slurp(base + ".msx", want), has_fail = fs::exists(base + ".fail");
        if (!has_msx && !has_fail) continue;
        static Writer w;
        Missing miss[64];
        uint32_t nmiss = 0;
        const int r = writer_machine(&w, i, &io, miss, 64, &nmiss);
        if (has_msx) {
            Bytes got;
            const bool ok = r == PACK_OK && drain(w, got, CAPS[i % CAPS.size()]);
            const long d = ok ? diff(got, want) : -2;
            CHECKV(ok && d < 0 && writer_size(&w) == want.size(), "%s %s: result %d, differs at %ld, size %llu vs %zu", variant, mi.id, r, d, (unsigned long long)writer_size(&w), want.size());
            compared++;
        } else {
            const std::set<std::string> oracle_missing = lines_of(base + ".missing");
            if (oracle_missing.empty()) {
                CHECKV(r == PACK_ERROR, "%s %s: the oracle writes no pack and names no file; the writer gave %d", variant, mi.id, r);
            } else {
                std::set<std::string> mine;
                for (uint32_t k = 0; k < nmiss && k < 64; k++) mine.insert(std::string(miss[k].name) + "  SHA1 " + miss[k].sha1);
                bool all = r == PACK_MISSING;
                for (const std::string &m : oracle_missing) all = all && mine.count(m);
                CHECKV(all, "%s %s: the oracle names %zu missing ROMs, the writer %zu (result %d)", variant, mi.id, oracle_missing.size(), mine.size(), r);
            }
            refused++;
        }
    }
}

static void firmware(const char *variant)
{
    const std::string dir = tmpdir + "/" + variant;
    Files files;
    CHECK(files.load(dir));
    Io io = make_io(files);
    for (int region = 0; region < 2; region++) {
        const char *rn = region ? "JP" : "EN";
        static Writer w;
        Missing miss[16];
        uint32_t nmiss = 0;
        const int r = writer_firmware(&w, region, &io, miss, 16, &nmiss);
        Bytes want, got;
        CHECK(slurp(dir + "/fw/" + rn + ".msx", want));
        CHECKV(r == PACK_OK && drain(w, got, CAPS[region + 1]), "%s firmware %s: result %d", variant, rn, r);
        const long d = diff(got, want);
        CHECKV(d < 0 && writer_size(&w) == want.size(), "%s firmware %s: differs at %ld, size %llu vs %zu", variant, rn, d, (unsigned long long)writer_size(&w), want.size());
        std::set<std::string> mine, theirs = lines_of(dir + "/fw/" + rn + ".missing");
        for (uint32_t k = 0; k < nmiss && k < 16; k++) mine.insert(std::string(miss[k].name) + " " + miss[k].sha1);
        CHECKV(mine == theirs, "%s firmware %s: %zu ROMs named, %zu expected", variant, rn, mine.size(), theirs.size());
    }
}

int main()
{
    char tmpl[] = "/tmp/s5pack-XXXXXX";
    if (!mkdtemp(tmpl)) { printf("FAIL: no temporary directory\n"); return 1; }
    tmpdir = tmpl;

    // S5.1 the table
    CHECK(run("python3 -I cores/msx/app/tools/mkmachines.py --check") == 0);
    CHECK(machine_count() == 252);
    {
        std::set<std::string> ids;
        uint32_t builtin = 0, cbios_first = 0;
        for (uint32_t i = 0; i < machine_count(); i++) {
            MachineInfo mi;
            CHECK(machine_info(i, &mi));
            ids.insert(mi.id);
            builtin += mi.builtin;
            if (!strcmp(mi.vendor, "C-BIOS") && i < 24) cbios_first++;
        }
        CHECK(ids.size() == 252);
        CHECK(!ids.count("Aucnet/Aucnet_NIA-2001") && !ids.count("OCM/1chipMSX") && !ids.count("Panasonic/Panasonic_FS-A1GT") && !ids.count("Panasonic/Panasonic_FS-A1ST"));
        CHECK(cbios_first == 24);
        CHECK(builtin == 24);
    }

    // S5.2 / S5.3
    int compared = 0, refused = 0;
    const char *variants[] = {"cbios", "s0", "s1", "s2", "s0miss"};
    for (const char *v : variants) {
        machines(v, compared, refused);
        firmware(v);
    }
    printf("S5: %d packs compared byte for byte, %d refused as the oracle refuses\n", compared, refused);
    CHECK(compared > 24 + 3 * 200);

    // S5.4 a missing file is named
    {
        const std::string dir = tmpdir + "/s0";
        Files files;
        files.load(dir);
        Io io = make_io(files);
        uint32_t idx = 0;
        for (uint32_t i = 0; i < machine_count(); i++) { MachineInfo mi; machine_info(i, &mi); if (!strcmp(mi.id, "Sony/Sony_HB-10")) idx = i; }
        CHECK(idx != 0);
        files.hidden.insert("302afb5d8be26c758309ca3df611ae69cced2821");
        static Writer w;
        Missing miss[8];
        uint32_t n = 0;
        CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_MISSING);
        CHECK(n == 1 && !strcmp(miss[0].name, "hb-10_basic-bios1.rom") && !strcmp(miss[0].sha1, "302afb5d8be26c758309ca3df611ae69cced2821"));
        uint8_t b[16];
        CHECK(writer_read(&w, b, 16) == 0);
        files.hidden.clear();
        CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK && n == 0);
    }

    // S5.5 controls: the comparison catches a wrong pack
    {
        const std::string dir = tmpdir + "/cbios";
        Files files;
        files.load(dir);
        Io io = make_io(files);
        static Writer w;
        Missing miss[4];
        uint32_t n = 0;
        Bytes good, want;
        CHECK(slurp(dir + "/packs/C-BIOS/MSX2 - C-BIOS EU Disk.msx", want));
        uint32_t idx = 0;
        for (uint32_t i = 0; i < machine_count(); i++) { MachineInfo mi; machine_info(i, &mi); if (!strcmp(mi.id, "C-BIOS/MSX2 - C-BIOS EU Disk")) idx = i; }
        CHECK(writer_machine(&w, idx, &io, miss, 4, &n) == PACK_OK && drain(w, good, {4096}));
        CHECK(diff(good, want) < 0);
        Bytes flip = want;
        flip[20] ^= 1;                                          // inside the first records
        CHECK(diff(good, flip) == 20);
        flip = want;
        flip[want.size() / 2] ^= 0x80;                          // inside the ROM data
        CHECK(diff(good, flip) == (long)(want.size() / 2));
        flip = want;                                            // two records swapped: the first two 8-byte records after the header differ
        {
            size_t at = 8 + 8;                                  // header, then the ID record; swap the next two
            while (!memcmp(&flip[at], &flip[at + 8], 8) && at + 16 < flip.size()) at += 8;
            Bytes a(flip.begin() + at, flip.begin() + at + 8), b(flip.begin() + at + 8, flip.begin() + at + 16);
            CHECK(a != b);
            std::copy(b.begin(), b.end(), flip.begin() + at);
            std::copy(a.begin(), a.end(), flip.begin() + at + 8);
            CHECK(diff(good, flip) >= 0);
        }
        flip = want;
        flip.pop_back();
        CHECK(diff(good, flip) == (long)flip.size());
        Bytes fwgood, fwwant;
        CHECK(writer_firmware(&w, REGION_EN, &io, miss, 4, &n) == PACK_OK && drain(w, fwgood, {4096}));
        CHECK(slurp(dir + "/fw/EN.msx", fwwant) && diff(fwgood, fwwant) < 0);
        fwwant[16 + 4 * 52 + 1] ^= 1;                           // the directory entry of ID 52
        CHECK(diff(fwgood, fwwant) == 16 + 4 * 52 + 1);
        // a table that is not the vendored tree's
        std::ifstream in("cores/msx/app/lib/machines.inc", std::ios::binary);
        std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
        const size_t at = text.find("static const uint8_t k_ops[] = {\n    0x");
        CHECK(at != std::string::npos);
        text[at + 40] = text[at + 40] == '1' ? '2' : '1';
        std::ofstream(tmpdir + "/stale.inc", std::ios::binary) << text;
        CHECK(run("python3 -I cores/msx/app/tools/mkmachines.py --check --out '" + tmpdir + "/stale.inc' > /dev/null 2>&1") != 0);
    }

    std::error_code ec;
    fs::remove_all(tmpdir, ec);
    printf(fails ? "S5 RED: %d failed\n" : "S5 green\n", fails);
    return fails ? 1 : 0;
}
