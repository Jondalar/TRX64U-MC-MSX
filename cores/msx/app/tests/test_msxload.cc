// SPDX-License-Identifier: GPL-3.0-or-later
// Host test of the loader's app side (app/lib/msxload.cc). The equivalence with memory_upload is the bench sim/loader/ (Verilator); this is what needs no simulator:
//   L1  the numbers msxload uses for devices, mappers, blocks, records are those of rtl/msx_package.sv (read from the file; run from the repository root)
//   L2  write_tables writes each byte of the loader page's tables exactly once, inside the map, and what it writes decodes to the table
//   L3  a small pack walks to the tables it should (4 blocks of RAM: ref, offset, mapper, the power-on bytes, the end of memory)
//   L4  the load sequence: hold first, tables, wait for STATUS b3, release b2, wait for b3 to fall, invalidate; a status that never comes is ERR_IO
//   L5  the limit: a fill over mem_limit is ERR_NO_MEMORY after the bytes that fit; every error code has a text
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <vector>
#include "msxload.h"

using namespace msxload;
static int fails;
#define CHECK(c) do { const bool ok_ = (c); if (!ok_) printf("FAIL line %d: %s\n", __LINE__, #c); else printf("ok   line %d: %s\n", __LINE__, #c); fails += !ok_; } while (0)

// the position of `name` in the enum `type` of rtl/msx_package.sv
static int enum_pos(const std::string &src, const char *type, const char *name)
{
    const size_t e = src.find(std::string("} ") + type + ";");
    if (e == std::string::npos) return -1;
    const size_t b = src.rfind("typedef enum", e);
    std::string body = src.substr(src.find('{', b) + 1, e - src.find('{', b) - 1);
    std::string clean;
    for (size_t i = 0; i < body.size(); i++) {
        if (body.compare(i, 2, "//") == 0) { while (i < body.size() && body[i] != '\n') i++; continue; }
        clean += body[i];
    }
    std::stringstream ss(clean);
    std::string tok;
    int n = 0;
    while (std::getline(ss, tok, ',')) {
        std::stringstream t(tok);
        std::string w;
        t >> w;
        if (w == name) return n;
        n++;
    }
    return -1;
}

struct Rec {
    std::map<uint32_t, int> count;
    std::map<uint32_t, uint8_t> val;
    std::vector<std::string> log;
    uint8_t ctrl = 0;
    int polls = 0, inval = 0;
    uint32_t ms = 0;
    bool never = false;
    int stage = 0;
};
static void r_ld(void *c, uint32_t off, uint8_t v) { Rec *r = (Rec *)c; r->count[off]++; r->val[off] = v; r->log.push_back("ld"); }
static uint8_t r_get(void *c) { return ((Rec *)c)->ctrl; }
static void r_set(void *c, uint8_t v) { Rec *r = (Rec *)c; r->ctrl = v; r->log.push_back(std::string("ctrl ") + std::to_string(v)); }
static uint8_t r_status(void *c)
{
    Rec *r = (Rec *)c;
    r->polls++;
    if (r->never) return 0;
    // b3 rises after the tables, and falls once b2 is clear
    return (r->ctrl & CTRL_LOAD_HOLD) && r->polls > 2 ? STATUS_LOAD_DONE : 0;
}
static void r_inval(void *c) { ((Rec *)c)->inval++; ((Rec *)c)->log.push_back("inval"); }
static uint32_t r_now(void *c) { return ((Rec *)c)->ms; }
static void r_delay(void *c, uint32_t ms) { ((Rec *)c)->ms += ms; }

struct MemT { std::map<uint32_t, uint8_t> m; };
static void m_write(void *c, uint32_t a, const uint8_t *p, uint32_t n) { MemT *m = (MemT *)c; for (uint32_t i = 0; i < n; i++) m->m[a + i] = p[i]; }
struct BP { std::vector<uint8_t> b; size_t pos = 0; };
static bool bp_rewind(void *c) { ((BP *)c)->pos = 0; return true; }
static uint32_t bp_read(void *c, uint8_t *d, uint32_t cap)
{
    BP *p = (BP *)c;
    uint32_t n = (uint32_t)std::min<size_t>(cap, p->b.size() - p->pos);
    memcpy(d, p->b.data() + p->pos, n);
    p->pos += n;
    return n;
}

