// SPDX-License-Identifier: GPL-3.0-or-later
// WP6 of the MSX core (docs/specs/msx-architecture.md 9.2): the machine bench. msx_top as the lint list of core.toml gives it, on an ideal memory: ch1..ch3 answer
// from a flat array in one clock (no DDR2, no cache), the DDR2 staging side (ddram.sv's Avalon master) from a second array. A machine is loaded the way the
// vendored loader does it (memory_upload.sv): the pack that the app's writer (app/lib/msxpack.cc, WP8) makes goes to the staging area at DDR3_ROM_PACK, the
// database to DDR3_DB, then the download strobe of index 6 and 1 (architecture 3.5, "download emulation"), then the machine runs.
//
//   tb_machine --rom-dir <dir> --machine <id of the table> [--rom name=file]... [--db <vampier.db>] [--frames N] [--hash a,b,c] [--ppm dir]
//              [--sig] [--max-clk N]
//   --frames N      run until N frames after the release (a frame ends at the rising edge of video_vs); print the SHA-1 of every frame in --hash
//   --ppm dir       write the frames of --hash as dir/frame_<n>.ppm (to look at them)
//   --sig           run until the Z80 test program has written its signature record into the system memory (magic "Z80T" at a 16-byte boundary), print it
//   --rom name=file the ROM the pack writer asks for under that openMSX file name is the file's bytes (the test program takes the main ROM's place)
// Output lines start with a keyword (loaded, frame, signature, error) that sim/machine/machine.sh reads.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>
#include <map>
#include <fstream>
#include <iterator>
#include <sys/stat.h>
#include "verilated.h"
#include "Vmsx_top.h"
#include "msxpack.h"

typedef std::vector<uint8_t> Bytes;

