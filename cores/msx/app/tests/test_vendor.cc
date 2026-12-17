// SPDX-License-Identifier: GPL-3.0-or-later
// S1 of the MSX core (docs/specs/msx-architecture.md 1.5): the vendored MSX_MiSTer tree is what app/data/MANIFEST.sha256 says it is.
// Run from the repository root (ci/lint.sh does). No SDK, no library of the core is used; main() is this file's own.
//   S1.1  every file of the manifest exists with its size and SHA-256 (cores/msx/vendor/msx_mister/, cores/msx/app/data/msx_mister/)
//   S1.2  no file in either tree that the manifest does not list
//   S1.3  no ROM-like file (.rom .bin .dsk .cas .mx1 .mx2 .rbf) outside tools/CreateMSXpack/ROM/cbios/*.rom
//   S1.4  the manifest's line 1 names the upstream commit
//   S1.5  control: one byte of one vendored file flipped, one unlisted file added, one ROM named in the list: each turns the check red
// The proof that the tree equals the upstream commit itself needs a clone: app/tools/vendor_msx_mister.py verify --clone DIR.
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <functional>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

static int fails;
#define CHECK(c) do { const bool ok_ = (c); printf("%s line %d: %s\n", ok_ ? "ok  " : "FAIL", __LINE__, #c); fails += !ok_; } while (0)

static const char *CORE = "cores/msx";
static const char *COMMIT = "0aac8a51d36db9fb8ea3cf8cafa68131946982bb";

