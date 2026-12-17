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
//   S5.5  controls through the writer: an Io that flips one ROM byte (the pack differs at that very offset), one that cuts a file short, a pack of machine i
//         set against the oracle's pack of machine j, one byte of a firmware pack changed, a table file that is not current: each is caught
//   S5.6  Q2's scope rule (the out devices): the oracle also writes every pack from the definition as vendored; what the strip took out is exactly the pinned
//         records of the 9 machines (8 Yamahas: OPM and YM2148; CIEL Expert-Turbo: CIEL_TURBO) and the 4 firmware configurations of decision 1. Controls: a strip
//         that also takes the PPI, a strip that also takes the SFG block's ROM and mapper: both differ from the pinned list
//   S5.7  a ROM that is gone, or whose size change changes the pack's size (grown, or shorter by a block), while the pack streams is an error, never a short pack; a ROM file shorter than skip + size is an
//         error that names the file; the oracle's pack of such a file is broken (its ROM record promises more than follows) or not, the writer refuses both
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
    std::map<std::string, int64_t> resize;        // sha1 -> what find() adds to the size it reports (a file that changed under the writer)
    bool pad = false;                             // read() hands out zeros past the end of a file (a file that grew under the writer, reads succeed)
    std::map<uint32_t, uint32_t> cut;             // token -> the file ends here for read() (a file that got shorter)
    std::map<uint32_t, std::pair<uint32_t, uint8_t>> flip;   // token -> (offset, xor mask): read() hands out that byte changed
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
    *size = (uint32_t)((int64_t)f->list[it->second].size + (f->resize.count(sha1) ? f->resize[sha1] : 0));
    return true;
}