// ---- SHA-1 (RFC 3174)
struct Sha1 {
    uint32_t h[5] = {0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0};
    uint8_t buf[64];
    uint64_t len = 0;
    uint32_t fill = 0;
    static uint32_t rol(uint32_t v, int n) { return (v << n) | (v >> (32 - n)); }
    void block(const uint8_t *p)
    {
        uint32_t w[80];
        for (int i = 0; i < 16; i++) w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
        for (int i = 16; i < 80; i++) w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
        for (int i = 0; i < 80; i++) {
            uint32_t f, k;
            if (i < 20) { f = (b & c) | (~b & d); k = 0x5A827999; }
            else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
            else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
            else { f = b ^ c ^ d; k = 0xCA62C1D6; }
            const uint32_t t = rol(a, 5) + f + e + k + w[i];
            e = d; d = c; c = rol(b, 30); b = a; a = t;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
    }
    void add(const uint8_t *p, size_t n)
    {
        len += n;
        while (n) {
            const size_t k = std::min<size_t>(n, 64 - fill);
            memcpy(buf + fill, p, k);
            fill += (uint32_t)k; p += k; n -= k;
            if (fill == 64) { block(buf); fill = 0; }
        }
    }
    std::string hex()
    {
        const uint64_t bits = len * 8;
        const uint8_t one = 0x80, zero = 0;
        add(&one, 1);
        while (fill != 56) add(&zero, 1);
        uint8_t l[8];
        for (int i = 0; i < 8; i++) l[i] = (uint8_t)(bits >> (56 - 8 * i));
        add(l, 8);
        char s[41];
        for (int i = 0; i < 5; i++) snprintf(s + 8 * i, 9, "%08x", h[i]);
        return s;
    }
};

static std::string sha1_of(const Bytes &b) { Sha1 s; s.add(b.data(), b.size()); return s.hex(); }

static bool slurp(const std::string &path, Bytes &out)
{
    std::ifstream f(path, std::ios::binary);
    if (!f) return false;
    out.assign(std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>());
    return true;
}

// ---- the ROM files the pack writer is offered: the openMSX name picks the file in --rom-dir (its SHA-1 must be the definition's), or a --rom override
struct Roms {
    std::string dir;
    std::map<std::string, std::string> over;       // openMSX name -> path of the bytes that stand in for it
    std::vector<Bytes> files;                      // token -> bytes
};

static bool io_find(void *ctx, const char *name, const char *sha1, uint32_t *size, uint32_t *token)
{
    Roms *r = (Roms *)ctx;
    Bytes b;
    auto o = r->over.find(name);
    if (o != r->over.end()) {
        if (!slurp(o->second, b)) return false;
    } else {
        if (!slurp(r->dir + "/" + name, b)) return false;
        if (sha1_of(b) != sha1) { fprintf(stderr, "error: %s in %s has SHA-1 %s, the definition says %s\n", name, r->dir.c_str(), sha1_of(b).c_str(), sha1); return false; }
    }
    r->files.push_back(b);
    *token = (uint32_t)r->files.size() - 1;
    *size = (uint32_t)b.size();
    return true;
}

static uint32_t io_read(void *ctx, uint32_t token, uint32_t off, uint8_t *dst, uint32_t len)
{
    Roms *r = (Roms *)ctx;
    const Bytes &b = r->files[token];
    if (off >= b.size()) return 0;
    const uint32_t n = std::min<uint32_t>(len, (uint32_t)b.size() - off);
    memcpy(dst, b.data() + off, n);
    return n;
}

// ---- the DDR2 side (what ddram.sv talks to) and the system memory (ch1..ch3)
enum : uint32_t { DDR3_ROM_PACK = 0x0000000, DDR3_FW_PACK = 0x0800000, DDR3_DB = 0x1600000, DDR3_SIZE = 0x4001000, SYSMEM_SIZE = 1u << 27 };
static uint8_t *ddr, *sysmem;

static Vmsx_top *top;
static uint64_t clks;

// frame capture: the pixels with DE high on ce_pix, one line per DE run, closed by the rising edge of video_vs
struct Frame {
    std::vector<std::vector<uint8_t>> lines;     // RGB triples
    std::string hash;
    unsigned width() const { size_t w = 0; for (auto &l : lines) w = std::max(w, l.size() / 3); return (unsigned)w; }
};

static Frame cur;
static std::vector<uint8_t> line;
static bool de_q, vs_q, have_vs;
static uint64_t frames;                          // frames completed since the release
static bool released;

static std::string frame_hash(const Frame &f)
{
    Sha1 s;
    const uint32_t n = (uint32_t)f.lines.size();
    uint8_t hd[4] = {(uint8_t)n, (uint8_t)(n >> 8), (uint8_t)(n >> 16), (uint8_t)(n >> 24)};
    s.add(hd, 4);
    for (auto &l : f.lines) {
        const uint32_t w = (uint32_t)(l.size() / 3);
        uint8_t lw[4] = {(uint8_t)w, (uint8_t)(w >> 8), (uint8_t)(w >> 16), (uint8_t)(w >> 24)};
        s.add(lw, 4);
        s.add(l.data(), l.size());
    }
    return s.hex();
}

static void write_ppm(const Frame &f, const std::string &path)
{
    const unsigned w = f.width(), h = (unsigned)f.lines.size();
    FILE *fp = fopen(path.c_str(), "wb");
    if (!fp) { fprintf(stderr, "error: cannot write %s\n", path.c_str()); return; }
    fprintf(fp, "P6\n%u %u\n255\n", w, h);
    for (auto &l : f.lines) {
        fwrite(l.data(), 1, l.size(), fp);
        for (size_t k = l.size() / 3; k < w; k++) { const uint8_t z[3] = {0, 0, 0}; fwrite(z, 1, 3, fp); }
    }
    fclose(fp);
}

// the state of the memory models, applied at the rising edge from the outputs as they stood before it
struct Pending {
    uint8_t ch1_q = 0xFF, ch3_q = 0xFF, ch2_q = 0xFF;
    bool ch2_done = false;
    bool ddr_ready = false;
    uint64_t ddr_dout = 0;
    int ddr_delay = 0;
    uint64_t ddr_addr = 0;
    bool ddr_pend = false;
};
static Pending pend;
static int trace_n;

static std::vector<std::pair<uint64_t, Frame>> kept;       // (frame number, frame) of the wanted ones
static std::vector<uint64_t> want;

static void sample_video()
{
    const bool de = top->video_de, ce = top->video_ce_pix, vs = top->video_vs;
    if (ce && de) { line.push_back(top->video_r); line.push_back(top->video_g); line.push_back(top->video_b); }
    if (de_q && !de) { cur.lines.push_back(line); line.clear(); }
    if (have_vs && vs && !vs_q) {               // the rising edge of VS ends a frame
        if (released) {
            frames++;
            for (uint64_t w : want) if (w == frames) { cur.hash = frame_hash(cur); kept.push_back({frames, cur}); }
        }
        cur.lines.clear();
    }
    de_q = de; vs_q = vs; have_vs = true;
}

// one clock: memory models see the outputs as they are before the edge, their answers appear after it
static void tick()
{
    top->clk = 0;
    top->eval();
    sample_video();
    // ---- ch1: read at the edge where cs is up and rnw, write where cs and not rnw
    Pending n = pend;
    if (top->ch1_ram_cs) {
        const uint32_t a = top->ch1_addr & (SYSMEM_SIZE - 1);
        if (trace_n > 0 && released) { trace_n--; printf("ch1 %s %06x %02x\n", top->ch1_rnw ? "rd" : "wr", a, top->ch1_rnw ? sysmem[a] : top->ch1_data); }
        if (top->ch1_rnw) n.ch1_q = sysmem[a]; else sysmem[a] = top->ch1_data;
    }
    if (top->ch2_ram_cs) {
        const uint32_t a = top->ch2_addr & (SYSMEM_SIZE - 1);
        if (top->ch2_rnw) n.ch2_q = sysmem[a]; else sysmem[a] = top->ch2_data;
    }
    n.ch2_done = top->ch2_ram_cs;
    if (top->ch3_ram_cs) {
        const uint32_t a = top->ch3_addr & (SYSMEM_SIZE - 1);
        if (top->ch3_rnw) n.ch3_q = sysmem[a]; else sysmem[a] = top->ch3_data;
    }
    // ---- the DDR2 staging: a read answers 3 clocks later with the 8-byte word, a write is applied at once; BUSY stays low
    n.ddr_ready = false;
    if (pend.ddr_pend && --n.ddr_delay <= 0) {
        n.ddr_ready = true;
        n.ddr_pend = false;
        uint64_t v = 0;
        for (int i = 7; i >= 0; i--) v = (v << 8) | ddr[(pend.ddr_addr + (uint64_t)i) % DDR3_SIZE];
        n.ddr_dout = v;
    }
    if (top->DDRAM_RD) { n.ddr_pend = true; n.ddr_delay = 3; n.ddr_addr = ((uint64_t)top->DDRAM_ADDR & 0x1FFFFFF) << 3; }
    if (top->DDRAM_WE) {
        const uint64_t a = ((uint64_t)top->DDRAM_ADDR & 0x1FFFFFF) << 3;
        for (int i = 0; i < 8; i++) if ((top->DDRAM_BE >> i) & 1) ddr[(a + (uint64_t)i) % DDR3_SIZE] = (uint8_t)(top->DDRAM_DIN >> (8 * i));
    }
    top->clk = 1;
    top->eval();
    pend = n;
    top->ch1_q = n.ch1_q; top->ch2_q = n.ch2_q; top->ch3_q = n.ch3_q;
    top->ch2_done = n.ch2_done;
    top->DDRAM_DOUT = n.ddr_dout; top->DDRAM_DOUT_READY = n.ddr_ready;
    clks++;
}

// the Z80 test program's record: "Z80T", then 12 bytes (generator tools: z80gen.py). The system memory is scanned for the magic at 16-byte boundaries.
static bool find_sig(uint8_t *rec, uint32_t *at = nullptr)
{
    for (uint32_t a = 0; a + 16 <= SYSMEM_SIZE; a += 16) {
        if (sysmem[a] == 'Z' && sysmem[a + 1] == '8' && sysmem[a + 2] == '0' && sysmem[a + 3] == 'T') { memcpy(rec, sysmem + a, 16); if (at) *at = a; return true; }
    }
    return false;
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    Roms roms;
    std::string machine, dbpath, ppmdir, findhex;
    std::vector<std::pair<uint32_t, uint32_t>> dumps;
    uint64_t nframes = 0, maxclk = 4000000000ull;
    bool sig = false;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() -> std::string { if (i + 1 >= argc) { fprintf(stderr, "error: %s needs a value\n", a.c_str()); exit(2); } return argv[++i]; };
        if (a == "--rom-dir") roms.dir = next();
        else if (a == "--machine") machine = next();
        else if (a == "--db") dbpath = next();
        else if (a == "--frames") nframes = strtoull(next().c_str(), nullptr, 10);
        else if (a == "--max-clk") maxclk = strtoull(next().c_str(), nullptr, 10);
        else if (a == "--ppm") ppmdir = next();
        else if (a == "--sig") sig = true;
        else if (a == "--trace") trace_n = atoi(next().c_str());
        else if (a == "--find") findhex = next();                   // debugging: the system addresses where these bytes (hex) are found after the run
        else if (a == "--dump") { std::string v = next(); size_t c = v.find(':'); dumps.push_back({(uint32_t)strtoul(v.substr(0, c).c_str(), nullptr, 0), (uint32_t)strtoul(v.substr(c + 1).c_str(), nullptr, 0)}); }
        else if (a == "--hash") { std::string l = next(); size_t p = 0; while (p < l.size()) { size_t q = l.find(',', p); if (q == std::string::npos) q = l.size(); want.push_back(strtoull(l.substr(p, q - p).c_str(), nullptr, 10)); p = q + 1; } }
        else if (a == "--rom") { std::string v = next(); size_t e = v.find('='); if (e == std::string::npos) { fprintf(stderr, "error: --rom name=file\n"); return 2; } roms.over[v.substr(0, e)] = v.substr(e + 1); }
        else if (a.rfind("+verilator", 0) == 0 || a.rfind("+", 0) == 0) continue;
        else { fprintf(stderr, "error: unknown argument %s\n", a.c_str()); return 2; }
    }
    if (machine.empty() || roms.dir.empty()) { fprintf(stderr, "usage: tb_machine --rom-dir <dir> --machine <id> [--rom name=file] [--db file] [--frames N] [--hash a,b] [--ppm dir] [--sig] [--max-clk N]\n"); return 2; }

