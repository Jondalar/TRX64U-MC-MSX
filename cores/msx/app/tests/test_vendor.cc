// SPDX-License-Identifier: GPL-3.0-or-later
// S1 of the MSX core (docs/specs/msx-architecture.md 1.5): the vendored MSX_MiSTer tree is the upstream commit, offline.
// Run from the repository root (ci/lint.sh does). No SDK, no library of the core is used; main() is this file's own.
//   S1.1  every file of app/data/MANIFEST.sha256 exists with its size and SHA-256; no unlisted file in vendor/msx_mister/, app/data/msx_mister/
//   S1.2  the set of files is the pinned one (ROWS, PATHS_SHA256): adding or removing a file together with its manifest row is red
//   S1.3  the chain to upstream: app/data/upstream-0aac8a5.objects holds git's raw commit object and the raw tree objects. SHA-1 of the commit
//         is COMMIT; every tree hashes to the id its parent names (the root to the commit's tree line); every vendored file's git blob id
//         (SHA-1 of "blob <n>\0" + bytes) equals the entry of its upstream path in its tree. A changed byte stays red whatever the manifest says
//   S1.4  no ROM-like file (.rom .bin .dsk .cas .mx1 .mx2 .rbf) anywhere in cores/msx/ except app/data/msx_mister/tools/CreateMSXpack/ROM/cbios/*.rom
//   S1.5  make_notice.py --check: NOTICE and ESE-NOTICE are what the vendored files give and every vendored file is in a licence group
//   S1.8  make_variant.py --check (cores/msx2/ is the generator's output for the current cores/msx/) and test_make_variant.py
//   S1.7  the patched copies (design 1.5), also the lever copies of measure/lever/ (6.5.2): every rtl/**/*.diff and measure/lever/*.diff applied (unified, fuzz 0, offset 0, done here, no `patch`) to the vendored file named on
//         its `--- a/` line gives our copy byte for byte; msx_package.sv and every rtl/patched/*.sv and *.v has its .diff, every .diff its copy
//   S1.6  control, each must turn the check red: a changed byte (manifest left alone); a changed byte with its manifest row rewritten; an added
//         file (with and without a row); a removed file with its row; a ROM named in the list; a ROM added anywhere in cores/msx/; a bad commit line
//   S1.7 control: a copy with one byte changed (diff alone), a diff with one line changed (copy alone), a copy without its diff, a diff without its copy,
//         a diff that names no vendored file; the same for a lever copy of measure/lever/ (a changed copy, a copy without its diff, a diff without its copy)
// What the chain does not prove: that the objects file itself is upstream's. A forger would need a SHA-1 second preimage of COMMIT or must change
// COMMIT in this file, which is visible. app/tools/vendor_msx_mister.py verify --clone DIR compares with a real clone.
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
static const size_t ROWS = 453;
static const char *PATHS_SHA256 = "d435086d898bcdbb67910f25b91b967088d3c31f21060dfe5d26f223d3739685";   // vendor_msx_mister.py sync prints it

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