// ---- SHA-256 (FIPS 180-4)
struct Sha256 {
    uint32_t h[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    uint8_t buf[64]; size_t n = 0; uint64_t total = 0;
    static uint32_t rr(uint32_t x, int k) { return (x >> k) | (x << (32 - k)); }
    void block(const uint8_t *p) {
        static const uint32_t K[64] = {
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be,
            0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa,
            0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85,
            0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
            0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f,
            0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
        uint32_t w[64], a, b, c, d, e, f, g, hh;
        for (int i = 0; i < 16; i++) w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
        for (int i = 16; i < 64; i++) {
            uint32_t s0 = rr(w[i - 15], 7) ^ rr(w[i - 15], 18) ^ (w[i - 15] >> 3), s1 = rr(w[i - 2], 17) ^ rr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        a = h[0]; b = h[1]; c = h[2]; d = h[3]; e = h[4]; f = h[5]; g = h[6]; hh = h[7];
        for (int i = 0; i < 64; i++) {
            uint32_t t1 = hh + (rr(e, 6) ^ rr(e, 11) ^ rr(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i];
            uint32_t t2 = (rr(a, 2) ^ rr(a, 13) ^ rr(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
            hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
    void add(const uint8_t *p, size_t len) {
        total += len;
        while (len) { size_t k = std::min(len, 64 - n); memcpy(buf + n, p, k); n += k; p += k; len -= k; if (n == 64) { block(buf); n = 0; } }
    }
    std::string done() {
        uint64_t bits = total * 8; uint8_t pad = 0x80; add(&pad, 1); pad = 0;
        while (n != 56) add(&pad, 1);
        uint8_t l[8]; for (int i = 0; i < 8; i++) l[i] = (uint8_t)(bits >> (56 - 8 * i));
        add(l, 8);
        char s[65]; for (int i = 0; i < 8; i++) snprintf(s + 8 * i, 9, "%08x", h[i]);
        return s;
    }
};
static std::string sha256(const std::string &d) { Sha256 s; s.add((const uint8_t *)d.data(), d.size()); return s.done(); }

// ---- the tree as the check sees it: a list of paths and a reader (the control changes both)
struct Tree {
    std::vector<std::string> files;                                // relative to cores/msx, '/' separated
    std::function<bool(const std::string &, std::string &)> read;
};

static bool read_disk(const std::string &rel, std::string &out) {
    std::ifstream f(std::string(CORE) + "/" + rel, std::ios::binary);
    if (!f) return false;
    std::ostringstream ss; ss << f.rdbuf(); out = ss.str();
    return true;
}

static Tree disk_tree() {
    Tree t; t.read = read_disk;
    for (const char *root : {"vendor/msx_mister", "app/data/msx_mister"}) {
        fs::path base = fs::path(CORE) / root;
        if (!fs::exists(base)) continue;
        for (auto &e : fs::recursive_directory_iterator(base))
            if (e.is_regular_file()) t.files.push_back(fs::relative(e.path(), CORE).generic_string());
    }
    std::sort(t.files.begin(), t.files.end());
    return t;
}

struct Row { std::string sha, path; size_t size; };
static bool read_manifest(const std::string &text, std::string &commit, std::vector<Row> &rows) {
    std::istringstream in(text); std::string ln; bool first = true;
    while (std::getline(in, ln)) {
        if (first) {
            const std::string pre = "# upstream MiSTer-devel/MSX_MiSTer commit ";
            if (ln.compare(0, pre.size(), pre) != 0) return false;
            commit = ln.substr(pre.size()); first = false; continue;
        }
        if (ln.empty() || ln[0] == '#') continue;
        size_t a = ln.find(' '), b = ln.find(' ', a + 1);
        if (a == std::string::npos || b == std::string::npos) return false;
        rows.push_back({ln.substr(0, a), ln.substr(b + 1), (size_t)strtoull(ln.substr(a + 1, b - a - 1).c_str(), nullptr, 10)});
    }
    return !first;
}

static bool rom_like(const std::string &p) {
    std::string l = p; std::transform(l.begin(), l.end(), l.begin(), [](unsigned char c) { return (char)tolower(c); });
    for (const char *x : {".rom", ".bin", ".dsk", ".cas", ".mx1", ".mx2", ".rbf"})
        if (l.size() >= strlen(x) && l.compare(l.size() - strlen(x), strlen(x), x) == 0) return true;
    return false;
}
static bool cbios(const std::string &p) {
    const std::string pre = "app/data/msx_mister/tools/CreateMSXpack/ROM/cbios/";
    return p.compare(0, pre.size(), pre) == 0 && p.find('/', pre.size()) == std::string::npos && p.size() > 4 && p.compare(p.size() - 4, 4, ".rom") == 0;
}

// returns the number of problems, prints each
static int verify(const std::string &manifest_text, const Tree &t, bool quiet) {
    std::string commit; std::vector<Row> rows; int bad = 0;
    if (!read_manifest(manifest_text, commit, rows)) { if (!quiet) puts("manifest unreadable"); return 1; }
    if (commit != COMMIT) { if (!quiet) printf("manifest commit %s\n", commit.c_str()); bad++; }
    std::set<std::string> listed;
    for (auto &r : rows) {
        listed.insert(r.path);
        std::string d;
        if (!t.read(r.path, d)) { if (!quiet) printf("missing: %s\n", r.path.c_str()); bad++; continue; }
        if (d.size() != r.size || sha256(d) != r.sha) { if (!quiet) printf("changed: %s\n", r.path.c_str()); bad++; }
        if (rom_like(r.path) && !cbios(r.path)) { if (!quiet) printf("ROM-like in the list: %s\n", r.path.c_str()); bad++; }
    }
    for (auto &f : t.files) {
        if (!listed.count(f)) { if (!quiet) printf("unlisted: %s\n", f.c_str()); bad++; }
        if (rom_like(f) && !cbios(f)) { if (!quiet) printf("ROM-like: %s\n", f.c_str()); bad++; }
    }
    return bad;
}

int main() {
    // the hash itself, against the FIPS 180-4 vectors
    CHECK(sha256("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK(sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK(sha256(std::string(1000, 'a')) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3");

    std::string manifest;
    CHECK(read_disk("app/data/MANIFEST.sha256", manifest));
    Tree t = disk_tree();
    std::string commit; std::vector<Row> rows;
    CHECK(read_manifest(manifest, commit, rows));
    CHECK(commit == COMMIT);                                       // S1.4
    CHECK(rows.size() > 400 && t.files.size() == rows.size());
    CHECK(verify(manifest, t, false) == 0);                        // S1.1, S1.2, S1.3

    // S1.5 control: each change must turn the check red
    if (!rows.empty()) {
        const std::string victim = rows[rows.size() / 2].path;
        Tree flip = t;
        flip.read = [&](const std::string &rel, std::string &out) {
            if (!read_disk(rel, out)) return false;
            if (rel == victim && !out.empty()) out[out.size() / 2] ^= 0x01;
            return true;
        };
        CHECK(verify(manifest, flip, true) == 1);                  // exactly that file
        Tree extra = t; extra.files.push_back("vendor/msx_mister/rtl/stray.sv");
        CHECK(verify(manifest, extra, true) >= 1);
        Tree rom = t; rom.files.push_back("app/data/msx_mister/tools/CreateMSXpack/ROM/ocm/ocm_iplrom.rom");
        CHECK(verify(manifest, rom, true) >= 1);
        Tree rom2 = t; rom2.files.push_back("vendor/msx_mister/rtl/cbios_main_msx1.rom");           // a C-BIOS name in the wrong place
        CHECK(verify(manifest, rom2, true) >= 1);
        Tree gone = t; gone.read = [&](const std::string &rel, std::string &out) { return rel != victim && read_disk(rel, out); };
        CHECK(verify(manifest, gone, true) == 1);
        std::string m2 = manifest; m2.replace(m2.find(COMMIT), 8, "deadbeef");
        CHECK(verify(m2, t, true) >= 1);
    }
    printf("%s\n", fails ? "test_vendor: RED" : "test_vendor: green");
    return fails ? 1 : 0;
}