    // ---- the pack of the app's writer
    uint32_t idx = 0xFFFFFFFF;
    for (uint32_t i = 0; i < msxpack::machine_count(); i++) {
        msxpack::MachineInfo mi;
        msxpack::machine_info(i, &mi);
        if (machine == mi.id) { idx = i; break; }
    }
    if (idx == 0xFFFFFFFF) { printf("error: no machine %s in the table\n", machine.c_str()); return 1; }
    static msxpack::Writer w;
    msxpack::Io io = {&roms, io_find, io_read};
    static msxpack::Missing miss[16];
    uint32_t nmiss = 0;
    const int rc = msxpack::writer_machine(&w, idx, &io, miss, 16, &nmiss);
    if (rc != msxpack::PACK_OK) {
        printf("error: the pack of %s: %s\n", machine.c_str(), rc == msxpack::PACK_MISSING ? "a ROM is missing" : msxpack::writer_error(&w));
        for (uint32_t i = 0; i < nmiss && i < 16; i++) printf("error:   missing %s %s\n", miss[i].name, miss[i].sha1);
        return 1;
    }
    ddr = (uint8_t *)calloc(DDR3_SIZE, 1);
    sysmem = (uint8_t *)calloc(SYSMEM_SIZE, 1);
    const uint64_t psize = msxpack::writer_size(&w);
    if (psize >= DDR3_FW_PACK) { printf("error: the pack (%llu bytes) does not fit the staging area below the firmware pack\n", (unsigned long long)psize); return 1; }
    uint64_t got = 0;
    for (;;) {
        const uint32_t n = msxpack::writer_read(&w, ddr + DDR3_ROM_PACK + got, 65536);
        if (!n) break;
        got += n;
    }
    if (msxpack::writer_error(&w) || got != psize) { printf("error: the pack stream: %s\n", msxpack::writer_error(&w) ? msxpack::writer_error(&w) : "short"); return 1; }
    Bytes db;
    if (!dbpath.empty()) {
        if (!slurp(dbpath, db) || db.size() >= 0x100000) { printf("error: cannot take the database %s\n", dbpath.c_str()); return 1; }
        memcpy(ddr + DDR3_DB, db.data(), db.size());
    }
    printf("loaded machine %s pack %llu bytes sha1 %s\n", machine.c_str(), (unsigned long long)psize, sha1_of(Bytes(ddr, ddr + psize)).c_str());