// ---- SHA-1 (FIPS 180-4), for git object ids
static std::string sha1(const std::string &d) {
    uint32_t h[5] = {0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0};
    std::string m = d; m += (char)0x80;
    while (m.size() % 64 != 56) m += (char)0;
    uint64_t bits = (uint64_t)d.size() * 8;
    for (int i = 7; i >= 0; i--) m += (char)(bits >> (8 * i));
    auto rl = [](uint32_t x, int k) { return (x << k) | (x >> (32 - k)); };
    for (size_t o = 0; o < m.size(); o += 64) {
        uint32_t w[80];
        for (int i = 0; i < 16; i++) w[i] = (uint32_t)(uint8_t)m[o + 4 * i] << 24 | (uint32_t)(uint8_t)m[o + 4 * i + 1] << 16 | (uint32_t)(uint8_t)m[o + 4 * i + 2] << 8 | (uint8_t)m[o + 4 * i + 3];
        for (int i = 16; i < 80; i++) w[i] = rl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        uint32_t a = h[0], b = h[1], c = h[2], dd = h[3], e = h[4];
        for (int i = 0; i < 80; i++) {
            uint32_t f, k;
            if (i < 20) { f = (b & c) | (~b & dd); k = 0x5A827999; } else if (i < 40) { f = b ^ c ^ dd; k = 0x6ED9EBA1; }
            else if (i < 60) { f = (b & c) | (b & dd) | (c & dd); k = 0x8F1BBCDC; } else { f = b ^ c ^ dd; k = 0xCA62C1D6; }
            uint32_t t = rl(a, 5) + f + e + k + w[i]; e = dd; dd = c; c = rl(b, 30); b = a; a = t;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += dd; h[4] += e;
    }
    char s[41]; for (int i = 0; i < 5; i++) snprintf(s + 8 * i, 9, "%08x", h[i]);
    return s;
}
static std::string hex(const std::string &raw) { static const char *x = "0123456789abcdef"; std::string o; for (unsigned char c : raw) { o += x[c >> 4]; o += x[c & 15]; } return o; }
static std::string git_id(const char *kind, const std::string &raw) { return sha1(std::string(kind) + " " + std::to_string(raw.size()) + '\0' + raw); }

// ---- the tree as the check sees it: a list of paths and a reader (the control changes both)
struct Tree {
    std::vector<std::string> files;                                // vendor/msx_mister and app/data/msx_mister, relative to cores/msx, '/' separated
    std::vector<std::string> all;                                  // every file of cores/msx (the ROM rule)
    std::function<bool(const std::string &, std::string &)> read;
};

static bool read_disk(const std::string &rel, std::string &out) {
    std::ifstream f(std::string(CORE) + "/" + rel, std::ios::binary);
    if (!f) return false;
    std::ostringstream ss; ss << f.rdbuf(); out = ss.str();
    return true;
}

static bool pycache(const fs::path &p) { return p.generic_string().find("/__pycache__/") != std::string::npos; }   // git-ignored, made by running a vendored script

static Tree disk_tree() {
    Tree t; t.read = read_disk;
    for (const char *root : {"vendor/msx_mister", "app/data/msx_mister"}) {
        fs::path base = fs::path(CORE) / root;
        if (!fs::exists(base)) continue;
        for (auto &e : fs::recursive_directory_iterator(base))
            if (e.is_regular_file() && !pycache(e.path())) t.files.push_back(fs::relative(e.path(), CORE).generic_string());
    }
    std::sort(t.files.begin(), t.files.end());
    for (auto &e : fs::recursive_directory_iterator(CORE))
        if (e.is_regular_file() && !pycache(e.path())) t.all.push_back(fs::relative(e.path(), CORE).generic_string());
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

// ---- the chain to the upstream commit
struct Obj { std::string kind, dir, raw; };
static bool read_objects(const std::string &text, std::vector<Obj> &out) {
    size_t p = 0;
    while (p < text.size()) {
        size_t nl = text.find('\n', p);
        if (nl == std::string::npos) return false;
        std::istringstream h(text.substr(p, nl - p)); std::string kind, dir; size_t n;
        if (!(h >> kind >> n >> dir) || nl + 1 + n + 1 > text.size() || text[nl + 1 + n] != '\n') return false;
        out.push_back({kind, dir, text.substr(nl + 1, n)});
        p = nl + 1 + n + 1;
    }
    return !out.empty();
}
struct Entry { std::string mode, id; };
static std::map<std::string, Entry> tree_entries(const std::string &raw) {
    std::map<std::string, Entry> m; size_t p = 0;
    while (p < raw.size()) {
        size_t sp = raw.find(' ', p), z = raw.find('\0', sp);
        if (sp == std::string::npos || z == std::string::npos || z + 21 > raw.size()) break;
        m[raw.substr(sp + 1, z - sp - 1)] = {raw.substr(p, sp - p), hex(raw.substr(z + 1, 20))};
        p = z + 21;
    }
    return m;
}

static int chain(const std::string &objtext, const std::vector<Row> &rows, const Tree &t, bool quiet) {
    int bad = 0;
    auto red = [&](const std::string &m) { if (!quiet) printf("%s\n", m.c_str()); bad++; };
    std::vector<Obj> objs;
    if (!read_objects(objtext, objs)) { red("objects file unreadable"); return bad; }
    std::map<std::string, std::string> tree_raw;                   // dir -> raw tree
    std::string root_id;
    for (auto &o : objs) {
        if (o.kind == "commit") {
            if (git_id("commit", o.raw) != COMMIT) red("commit object does not hash to the commit id");
            if (o.raw.compare(0, 5, "tree ") != 0) red("commit object has no tree line"); else root_id = o.raw.substr(5, 40);
        } else if (o.kind == "tree") tree_raw[o.dir] = o.raw;
        else red("unknown object kind " + o.kind);
    }
    for (auto &kv : tree_raw) {                                    // every tree hashes to the id its parent names
        const std::string &dir = kv.first; std::string want;
        if (dir == ".") want = root_id;
        else {
            size_t sl = dir.rfind('/');
            std::string parent = sl == std::string::npos ? "." : dir.substr(0, sl), name = sl == std::string::npos ? dir : dir.substr(sl + 1);
            auto pt = tree_raw.find(parent);
            if (pt == tree_raw.end()) { red("no parent tree stored for " + dir); continue; }
            auto es = tree_entries(pt->second); auto e = es.find(name);
            if (e == es.end() || e->second.mode != "40000") { red("tree " + dir + " is not an entry of its parent"); continue; }
            want = e->second.id;
        }
        if (git_id("tree", kv.second) != want) red("tree " + dir + " does not hash to the id its parent names");
    }
    for (auto &r : rows) {                                         // every vendored file is a blob of its upstream path
        std::string up = r.path;
        for (const char *pre : {"vendor/msx_mister/", "app/data/msx_mister/"})
            if (up.compare(0, strlen(pre), pre) == 0) { up = up.substr(strlen(pre)); break; }
        size_t sl = up.rfind('/');
        std::string dir = sl == std::string::npos ? "." : up.substr(0, sl), name = sl == std::string::npos ? up : up.substr(sl + 1);
        auto tr = tree_raw.find(dir);
        if (tr == tree_raw.end()) { red("upstream tree not stored for " + r.path); continue; }
        auto es = tree_entries(tr->second); auto e = es.find(name);
        std::string d;
        if (e == es.end() || e->second.mode != "100644") { red("not a blob of the upstream commit: " + r.path); continue; }
        if (!t.read(r.path, d) || git_id("blob", d) != e->second.id) red("differs from the upstream blob: " + r.path);
    }
    return bad;
}

// returns the number of problems, prints each
static int verify(const std::string &manifest_text, const std::string &objtext, const Tree &t, bool quiet) {
    std::string commit; std::vector<Row> rows; int bad = 0;
    if (!read_manifest(manifest_text, commit, rows)) { if (!quiet) puts("manifest unreadable"); return 1; }
    if (commit != COMMIT) { if (!quiet) printf("manifest commit %s\n", commit.c_str()); bad++; }
    std::set<std::string> listed;
    std::vector<std::string> paths;
    for (auto &r : rows) {
        listed.insert(r.path); paths.push_back(r.path);
        std::string d;
        if (!t.read(r.path, d)) { if (!quiet) printf("missing: %s\n", r.path.c_str()); bad++; continue; }
        if (d.size() != r.size || sha256(d) != r.sha) { if (!quiet) printf("changed: %s\n", r.path.c_str()); bad++; }
        if (rom_like(r.path) && !cbios(r.path)) { if (!quiet) printf("ROM-like in the list: %s\n", r.path.c_str()); bad++; }
    }
    for (auto &f : t.files)
        if (!listed.count(f)) { if (!quiet) printf("unlisted: %s\n", f.c_str()); bad++; }
    for (auto &f : t.all)
        if (rom_like(f) && !cbios(f)) { if (!quiet) printf("ROM-like: %s\n", f.c_str()); bad++; }
    std::sort(paths.begin(), paths.end());
    std::string joined;
    for (size_t i = 0; i < paths.size(); i++) joined += (i ? "\n" : "") + paths[i];
    if (rows.size() != ROWS || sha256(joined) != PATHS_SHA256) { if (!quiet) puts("the set of files is not the pinned one"); bad++; }
    bad += chain(objtext, rows, t, quiet);
    return bad;
}

// ---- S1.7 the patched copies. `files` holds the bytes of every rtl/**/*.diff, its copy, and the vendored original it names (path relative to CORE)
typedef std::map<std::string, std::string> Files;

static std::vector<std::string> keep_lines(const std::string &s) {
    std::vector<std::string> v; size_t i = 0;
    while (i < s.size()) { size_t e = s.find('\n', i); e = e == std::string::npos ? s.size() : e + 1; v.push_back(s.substr(i, e - i)); i = e; }
    return v;
}

// unified diff, strict: the hunk's old start must be the line it stands at, every context and removed line must equal the original's, the counts must be right
static bool apply_diff(const std::string &orig, const std::string &diff, std::string &out, std::string &why) {
    std::vector<std::string> o = keep_lines(orig), d0 = keep_lines(diff), d;
    // "\ No newline at end of file" (diff -u of a file whose last line has no newline): the line before it has none either
    for (auto &l : d0) {
        if (!l.empty() && l[0] == '\\') { if (!d.empty() && !d.back().empty() && d.back().back() == '\n') d.back().pop_back(); continue; }
        d.push_back(l);
    }
    out.clear(); size_t pos = 0, i = 0;
    if (d.size() < 3 || d[0].compare(0, 6, "--- a/") != 0 || d[1].compare(0, 6, "+++ b/") != 0) { why = "no ---/+++ header"; return false; }
    i = 2;
    while (i < d.size()) {
        int a, b, c, e;
        if (sscanf(d[i].c_str(), "@@ -%d,%d +%d,%d @@", &a, &b, &c, &e) != 4) { why = "not a hunk header: " + d[i]; return false; }
        i++;
        size_t start = b == 0 ? (size_t)a : (size_t)a - 1;
        if (start < pos || start > o.size()) { why = "hunk out of order or out of the file"; return false; }
        while (pos < start) out += o[pos++];
        int nold = 0, nnew = 0;
        while (i < d.size() && (nold < b || nnew < e)) {
            const std::string &l = d[i]; char k = l[0]; std::string body = l.substr(1);
            if (k == ' ' || k == '-') {
                if (pos >= o.size() || o[pos] != body) { why = "line does not match the original at " + std::to_string(pos + 1); return false; }
                if (k == ' ') out += body;
                pos++; nold++; if (k == ' ') nnew++;
            } else if (k == '+') { out += body; nnew++; }
            else { why = "unsupported diff line: " + l; return false; }
            i++;
        }
        if (nold != b || nnew != e) { why = "hunk counts are wrong"; return false; }
    }
    while (pos < o.size()) out += o[pos++];
    return true;
}

// a patched copy of a vendored file: msx_package.sv, rtl/patched/*.sv and *.v, and the lever copies of the measurement variants (measure/lever/*.sv)
static bool is_copy(const std::string &p) {
    auto sv = [&](const char *dir) { size_t n = strlen(dir); return p.compare(0, n, dir) == 0 && p.size() > 3 && p.compare(p.size() - 3, 3, ".sv") == 0; };
    auto v = [&](const char *dir) { size_t n = strlen(dir); return p.compare(0, n, dir) == 0 && p.size() > 2 && p.compare(p.size() - 2, 2, ".v") == 0; };
    return p == "rtl/msx_package.sv" || sv("rtl/patched/") || v("rtl/patched/") || sv("measure/lever/") || v("measure/lever/");
}

// the number of defects: a diff that does not give its copy, a copy without a diff, a diff without a copy
static int check_patched(const Files &f, bool quiet) {
    int bad = 0;
    auto isdiff = [](const std::string &p) { return p.size() > 5 && p.compare(p.size() - 5, 5, ".diff") == 0; };
    int n = 0;
    for (auto &kv : f) {
        if (!isdiff(kv.first)) continue;
        const std::string copy = kv.first.substr(0, kv.first.size() - 5);
        std::string orig = kv.second.substr(0, kv.second.find('\n'));
        if (orig.compare(0, 6, "--- a/") != 0) { if (!quiet) printf("  %s: no '--- a/<path>' line\n", kv.first.c_str()); bad++; continue; }
        auto vo = f.find(std::string("vendor/msx_mister/rtl/") + orig.substr(6)), cp = f.find(copy);
        if (vo == f.end()) { if (!quiet) printf("  %s: names no vendored file (%s)\n", kv.first.c_str(), orig.c_str()); bad++; continue; }
        if (cp == f.end()) { if (!quiet) printf("  %s: no copy beside the diff\n", kv.first.c_str()); bad++; continue; }
        std::string got, why;
        if (!apply_diff(vo->second, kv.second, got, why)) { if (!quiet) printf("  %s: %s\n", kv.first.c_str(), why.c_str()); bad++; }
        else if (got != cp->second) { if (!quiet) printf("  %s: the diff applied to %s is not %s\n", kv.first.c_str(), orig.c_str() + 6, copy.c_str()); bad++; }
        else n++;
    }
    for (auto &kv : f) {
        const std::string &p = kv.first;
        bool copy = is_copy(p);
        if (copy && !f.count(p + ".diff")) { if (!quiet) printf("  %s has no .diff\n", p.c_str()); bad++; }
    }
    if (!quiet) printf("  %d diffs reproduce their copies\n", n);
    return bad;
}

static void load_patched(Files &f) {
    for (const char *top : {"rtl", "measure/lever"})
    for (auto &e : fs::recursive_directory_iterator(fs::path(CORE) / top)) {
        if (!e.is_regular_file()) continue;
        std::string rel = fs::relative(e.path(), CORE).generic_string(), body;
        bool diff = rel.size() > 5 && rel.compare(rel.size() - 5, 5, ".diff") == 0;
        bool copy = is_copy(rel);
        if (!diff && !copy) continue;
        read_disk(rel, body); f[rel] = body;
        if (diff) {
            std::string first = body.substr(0, body.find('\n')), v;
            if (first.compare(0, 6, "--- a/") == 0 && read_disk("vendor/msx_mister/rtl/" + first.substr(6), v)) f["vendor/msx_mister/rtl/" + first.substr(6)] = v;
        }
    }
}

int main() {
    // the hash itself, against the FIPS 180-4 vectors
    CHECK(sha256("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK(sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK(sha256(std::string(1000, 'a')) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3");

    std::string manifest, objects;
    CHECK(read_disk("app/data/MANIFEST.sha256", manifest));
    CHECK(read_disk("app/data/upstream-0aac8a5.objects", objects));
    Tree t = disk_tree();
    std::string commit; std::vector<Row> rows;
    CHECK(read_manifest(manifest, commit, rows));
    CHECK(commit == COMMIT);
    CHECK(rows.size() == ROWS && t.files.size() == rows.size());
    CHECK(verify(manifest, objects, t, false) == 0);                   // S1.1 to S1.4
    CHECK(system("python3 -I cores/msx/app/tools/make_notice.py --check") == 0);   // S1.5
    CHECK(system("python3 -I cores/msx/app/tools/make_variant.py --check") == 0);  // S1.8 cores/msx2/ is what the generator makes of cores/msx/ (a changed master moves it)
    CHECK(system("python3 -I cores/msx/app/tools/test_make_variant.py > /dev/null") == 0);   // S1.8 the generator's own checks

    // S1.6 control: each change must turn the check red
    if (rows.size() == ROWS) {
        const size_t vi = rows.size() / 2;
        const std::string victim = rows[vi].path;
        auto flipping = [&](const std::string &rel, std::string &out) {
            if (!read_disk(rel, out)) return false;
            if (rel == victim && !out.empty()) out[out.size() / 2] ^= 0x01;
            return true;
        };
        Tree flip = t; flip.read = flipping;
        CHECK(verify(manifest, objects, flip, true) == 2);             // the manifest row and the upstream blob both name the changed file
        // a changed byte with its manifest row rewritten: only the chain to upstream catches it
        std::string fd; flipping(victim, fd);
        std::string m3 = manifest, old_row = rows[vi].sha + " " + std::to_string(rows[vi].size) + " " + victim;
        size_t at = m3.find(old_row);
        CHECK(at != std::string::npos);
        if (at != std::string::npos) m3.replace(at, old_row.size(), sha256(fd) + " " + std::to_string(fd.size()) + " " + victim);
        CHECK(verify(m3, objects, flip, true) == 1);
        // an added file with a manifest row
        const std::string add = "vendor/msx_mister/rtl/extra/evil.sv";
        Tree extra = t; extra.files.push_back(add);
        extra.read = [&](const std::string &rel, std::string &out) { if (rel == add) { out = "module evil; endmodule\n"; return true; } return read_disk(rel, out); };
        std::string m4 = manifest + sha256("module evil; endmodule\n") + " 23 " + add + "\n";
        CHECK(verify(m4, objects, extra, true) >= 1);
        CHECK(verify(manifest, objects, extra, true) >= 1);            // without a row
        // a removed file together with its manifest row
        Tree gone = t; gone.files.erase(std::find(gone.files.begin(), gone.files.end(), victim));
        gone.read = [&](const std::string &rel, std::string &out) { return rel != victim && read_disk(rel, out); };
        std::string m5 = manifest; m5.erase(at, old_row.size() + 1);
        CHECK(verify(m5, objects, gone, true) >= 1);
        CHECK(verify(manifest, objects, gone, true) >= 1);             // row left in
        // ROMs: named in the list; added anywhere in cores/msx
        Tree rom = t; rom.files.push_back("app/data/msx_mister/tools/CreateMSXpack/ROM/ocm/ocm_iplrom.rom");
        rom.all.push_back("app/data/msx_mister/tools/CreateMSXpack/ROM/ocm/ocm_iplrom.rom");
        CHECK(verify(manifest, objects, rom, true) >= 1);
        Tree rom2 = t; rom2.all.push_back("lib/anywhere.rom");
        CHECK(verify(manifest, objects, rom2, true) >= 1);
        Tree rom3 = t; rom3.all.push_back("app/data/msx_mister/tools/CreateMSXpack/ROM/cbios/sub/x.rom");   // a C-BIOS name one level too deep
        CHECK(verify(manifest, objects, rom3, true) >= 1);
        std::string m6 = manifest + sha256("") + " 0 app/data/msx_mister/tools/CreateMSXpack/ROM/ocm/ocm_iplrom.rom\n";
        CHECK(verify(m6, objects, t, true) >= 1);                      // a ROM row in the manifest
        // the commit line, and the objects file
        std::string m2 = manifest; m2.replace(m2.find(COMMIT), 8, "deadbeef");
        CHECK(verify(m2, objects, t, true) >= 1);
        std::string o2 = objects; o2[o2.find("tree ") + 7] ^= 1;          // a byte of the commit object
        CHECK(verify(manifest, o2, t, true) >= 1);
    }

    // S1.7 the patched copies, and its controls
    Files pf; load_patched(pf);
    CHECK(pf.size() >= 40);   // the copies and their diffs: msx_package.sv, the .sv and .v of rtl/patched, those of measure/lever (none now)
    CHECK(check_patched(pf, false) == 0);
    {
        std::string a, b;
        for (auto &kv : pf) if (kv.first.compare(0, 12, "rtl/patched/") == 0 && kv.first.size() > 3 && kv.first.compare(kv.first.size() - 3, 3, ".sv") == 0) { a = kv.first; break; }
        for (auto &kv : pf) if (kv.first.size() > 5 && kv.first.compare(kv.first.size() - 5, 5, ".diff") == 0 && kv.first != a + ".diff" && kv.first.compare(0, 12, "rtl/patched/") == 0) { b = kv.first; break; }
        CHECK(!a.empty() && !b.empty());
        Files c1 = pf; c1[a][c1[a].size() / 2] ^= 0x01;                        // a copy changed, its diff left alone
        CHECK(check_patched(c1, true) == 1);
        Files c2 = pf; { std::string &d = c2[b]; size_t at = d.find("\n+", d.find("\n@@")); c2[b][at + 2] ^= 0x01; }   // a diff changed (a '+' line), its copy left alone
        CHECK(check_patched(c2, true) == 1);
        Files c3 = pf; c3.erase(a + ".diff");                                   // a copy without its diff
        CHECK(check_patched(c3, true) == 1);
        Files c4 = pf; c4.erase(b.substr(0, b.size() - 5));                     // a diff without its copy
        CHECK(check_patched(c4, true) == 1);
        Files c5 = pf; c5["rtl/patched/evil.sv.diff"] = "--- a/evil.sv\n+++ b/evil.sv\n@@ -1,1 +1,1 @@\n-x\n+y\n";   // a diff that names no vendored file
        CHECK(check_patched(c5, true) >= 1);
        {   // the lever copies of measure/lever/ are checked like the others (check_patched takes both folders alike); there is none since msx_tcface (the lever N4 TC + N5 is retired), so the controls
            // run on rtl/patched/nvram.sv (built by sim/nv/ only): a changed copy, a diff without its copy, a copy without its diff
            std::string l = "rtl/patched/nvram.sv";
            CHECK(pf.count(l) && pf.count(l + ".diff"));
            Files c7 = pf; c7[l][c7[l].size() / 2] ^= 0x01;
            CHECK(check_patched(c7, true) == 1);
            Files c8 = pf; c8.erase(l);
            CHECK(check_patched(c8, true) == 1);
            Files c9 = pf; c9.erase(l + ".diff");
            CHECK(check_patched(c9, true) == 1);
        }
        {   // the .v copies of rtl/patched/ (IKAOPLL_op.v, jt49_exp.v: the N3 attribute) are checked too: a changed copy, a copy without its diff
            std::string l = "rtl/patched/jt49_exp.v";
            CHECK(pf.count(l) && pf.count(l + ".diff") && pf.count("rtl/patched/IKAOPLL_op.v"));
            Files c10 = pf; c10[l][c10[l].size() / 2] ^= 0x01;
            CHECK(check_patched(c10, true) == 1);
            Files c11 = pf; c11.erase(l + ".diff");
            CHECK(check_patched(c11, true) == 1);
        }
        Files c6 = pf; { std::string &d = c6[b]; size_t at = d.find("@@ -"); d.insert(at + 4, "1"); }   // a hunk that stands at another line: offset 0, so red
        CHECK(check_patched(c6, true) == 1);
    }
    printf("%s\n", fails ? "test_vendor: RED" : "test_vendor: green");
    return fails ? 1 : 0;
}