static uint32_t io_read(void *ctx, uint32_t token, uint32_t off, uint8_t *dst, uint32_t len)
{
    Files *f = (Files *)ctx;
    FILE *&fp = f->open_[token];
    if (!fp) fp = fopen(f->list[token].path.c_str(), "rb");
    if (!fp || fseek(fp, (long)off, SEEK_SET)) return 0;
    if (f->cut.count(token)) {
        const uint32_t end = f->cut[token];
        if (off >= end) return 0;
        if (len > end - off) len = end - off;
    }
    uint32_t got = (uint32_t)fread(dst, 1, len, fp);
    if (f->pad && got < len) { memset(dst + got, 0, len - got); got = len; }
    if (f->flip.count(token)) {
        const auto fl = f->flip[token];
        if (fl.first >= off && fl.first < off + got) dst[fl.first - off] ^= fl.second;
    }
    return got;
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

static bool oracle(const char *variant, const std::string &dir, const char *more = "")
{
    return run("python3 -I cores/msx/app/tools/s5_oracle.py --variant " + std::string(variant) + " " + more + " --out '" + dir + "' > '" + dir + ".log' 2>&1") == 0;
}

static const std::vector<std::vector<uint32_t>> CAPS = {{4096}, {511}, {65536}, {7, 1000, 3}};

static void machines(const char *variant, int &compared, int &refused, int &shorts, int &broken)
{
    const std::string dir = tmpdir + "/" + variant;
    CHECKV(oracle(variant, dir, !strcmp(variant, "s0") ? "--scope" : ""), "the oracle run for %s (log %s.log)", variant, dir.c_str());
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
        const bool is_short = fs::exists(base + ".short"), is_broken = fs::exists(base + ".broken");
        if (is_short || is_broken) {
            // a ROM file shorter than skip + size: the oracle writes a pack anyway (whole when the file is a byte short, with a ROM record that promises more
            // than follows when it is a block short); the writer writes none and names the file and its sizes in the oracle's words
            const char *e = writer_error(&w);
            CHECKV(is_short && r == PACK_ERROR && e && lines_of(base + ".short").count(e), "%s %s: short ROM file: result %d, error '%s'", variant, mi.id, r, e ? e : "(none)");
            shorts++;
            broken += is_broken;
            continue;
        }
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
                for (uint32_t k = 0; k < nmiss && k < 64; k++) all = all && !files.by_sha1.count(miss[k].sha1);    // what the writer names is not offered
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

static uint32_t find_machine(const char *id)
{
    for (uint32_t i = 0; i < machine_count(); i++) {
        MachineInfo mi;
        machine_info(i, &mi);
        if (!strcmp(mi.id, id)) return i;
    }
    return 0;
}

// S5.6: what the strip of Q2's out devices took out of each machine's pack. The oracle (s5_oracle.py --scope) writes every pack from the definition as vendored and
// as stripped; scope.txt has, per machine whose packs differ, the 8-byte records of the vendored pack that the stripped one lacks. Exactly these records of exactly
// these machines may be missing (msx.md Q2): the eight Yamahas lose the records of OPM and YM2148 (two BLOCK records of type 03, at address c3 or f3), the CIEL
// Expert-Turbo the DEVICE record of CIEL_TURBO (port B6). Pinned as the run gave them; no ROM data, no other device.
static const struct { const char *id; const char *recs; } SCOPE[] = {
    {"CIEL/CIEL_Expert-Turbo", "0119b6ff00000000"},
    {"Yamaha/Yamaha_AX200", "00c3030f01000000 00c3031001000000"},
    {"Yamaha/Yamaha_CX11", "00c3030f00000000 00c3031000000000"},
    {"Yamaha/Yamaha_CX5F", "00c3030f00000000 00c3031000000000"},
    {"Yamaha/Yamaha_CX5M", "00c3030f00000000 00c3031000000000"},
    {"Yamaha/Yamaha_CX5MII", "00f3030f01000000 00f3031001000000"},
    {"Yamaha/Yamaha_CX5MII_128", "00f3030f01000000 00f3031001000000"},
    {"Yamaha/Yamaha_CX5MU", "00c3030f00000000 00c3031000000000"},
    {"Yamaha/Yamaha_CX7M-128", "00f3030f01000000 00f3031001000000"},
};

static bool scope_ok(const std::string &dir)
{
    std::map<std::string, std::string> got, want;
    std::ifstream f(dir + "/scope.txt");
    if (!f) return false;
    std::string line;
    while (std::getline(f, line)) {
        const size_t t = line.find('\t');
        if (t == std::string::npos) return false;               // UNALIGNED: not whole records
        got[line.substr(0, t)] = line.substr(t + 1);
    }
    for (const auto &e : SCOPE) want[e.id] = e.recs;
    return got == want;
}

static void put_dir(Bytes &pack, int id, uint32_t addr) { for (int i = 0; i < 4; i++) pack[16 + 4 * id + i] = (uint8_t)(addr >> (8 * i)); }

// the firmware pack's directory: of the 256 IDs, those that have a configuration. The vendored definitions have 45; decision 1 / Q2 take out MOONSOUND (13),
// MSX_MIDI (14), and MEGA_FLASH_ROM (3), YAMANOOTO (37): the writer's pack has the other 41, and the four point at the empty configuration
static bool fw_scope_ok(const Bytes &mine, const Bytes &full)
{
    std::set<int> in_mine, in_full;
    for (int id = 0; id < 256; id++) {
        const auto at = [&](const Bytes &b) { return (uint32_t)(b[16 + 4 * id] | b[17 + 4 * id] << 8 | b[18 + 4 * id] << 16 | (uint32_t)b[19 + 4 * id] << 24); };
        if (at(mine) != 0x10 + 1024) in_mine.insert(id);
        if (at(full) != 0x10 + 1024) in_full.insert(id);
    }
    std::set<int> out;
    for (int id : in_full) if (!in_mine.count(id)) out.insert(id);
    for (int id : in_mine) if (!in_full.count(id)) return false;
    return in_full.size() == 45 && in_mine.size() == 41 && out == std::set<int>{3, 13, 14, 37};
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
    int shorts = 0, broken = 0;
    const char *variants[] = {"cbios", "s0", "s1", "s2", "s0miss", "short"};
    for (const char *v : variants) {
        machines(v, compared, refused, shorts, broken);
        firmware(v);
    }
    printf("S5: %d packs compared byte for byte, %d refused as the oracle refuses, %d short-file machines refused (%d of them broken in the oracle's pack)\n", compared, refused, shorts, broken);
    CHECK(compared > 24 + 3 * 200);
    CHECK(shorts > 0 && broken > 0);

    // S5.4 a missing file is named
    {
        const std::string dir = tmpdir + "/s0";
        Files files;
        files.load(dir);
        Io io = make_io(files);
        const uint32_t idx = find_machine("Sony/Sony_HB-10");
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

    // S5.5 controls: what the comparison sees changes with what the writer does
    {
        const std::string dir = tmpdir + "/cbios";
        Files files;
        files.load(dir);
        Io io = make_io(files);
        static Writer w;
        Missing miss[4];
        uint32_t n = 0;
        Bytes good, want, other;
        const uint32_t idx = find_machine("C-BIOS/MSX2 - C-BIOS EU Disk"), idj = find_machine("C-BIOS/MSX2 - C-BIOS JP Disk");
        CHECK(idx != idj);
        CHECK(slurp(dir + "/packs/C-BIOS/MSX2 - C-BIOS EU Disk.msx", want) && slurp(dir + "/packs/C-BIOS/MSX2 - C-BIOS JP Disk.msx", other));
        CHECK(writer_machine(&w, idx, &io, miss, 4, &n) == PACK_OK && drain(w, good, {4096}));
        CHECK(diff(good, want) < 0);
        // the writer's output changed: the comparison finds the change where it is
        Bytes got = good;
        got[20] ^= 1;                                           // inside the first records
        CHECK(diff(got, want) == 20);
        got = good;
        got[good.size() / 2] ^= 0x80;                           // inside the ROM data
        CHECK(diff(got, want) == (long)(good.size() / 2));
        got = good;                                             // two of its records swapped: the first place where two 8-byte records differ
        {
            size_t at = 8 + 8;
            while (!memcmp(&got[at], &got[at + 8], 8) && at + 16 < got.size()) at += 8;
            CHECK(memcmp(&got[at], &got[at + 8], 8) != 0);
            uint8_t t[8];
            memcpy(t, &got[at], 8); memcpy(&got[at], &got[at + 8], 8); memcpy(&got[at + 8], t, 8);
            const long d = diff(got, want);
            CHECK(d >= (long)at && d < (long)at + 8);
        }
        got = good;
        got.pop_back();                                         // the stream one byte short
        CHECK(diff(got, want) == (long)got.size());
        // the files the writer reads change: one byte of one ROM file flipped by the Io; the pack must differ from the oracle's exactly there
        {
            int hits = 0;
            for (uint32_t t = 0; t < files.list.size(); t++) {
                files.flip.clear();
                files.flip[t] = {100, 0x40};
                Bytes f;
                if (writer_machine(&w, idx, &io, miss, 4, &n) != PACK_OK || !drain(w, f, {4096})) continue;
                const long d = diff(f, want);
                if (d < 0) continue;                            // this file is not part of the machine
                CHECKV(f.size() == want.size() && (f[d] ^ want[d]) == 0x40 && d >= 100, "a flipped ROM byte shows at %ld", d);
                hits++;
            }
            CHECK(hits >= 2);
            files.flip.clear();
        }
        // a file that gets shorter under the writer: an error, not a pack that differs silently
        {
            int hits = 0;
            for (uint32_t t = 0; t < files.list.size(); t++) {
                files.cut.clear();
                files.cut[t] = 200;
                Bytes f;
                if (writer_machine(&w, idx, &io, miss, 4, &n) != PACK_OK) continue;
                if (!drain(w, f, {4096})) { CHECK(writer_error(&w) != nullptr); hits++; }
            }
            CHECK(hits >= 2);
            files.cut.clear();
        }
        // the pack of machine i against the oracle's pack of machine j
        CHECK(diff(good, other) >= 0);
        // firmware: the directory of the writer's pack changed, a ROM byte changed by the Io
        Bytes fwgood, fwwant;
        CHECK(writer_firmware(&w, REGION_EN, &io, miss, 4, &n) == PACK_OK && drain(w, fwgood, {4096}));
        CHECK(slurp(dir + "/fw/EN.msx", fwwant) && diff(fwgood, fwwant) < 0);
        Bytes fwgot = fwgood;
        fwgot[16 + 4 * 52 + 1] ^= 1;                            // the directory entry of ID 52
        CHECK(diff(fwgot, fwwant) == 16 + 4 * 52 + 1);
        {
            const long first = diff(fwgood, fwwant);
            CHECK(first < 0);
            // the firmware ROMs of "cbios" are none: use the s0 files for a firmware ROM flip
            const std::string d0 = tmpdir + "/s0";
            Files f0;
            f0.load(d0);
            Io io0 = make_io(f0);
            Bytes a, ref;
            CHECK(slurp(d0 + "/fw/EN.msx", ref));
            CHECK(writer_firmware(&w, REGION_EN, &io0, miss, 4, &n) == PACK_OK && drain(w, a, {4096}) && diff(a, ref) < 0);
            int hits = 0;
            for (uint32_t t = 0; t < f0.list.size() && hits < 3; t++) {
                f0.flip.clear();
                f0.flip[t] = {50, 0x10};
                Bytes f;
                if (writer_firmware(&w, REGION_EN, &io0, miss, 4, &n) != PACK_OK || !drain(w, f, {4096})) continue;
                const long d = diff(f, ref);
                if (d < 0) continue;
                CHECKV(f.size() == ref.size() && (f[d] ^ ref[d]) == 0x10, "a flipped firmware ROM byte shows at %ld", d);
                hits++;
            }
            CHECK(hits >= 1);
        }
        // a table that is not the vendored tree's
        std::ifstream in("cores/msx/app/lib/machines.inc", std::ios::binary);
        std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
        const size_t at = text.find("static const uint8_t k_ops[] = {\n    0x");
        CHECK(at != std::string::npos);
        text[at + 40] = text[at + 40] == '1' ? '2' : '1';
        std::ofstream(tmpdir + "/stale.inc", std::ios::binary) << text;
        CHECK(run("python3 -I cores/msx/app/tools/mkmachines.py --check --out '" + tmpdir + "/stale.inc' > /dev/null 2>&1") != 0);
    }

    // S5.6 Q2's scope rule: what the strip of the out devices took out of each pack, and which firmware configurations are out
    {
        CHECK(scope_ok(tmpdir + "/s0"));
        CHECK(oracle("s0", tmpdir + "/ctl_ppi", "--scope --drop-extra PPI"));
        CHECK(!scope_ok(tmpdir + "/ctl_ppi"));                  // a strip that takes every machine's PPI as well
        CHECK(oracle("s0", tmpdir + "/ctl_block", "--scope --drop-block"));
        CHECK(!scope_ok(tmpdir + "/ctl_block"));                // a strip that takes the SFG block's ROM and mapper as well
        // the firmware directory
        const std::string d0 = tmpdir + "/s0";
        Files f0;
        f0.load(d0);
        Io io0 = make_io(f0);
        static Writer w;
        Missing miss[16];
        uint32_t n = 0;
        for (int region = 0; region < 2; region++) {
            Bytes mine, full;
            CHECK(writer_firmware(&w, region, &io0, miss, 16, &n) == PACK_OK && drain(w, mine, {4096}));
            CHECK(slurp(d0 + "/fw/" + (region ? "JP" : "EN") + ".unstripped.msx", full));
            CHECK(fw_scope_ok(mine, full));
            Bytes bad = mine;                                   // the writer's directory gives an in-scope ID the empty configuration
            put_dir(bad, 52, 0x10 + 1024);
            CHECK(!fw_scope_ok(bad, full));
            bad = mine;                                         // ... or an out ID a configuration
            std::copy(full.begin() + 16 + 4 * 3, full.begin() + 16 + 4 * 3 + 4, bad.begin() + 16 + 4 * 3);
            CHECK(!fw_scope_ok(bad, full));
        }
    }

    // S5.7 a ROM that changes while the pack streams, and a ROM file shorter than its definition
    {
        const std::string dir = tmpdir + "/s0";
        Files files;
        files.load(dir);
        Io io = make_io(files);
        static Writer w;
        Missing miss[8];
        uint32_t n = 0;
        const uint32_t idx = find_machine("Sony/Sony_HB-10");
        const char *bios = "302afb5d8be26c758309ca3df611ae69cced2821";
        Bytes whole;
        CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK && drain(w, whole, {4096}) && whole.size() == writer_size(&w));
        // the BIOS goes away after the pack was measured: an error, and the stream stops short of the measured size
        {
            CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK);
            const uint64_t total = writer_size(&w);
            files.hidden.insert(bios);
            Bytes got;
            CHECK(!drain(w, got, {4096}));
            CHECK(writer_error(&w) != nullptr && strstr(writer_error(&w), "vanished") && got.size() < total);
            CHECK(writer_read(&w, got.data(), 1) == 0);         // it stays an error
            files.hidden.clear();
        }
        // the same, after the first 16 bytes were streamed, read in small steps
        {
            CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK);
            uint8_t buf[512];
            CHECK(writer_read(&w, buf, 16) == 16);
            files.hidden.insert(bios);
            while (writer_read(&w, buf, 7)) {}
            CHECK(writer_error(&w) != nullptr && strstr(writer_error(&w), "vanished"));
            files.hidden.clear();
        }
        // the file is longer than when it was measured (the size find() gives grew): the pack does not come out at its measured size
        {
            CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK);
            files.resize[bios] = 16384;
            Bytes got;
            CHECK(!drain(w, got, {4096}));
            CHECK(writer_error(&w) != nullptr);
            files.resize.clear();
        }
        // a ROM file that is longer (+1, +16384) or a block shorter than when the pack was measured, every read succeeding: an error, for every step size.
        // (A change inside the last 16 KiB block gives the pack of the file as it is now, of the same size: not tested as an error, it is none.)
        // `capped`: the caller reads exactly writer_size bytes (nothing reads past the end); not capped: it reads in fixed steps until it has writer_size bytes
        {
            files.pad = true;
            const int64_t deltas[] = {1, 16384, -16384};
            for (int pass = 0; pass < 2; pass++)
            for (int64_t d : deltas) {
                for (uint32_t cap : {4096u, 1000u, 7u}) {
                    const bool capped = pass == 0;
                    CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK);
                    files.resize[bios] = d;
                    const uint64_t total = writer_size(&w);
                    std::vector<uint8_t> buf(cap);
                    uint64_t given = 0;
                    while (given < total) {
                        const uint32_t k = writer_read(&w, buf.data(), !capped || cap < total - given ? cap : (uint32_t)(total - given));
                        if (!k) break;
                        given += k;
                    }
                    CHECKV(writer_error(&w) != nullptr, "BIOS %+lld bytes, step %u: no error after %llu of %llu bytes", (long long)d, cap, (unsigned long long)given, (unsigned long long)total);
                    files.resize.clear();
                }
            }
            files.pad = false;
        }
        // the file is shorter than it was (cut): the read fails
        {
            uint32_t tok = 0;
            CHECK(io.find(&files, "", bios, &n, &tok));
            CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK);
            files.cut[tok] = 100;
            Bytes got;
            CHECK(!drain(w, got, {4096}) && writer_error(&w));
            files.cut.clear();
        }
        // untouched again: the whole pack
        {
            Bytes got;
            CHECK(writer_machine(&w, idx, &io, miss, 8, &n) == PACK_OK && drain(w, got, {4096}) && got == whole);
        }
        // a stream that ends early without an error cannot happen: a pack read to its end has exactly the measured size, for every machine of s0
        {
            int checked = 0;
            for (uint32_t i = 0; i < machine_count(); i += 17) {
                Bytes got;
                if (writer_machine(&w, i, &io, miss, 8, &n) != PACK_OK) continue;
                CHECK(drain(w, got, {1000}) && got.size() == writer_size(&w));
                checked++;
            }
            CHECK(checked > 5);
        }
    }

    std::error_code ec;
    fs::remove_all(tmpdir, ec);
    printf(fails ? "S5 RED: %d failed\n" : "S5 green\n", fails);
    return fails ? 1 : 0;
}