    top = new Vmsx_top;
    // inputs at rest
    memset(&top->status, 0, sizeof top->status);
    top->ch1_ready = top->ch2_ready = top->ch3_ready = 1;
    top->ch1_done = top->ch3_done = 1;
    top->DDRAM_BUSY = 0;
    top->tape_adc = 0;
    top->osd_status = 0;
    top->rst_core_async = 1;
    for (int i = 0; i < 64; i++) tick();
    top->rst_core_async = 0;
    for (int i = 0; i < 64; i++) tick();

    // ---- the download events (architecture 3.5): ioctl_download high with ioctl_addr = size for a few clocks, then low
    auto download = [&](unsigned index, uint32_t size) {
        top->ioctl_index = index; top->ioctl_addr = size; top->ioctl_download = 1;
        for (int i = 0; i < 8; i++) tick();
        top->ioctl_download = 0;
        for (int i = 0; i < 8; i++) tick();
    };
    if (!db.empty()) download(6, (uint32_t)db.size());
    download(1, (uint32_t)psize);
    // wait: the upload starts and ends, the save loader is done
    uint64_t t0 = clks;
    bool saw_busy = false;
    while (clks - t0 < 200000000ull) {
        tick();
        if (top->upload_busy) saw_busy = true;
        if (saw_busy && !top->upload_busy && !top->nv_busy) break;
    }
    if (!saw_busy || top->upload_busy || top->nv_busy) { printf("error: the load did not finish (busy seen %d, upload_busy %d, nv_busy %d, info_req %d, info %d)\n", saw_busy, top->upload_busy, top->nv_busy, top->info_req, top->info); return 1; }
    printf("loaded upload took %llu clocks, info_req %d info %d\n", (unsigned long long)(clks - t0), top->info_req, top->info);
    if (top->info_req) { printf("error: the loader reports error code %d\n", top->info); return 1; }
    // the machine is released with `reset` falling
    uint64_t guard = 0;
    while (top->reset && guard++ < 1000000) tick();
    if (top->reset) { printf("error: the machine stays in reset\n"); return 1; }
    released = true; frames = 0; cur.lines.clear(); line.clear();
    printf("released at clock %llu\n", (unsigned long long)clks);