int main()
{
    // L1
    std::ifstream f("cores/msx/rtl/msx_package.sv");
    std::stringstream ss;
    ss << f.rdbuf();
    const std::string pkg = ss.str();
    CHECK(!pkg.empty());
    CHECK(enum_pos(pkg, "device_t", "DEV_NONE") == id::DEV_NONE);
    CHECK(enum_pos(pkg, "device_t", "DEV_OPLL") == id::DEV_OPLL);
    CHECK(enum_pos(pkg, "device_t", "DEV_SCC") == id::DEV_SCC);
    CHECK(enum_pos(pkg, "device_t", "DEV_WD2793") == id::DEV_WD2793);
    CHECK(enum_pos(pkg, "device_t", "DEV_MSX2_RAM") == id::DEV_MSX2_RAM);
    CHECK(enum_pos(pkg, "device_t", "DEV_LATCH_PORT") == id::DEV_LATCH_PORT);
    CHECK(enum_pos(pkg, "device_t", "DEV_PSG") == id::DEV_PSG);
    CHECK(enum_pos(pkg, "device_t", "DEV_RESET_STATUS") == id::DEV_RESET_STATUS);
    CHECK(enum_pos(pkg, "device_t", "DEV_TC8566AF") == id::DEV_TC8566AF);
    CHECK(enum_pos(pkg, "device_t", "DEV_OPM") == id::DEV_OPM);
    CHECK(enum_pos(pkg, "device_t", "DEV_DAC") == id::DEV_DAC);
    CHECK(enum_pos(pkg, "device_t", "DEV_OPL4") == id::DEV_OPL4);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_OFFSET") == id::MAPPER_OFFSET);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_ASCII16X") == id::MAPPER_ASCII16X);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_KUC") == id::MAPPER_KUC);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_YAMANOOTO") == id::MAPPER_YAMANOOTO);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_MFRSD3") == id::MAPPER_MFRSD3);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_MFRSD1") == id::MAPPER_MFRSD1);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_FSA1FM1") == id::MAPPER_FSA1FM1);
    CHECK(enum_pos(pkg, "mapper_typ_t", "MAPPER_PANASONIC_RAM") == id::MAPPER_PANASONIC_RAM);
    CHECK(enum_pos(pkg, "block_t", "BLOCK_RAM") == id::BLOCK_RAM);
    CHECK(enum_pos(pkg, "block_t", "BLOCK_FLASH") == id::BLOCK_FLASH);
    CHECK(enum_pos(pkg, "block_t", "BLOCK_REF_SHARED_MEM") == id::BLOCK_REF_SHARED_MEM);
    CHECK(enum_pos(pkg, "block_t", "BLOCK_EXPANDER") == id::BLOCK_EXPANDER);
    CHECK(enum_pos(pkg, "conf_t", "CONF_END") == id::CONF_END);
    CHECK(enum_pos(pkg, "conf_t", "CONF_ID") == id::CONF_ID);
    CHECK(enum_pos(pkg, "cart_typ_t", "CART_TYP_ROM") == CART_TYP_ROM);
    CHECK(enum_pos(pkg, "cart_typ_t", "CART_TYP_EMPTY") == CART_TYP_EMPTY);
    CHECK(enum_pos(pkg, "error_t", "ERR_ROM_TOO_BIG") == ERR_ROM_TOO_BIG);
    CHECK(enum_pos(pkg, "error_t", "ERR_NO_MEMORY") == ERR_NO_MEMORY);
    CHECK(enum_pos(pkg, "error_t", "ERR_NOT_FW_CONF") == ERR_NOT_FW_CONF);

    // L2: every table byte once, decoding back
    Result r;
    memset(&r, 0, sizeof r);
    for (int i = 0; i < 64; i++) r.t.lay[i] = 0x91234u + (uint32_t)i * 0x1111u & 0xFFFFF;
    for (int i = 0; i < 16; i++) r.t.ram[i] = 0x123456789ABCull * (i + 1) & ((1ull << 45) - 1);
    r.t.fw_block = 0x8000000000000201ull;
    for (int i = 0; i < 4; i++) { r.t.sram[i].addr = 0x7654321u + i; r.t.sram[i].size = (uint16_t)(0xA5A0 + i); r.t.exp[i].en = i & 1; r.t.exp[i].wo = i & 2; r.t.exp[i].init = (uint8_t)(0x10 + i); }
    for (int i = 0; i < 8; i++) { r.t.iomem[i].memory = 0x1234567u + i; r.t.iomem[i].size = (uint8_t)(0x40 + i); }
    r.t.config = 0xABCD;
    for (int g = 0; g < 32; g++) for (int k = 0; k < 3; k++) r.t.dev[g][k] = Device{(uint8_t)(g * 3 + k), (uint8_t)(g ^ k), (uint8_t)(g + 7 * k), (uint8_t)(k + 1), (uint8_t)(g & 7), (bool)((g + k) & 1)};
    Rec rec;
    Bus bus{};
    bus.ctx = &rec;
    bus.ld = r_ld;
    write_tables(bus, r);
    bool once = true, inside = true;
    for (auto &kv : rec.count) { once = once && kv.second == 1; inside = inside && kv.first < LD_PAGE_BYTES; }
    CHECK(once && inside);
    CHECK(rec.count.size() == 64 * 3 + 16 * 6 + 8 + 4 * 6 + 8 * 5 + 4 * 2 + 2 + 96 * 4);
    uint32_t lay5 = rec.val[LD_LAY + 4 * 5] | rec.val[LD_LAY + 4 * 5 + 1] << 8 | rec.val[LD_LAY + 4 * 5 + 2] << 16;
    CHECK(lay5 == r.t.lay[5]);
    uint64_t ram7 = 0;
    for (int b = 5; b >= 0; b--) ram7 = ram7 << 8 | rec.val[LD_RAM + 8 * 7 + b];
    CHECK(ram7 == r.t.ram[7]);
    CHECK(rec.val[LD_FWBLK] == 0x01 && rec.val[LD_FWBLK + 7] == 0x80 && rec.val[LD_FWBLK + 1] == 0x02);
    CHECK(rec.val[LD_CONFIG] == 0xCD && rec.val[LD_CONFIG + 1] == 0xAB);
    CHECK(rec.val[LD_DEV + 4 * (5 * 4 + 2) + 3] == (uint8_t)((((5 + 2) & 1) ? 0x40 : 0) | (5 & 7) << 3 | 3));

    // L3: a pack of one RAM block of four pages, the end record
    BP mp;
    mp.b = {'M', 'S', 'x', 0, 0, 0, 0, 0,
            0x00, 0x03, 0x00, 4, 0, 0, 0, 0,          // CONF_BLOCK slot 0, pages 0-3, BLOCK_RAM, 4 x 16 KiB, pattern 0 (FFh)
            0x07, 0, 0, 0, 0, 0, 0, 0};               // CONF_END
    Loader l;
    init(&l);
    MemT mem;
    Request rq{};
    rq.bitstream = BS_MSX1;
    rq.cart_typ[0] = rq.cart_typ[1] = CART_TYP_EMPTY;
    Sources src{};
    src.machine = {&mp, (uint32_t)mp.b.size(), bp_rewind, bp_read};
    src.mem = {&mem, m_write};
    Result out;
    build(&l, rq, src, &out);
    CHECK(out.error == ERR_NONE);
    CHECK(out.ram_end == 65536 && mem.m.size() == 65536 && mem.m[0] == 0xFF && mem.m[65535] == 0xFF);
    CHECK(((out.t.lay[0] >> 3) & 63) == (uint32_t)id::MAPPER_OFFSET && ((out.t.lay[2] >> 12) & 3) == 2 && ((out.t.lay[3] >> 16) & 15) == 0);
    CHECK((out.t.ram[0] >> 18) == 0 && ((out.t.ram[0] >> 1) & 0x1FFFF) == 8 && !(out.t.ram[0] & 1));

    // L4
    Rec seq;
    Bus b2{};
    b2.ctx = &seq; b2.ld = r_ld; b2.ctrl_get = r_get; b2.ctrl_set = r_set; b2.status = r_status; b2.inval = r_inval; b2.now_ms = r_now; b2.delay_ms = r_delay;
    mp.pos = 0;
    Loader l2;
    init(&l2);
    Result o2;
    CHECK(load(&l2, b2, rq, src, &o2) == ERR_NONE);
    CHECK(seq.log.size() > 10 && seq.log[0] == "ctrl 5");                       // b0 and b2 first
    size_t last_ld = 0;
    for (size_t i = 0; i < seq.log.size(); i++) if (seq.log[i] == "ld") last_ld = i;
    CHECK(seq.log[last_ld + 1] == "ctrl 1");                                    // b2 released after the tables and the wait
    CHECK(seq.log.back() == "inval" && seq.ctrl == 1);
    Rec never;
    never.never = true;
    Bus b3 = b2;
    b3.ctx = &never;
    mp.pos = 0;
    init(&l2);
    CHECK(load(&l2, b3, rq, src, &o2) == ERR_IO);

    // L5
    rq.mem_limit = 40000;
    mp.pos = 0;
    mem.m.clear();
    init(&l);
    build(&l, rq, src, &out);
    CHECK(out.error == ERR_NO_MEMORY && mem.m.size() == 40000);
    for (int e = 0; e <= ERR_BUFFER; e++) CHECK(error_text(e) && error_text(e)[0]);
    printf(fails ? "FAILED\n" : "PASS\n");
    return fails != 0;
}