    uint64_t last_report = 0;
    uint8_t rec[16];
    const uint64_t start = clks;
    while (clks - start < maxclk) {
        tick();
        if (nframes && frames >= nframes) break;
        if (sig && (clks & 0xFFFFF) == 0 && find_sig(rec)) break;
        if (frames != last_report && frames % 50 == 0) { fprintf(stderr, "frame %llu clock %llu\n", (unsigned long long)frames, (unsigned long long)(clks - start)); last_report = frames; }
    }
    int rcode = 0;
    for (auto &k : kept) {
        printf("frame %llu %ux%u %s\n", (unsigned long long)k.first, k.second.width(), (unsigned)k.second.lines.size(), k.second.hash.c_str());
        if (!ppmdir.empty()) write_ppm(k.second, ppmdir + "/frame_" + std::to_string(k.first) + ".ppm");
    }
    for (uint64_t wf : want) { bool f = false; for (auto &k : kept) f |= k.first == wf; if (!f) { printf("error: frame %llu was not reached (%llu frames)\n", (unsigned long long)wf, (unsigned long long)frames); rcode = 1; } }
    if (sig) {
        uint32_t at = 0;
        if (find_sig(rec, &at)) {
            printf("signature");
            for (int i = 0; i < 16; i++) printf(" %02x", rec[i]);
            printf("\ntable");
            for (int i = 0; i < 4 * rec[5]; i++) printf(" %02x", sysmem[at + 16 + i]);
            printf("\n");
        } else { printf("error: no signature record in %llu clocks\n", (unsigned long long)(clks - start)); rcode = 1; }
    }
    if (!findhex.empty()) {
        Bytes pat;
        for (size_t i = 0; i + 1 < findhex.size(); i += 2) pat.push_back((uint8_t)strtoul(findhex.substr(i, 2).c_str(), nullptr, 16));
        for (uint32_t a = 0; a + pat.size() <= SYSMEM_SIZE; a++) if (!memcmp(sysmem + a, pat.data(), pat.size())) printf("found 0x%06x\n", a);
    }
    for (auto &d : dumps) {
        printf("dump 0x%06x:", d.first);
        for (uint32_t i = 0; i < d.second; i++) printf(" %02x", sysmem[(d.first + i) & (SYSMEM_SIZE - 1)]);
        printf("\n");
    }
    printf("state reset %d upload_busy %d nv_busy %d info_req %d info %d\n", top->reset, top->upload_busy, top->nv_busy, top->info_req, top->info);
    printf("done frames %llu clocks %llu\n", (unsigned long long)frames, (unsigned long long)(clks - start));
    delete top;
    return rcode;
}
