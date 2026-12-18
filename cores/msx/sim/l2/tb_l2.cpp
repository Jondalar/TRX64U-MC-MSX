// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/sim/l2/tb_l2.cpp). Owned by this core, yours to change; it is not part of the host contract.
//
// The picture checks below (colour bars, frame counter standing still while frozen) are the example's. A new core rewrites them for its own picture
// and its own registers; the host's side (clocks, halt line, register window, DDR2, the frame-buffer rules) is the part that stays.
//
// The layer2 bench of the MSX core (l2.sh): the core's board top, layer2_msx.v, as it is, with the host's side as blocks/host/top.v
// gives it on the board. A bench of the machine under a top of its own never saw layer2: a halt line that holds the machine from power-on, a frame
// writer whose rows are not the host's rows, both pass such a bench and show black or noise on the board. This one sees them.
//
// What stands in for the host:
//   - the clocks cpu_clk 100 MHz, ui_clk 75 MHz, sys_clk 31.5 MHz, mclk 12.288 MHz; the core's own clock, if it makes one, from unisim.v;
//   - the lines top.v computes from the core's own outputs, again before every evaluation: app_pause = gate_frz & !machine_ctl[4]
//     (blocks/host/top.v:1289), c64_halt_req = machine_ctl[3] | (app_stop & app_pause) (top.v:1293); app_stop = app_s2[1] & !dbg_own
//     (top.v:1292) is the app's C64_STOP (Freeze), driven by this bench; machine_ctl = 0 as after power-on (top.v:412, only JTAG writes it);
//   - the register window cw_*: one access at a time, request for one cpu_clk, data with cw_ack, through the host's two register stages: one on
//     the request (top.v:533-549, cw_*_r) and one on the ack and the data (top.v:1609-1619, cw_ack_q, cw_rdata_q);
//   - the debug master (jtag_dbg.v) and the host's selection of the core's debug window (top.v dbg_trx_sel, dbg_is_trx): trxdbg's `trx <off>`;
//   - the DDR2 behind mig_arb: c_* reads come back 22..52 ui_clk later in order, writes take their byte mask; e_* is busy one clock in eight;
//   - the app: it writes the descriptor's fb_base and fb_stride to the registers as the app's video init does (MultiCore coreapp/src/video.cc), after
//     checking that the registers' reset values are the same, then polls FRAME_SEQ and FB_LATEST as its flip does.
//
//   tb_l2 [--frames N]
//
// Checks: the machine runs (STATUS b1 "held" 0), N frames counted (machine.frames), a frame published (video.fb_latest b7, video.frame_seq moves,
// e_* writes); the frames lie where the host's layer reads them: buffer b at FB_BASE + b * FB_STRIDE, rows of w * 2 bytes back to back (the
// host's PX_STRIDE = [video] w x bytes per pixel, rows 16-byte aligned), so no e_* write lands outside w * h * 2 bytes of a buffer and the
// newest buffer is written whole, and the example's picture (colour bars) is where the host's rows put it; the test picture follows PICTURE (the
// menu's reg_bind register); the raster on pix_x / pix_y is 504 x 312 and 501 x 263 with VMODE b0 (the 60 Hz the A/V port counts); the init hook's
// hold (CTRL b0) holds the machine (STATUS b0 1, frames stand) and the release hook's clear lets it run; JTAG reads the window as the app does, alone
// and while the app reads it; then Freeze: the app's stop (app_stop) holds the machine (STATUS b1 1, frames stand still) and its release lets it run on.
// Exit: 0 pass, 1 fail, 2 error.
#include "l2top.h"        // l2.sh: the Verilated top (VTOP), FB_W and FB_H of app/desc.toml [video]
#include "verilated.h"
#include "regs.h"          // l2.sh: R_<BLOCK>_<PROPERTY>, the register offsets of the core's app/gateware.toml
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <unordered_map>
#include <vector>

static VTOP *t;

// ---------------------------------------------------------------- the DDR2: 64 KiB pages on demand, byte addresses
struct Ddr {
    std::unordered_map<uint32_t, std::vector<uint8_t>> pages;
    uint8_t &at(uint32_t a)
    {
        auto &p = pages[a >> 16];
        if (p.empty()) p.assign(65536, 0);
        return p[a & 0xFFFF];
    }
} ddr;

// ---------------------------------------------------------------- the host's side
static uint8_t machine_ctl = 0;     // top.v:412, power-on value
static bool app_stop = false;       // top.v:1292: app_s2[1] & !dbg_own, the app's C64_STOP (Freeze)

static void host_lines()
{
    const bool app_pause = t->gate_frz && !(machine_ctl >> 4 & 1);                     // top.v:1289
    t->app_pause = app_pause;
    t->app_stop = app_stop;
    t->machine_ctl = machine_ctl;
    t->c64_halt_req = (machine_ctl >> 3 & 1) | (app_stop && app_pause);                // top.v:1293
}
static void eval()
{
    host_lines();
    t->eval();
    host_lines();       // gate_frz is the core's output: once more with its new value
    t->eval();
}

// the DDR2 model, run before every rising edge of ui_clk
struct Rd { uint32_t byte; uint64_t due; };
static std::deque<Rd> rq;
static uint64_t ui_cycle = 0, e_writes = 0, c_reads = 0, c_writes = 0;
// the frame buffers as the host's layer reads them; fb_stride 0 until the bench has read the registers
static uint32_t fb_base = 0, fb_stride = 0;
static uint64_t e_outside = 0;                       // e_* writes outside the w * h * 2 bytes of every buffer
static std::vector<uint8_t> fb_seen[4];              // per buffer: the 16-byte words of its w * h * 2 bytes written
static uint32_t lcg = 1;
static void ddr_pre_edge()
{
    t->c_rd_valid = 0;
    if (!rq.empty() && rq.front().due <= ui_cycle) {
        for (int i = 0; i < 4; i++) {
            uint32_t w = 0;
            for (int j = 0; j < 4; j++) w |= (uint32_t)ddr.at(rq.front().byte + i * 4 + j) << (8 * j);
            t->c_rd_data[i] = w;
        }
        t->c_rd_valid = 1;
        rq.pop_front();
    }
    t->c_rdy = 1;                   // mig_arb: c_rdy = ok && c_en, the cartridge port first (blocks/host/ddr2_port.v)
    t->c_wdf_rdy = 1;
    lcg = lcg * 1103515245u + 12345u;
    t->e_rdy = ((lcg >> 16) % 8) != 0;
    if (t->e_en && t->e_rdy && t->e_cmd == 0) {
        const uint32_t a = t->e_addr * 2u;           // e_addr counts 16-bit units
        for (int j = 0; j < 16; j++)
            if (!(t->e_wdf_mask >> j & 1)) ddr.at(a + j) = (t->e_wdf_data[j / 4] >> (8 * (j % 4))) & 0xFF;
        e_writes++;
        if (fb_stride) {
            const uint32_t off = a - fb_base, b = off / fb_stride, in = off % fb_stride;
            if (a >= fb_base && b < 4 && in < FB_W * FB_H * 2u) fb_seen[b][in / 16] = 1; else e_outside++;
        }
    }
    if (t->c_en && t->c_rdy) {
        const uint32_t a = t->c_addr * 2u;
        if (t->c_cmd == 1) {
            rq.push_back({ a, ui_cycle + 22 + (lcg >> 8) % 31 });
            c_reads++;
        } else {
            for (int j = 0; j < 16; j++)
                if (!(t->c_wdf_mask >> j & 1)) ddr.at(a + j) = (t->c_wdf_data[j / 4] >> (8 * (j % 4))) & 0xFF;
            c_writes++;
        }
    }
}

// the register window, run before every rising edge of cpu_clk: the app's master asks for one clock and waits from the next clock for the ack,
// which brings the data; top.v puts one register stage on the request (top.v:533-549, cw_*_r) and one on the ack and the data (top.v:1609-1619,
// cw_ack_q, cw_rdata_q), so the core sees the request a clock late and the master its ack a clock late. A core whose ack or data hold for one
// clock only where the master looks passes a bench without the stages and fails on the board; this one sees it.
enum { B_IDLE, B_ISSUE, B_WAIT, B_DONE };
static int bus = B_IDLE, bus_we = 0, bus_wait = 0;
static uint32_t bus_addr = 0;
static uint8_t bus_wdata = 0, bus_rdata = 0;
static bool rq_re = false, rq_we = false;           // the request register's input: the master's request this clock
static uint32_t rq_addr = 0;
static uint8_t rq_wdata = 0;
static bool ack_q = false;                          // cw_ack_q, cw_rdata_q
static uint8_t rdata_q = 0;
static void cpu_pre_edge()
{
    if (bus == B_WAIT) {
        if (ack_q) { bus_rdata = rdata_q; bus = B_DONE; }
        else if (++bus_wait > 64) { fprintf(stderr, "tb_l2: no cw_ack for 0x%03X\n", bus_addr); exit(2); }
    }
    ack_q = t->cw_ack; rdata_q = t->cw_rdata;
    t->cw_we = rq_we; t->cw_re = rq_re; t->cw_addr = rq_addr; t->cw_wdata = rq_wdata;
    rq_we = rq_re = false;
    if (bus == B_ISSUE) {
        rq_we = bus_we; rq_re = !bus_we; rq_addr = bus_addr; rq_wdata = bus_wdata;
        bus = B_WAIT; bus_wait = 0;
    }
}

// the debug master (blocks/host/jtag_dbg.v and the selection in top.v: dbg_trx_sel = the addresses 0x101000-0x101FFF, dbg_is_trx registered at
// the edge of re or we), run before every rising edge of sys_clk: re or we for one clock; the master takes the read data at the first edge, from
// the edge of `re` on, at which the host's registered selection and the core's trx_j_rvalid are both high
enum { J_IDLE, J_ISSUE, J_WAIT, J_DONE };
static int jt = J_IDLE;
static bool jt_we = false, jt_pending = false, jt_is_trx = false;
static uint32_t jt_addr = 0, jt_wdata = 0, jt_rdata = 0;
static void sys_pre_edge()
{
    t->dbg_re = 0; t->dbg_we = 0;
    if (jt == J_ISSUE) {
        t->dbg_addr = jt_addr; t->dbg_wdata = jt_wdata; t->dbg_re = !jt_we; t->dbg_we = jt_we;
        jt_pending = !jt_we;
        jt = jt_we ? J_DONE : J_WAIT;
    }
    t->dbg_trx_sel = (t->dbg_addr >> 12) == 0x101;
    eval();
    if (jt_pending && jt_is_trx && t->trx_j_rvalid) { jt_rdata = t->trx_j_rdata; jt_pending = false; jt = J_DONE; }
    if (t->dbg_re || t->dbg_we) jt_is_trx = t->dbg_trx_sel;
}

// the raster on pix_x / pix_y (layer2's host wiring), sampled at every rising edge of sys_clk while `ras_on`: the largest values seen
static bool ras_on = false;
static uint32_t ras_x = 0, ras_y = 0;

// ---------------------------------------------------------------- time: picoseconds, the next edge of each clock
static uint64_t now = 0;
static const uint64_t H_CPU = 5000, H_UI = 6667, H_SYS = 15859, H_MCLK = 40687;
static uint64_t n_cpu = H_CPU, n_ui = H_UI, n_sys = H_SYS, n_mclk = H_MCLK;
// ---------------------------------------------------------------- what the bench watches of the machine's clock and its crossings (public signals)
// The machine side of layer2 is out of the flat build (core.toml defs MSX_V_MEASURE), so what msx_clk.v hands it is watched here, per step: the edges of
// msx_free and of msx_clk (the gate's output), the edges of msx_free the gate did not pass, the advanced msx_clk edges with the load hold high, the key
// events the machine takes (ps2_key[10] flips), the pulses of the loader bus and of INVAL, the commits of the status word.
static uint64_t n_free = 0, n_mc = 0, n_shut = 0, n_lh = 0;
static bool p_free = false, p_mc = false, p_lh = false, p_done = false, p_ldwe = false, p_inval = false, p_k10 = false, p_swc = false, p_tgl = false;
static uint64_t lh_at_done_rise = 0, mc_at_lh_fall = 0, mc_at_done_fall = 0;
static bool done_rose = false, done_fell = false;
struct LdEv { uint32_t addr, data; };
static std::vector<LdEv> ld_events;
static std::vector<uint16_t> key_events;            // ps2_key[9:0], one per event the machine took
static std::vector<int> sw_busy_at_commit;          // sw_busy when a commit arrived
static int inval_pulses = 0;
struct Win { uint64_t free, shut; };
static std::vector<Win> windows;                    // msx_free edges and those the gate shut, at each toggle of the statistics' window
static void monitor()
{
    const bool mf = ROOT(clk_i__DOT__msx_free), mc = ROOT(clk_i__DOT__msx_clk);
    const bool lh = ROOT(clk_i__DOT__m_load_hold), done = ROOT(clk_i__DOT__ld_done);
    const bool mc_rise = mc && !p_mc;
    if (mf && !p_free) { n_free++; if (!mc_rise) n_shut++; }
    if (mc_rise) {
        n_mc++;
        if (p_lh) n_lh++;
        const bool k10 = (ROOT(ps2_key) >> 10) & 1;
        if (k10 != p_k10) key_events.push_back(ROOT(ps2_key) & 0x3FF);
        p_k10 = k10;
    }
    if (done && !p_done) { lh_at_done_rise = n_lh; done_rose = true; }
    if (!done && p_done) { mc_at_done_fall = n_mc; done_fell = true; }
    if (!lh && p_lh) mc_at_lh_fall = n_mc;
    const bool ldwe = ROOT(ld_we);
    if (ldwe && !p_ldwe) ld_events.push_back({ (uint32_t)ROOT(ld_addr), (uint32_t)ROOT(ld_wdata) });
    const bool inv = ROOT(inval);
    if (inv && !p_inval) inval_pulses++;
    const bool swc = ROOT(regs__DOT__sw_commit);
    if (swc && !p_swc) sw_busy_at_commit.push_back(ROOT(regs__DOT__sw_busy));
    const bool tg = ROOT(clk_i__DOT__m_tgl);
    if (tg != p_tgl) windows.push_back({ n_free, n_shut });
    p_free = mf; p_mc = mc; p_lh = lh; p_done = done; p_ldwe = ldwe; p_inval = inv; p_swc = swc; p_tgl = tg;
}
static void step()
{
    uint64_t tn = n_cpu;
    if (n_ui < tn) tn = n_ui;
    if (n_sys < tn) tn = n_sys;
    if (n_mclk < tn) tn = n_mclk;
    if (n_ui == tn && !t->ui_clk) ddr_pre_edge();
    if (n_cpu == tn && !t->cpu_clk) cpu_pre_edge();
    if (n_sys == tn && !t->sys_clk) sys_pre_edge();
    if (n_cpu == tn) { t->cpu_clk = !t->cpu_clk; n_cpu += H_CPU; }
    if (n_ui == tn) { t->ui_clk = !t->ui_clk; n_ui += H_UI; if (t->ui_clk) ui_cycle++; }
    const bool sys_rise = n_sys == tn && !t->sys_clk;
    if (n_sys == tn) { t->sys_clk = !t->sys_clk; n_sys += H_SYS; }
    if (n_mclk == tn) { t->mclk = !t->mclk; n_mclk += H_MCLK; }
    now = tn;
    eval();
    monitor();
    if (sys_rise && ras_on) {
        if (t->pix_x > ras_x) ras_x = t->pix_x;
        if (t->pix_y > ras_y) ras_y = t->pix_y;
    }
}
static void run_us(uint64_t us) { const uint64_t end = now + us * 1000000ull; while (now < end) step(); }

static uint8_t access(uint32_t addr, bool we, uint8_t v)
{
    bus = B_ISSUE; bus_we = we; bus_addr = addr; bus_wdata = v;
    while (bus != B_DONE) step();
    bus = B_IDLE;
    return bus_rdata;
}
static uint8_t rd8(uint32_t a) { return access(a, false, 0); }
static void wr8(uint32_t a, uint8_t v) { access(a, true, v); }
static uint32_t rd32(uint32_t a) { uint32_t v = 0; for (int i = 3; i >= 0; i--) v = v << 8 | rd8(a + i); return v; }
static void wr32(uint32_t a, uint32_t v) { for (int i = 0; i < 4; i++) wr8(a + i, (uint8_t)(v >> (8 * i))); }
// trxdbg's `trx <off>` (MultiCore tools/trxdbg.py _trx_page): the page to 0x101400, then the word at 0x101000 + (off & 0xFFF) / 4
static void jt_start(uint32_t addr, bool we, uint32_t v) { jt = J_ISSUE; jt_addr = addr; jt_we = we; jt_wdata = v; }
static uint32_t jt_wait()
{
    for (uint64_t end = now + 100000000ull; jt != J_DONE; step())
        if (now > end) { fprintf(stderr, "tb_l2: the JTAG read of 0x%06X got no trx_j_rvalid\n", jt_addr); exit(2); }
    jt = J_IDLE;
    return jt_rdata;
}
static uint32_t jt_read(uint32_t off)
{
    jt_start(0x101400, true, off >> 12 & 0xF); jt_wait();
    jt_start(0x101000 + ((off & 0xFFF) >> 2), false, 0);
    return jt_wait();
}
// the largest pix_x and pix_y over `ms` milliseconds, after one frame to settle
static void raster(uint32_t &x, uint32_t &y, uint64_t ms)
{
    run_us(21000);
    ras_x = ras_y = 0; ras_on = true;
    run_us(ms * 1000);
    ras_on = false;
    x = ras_x; y = ras_y;
}

static int fails = 0;
static void check(bool ok, const char *what)
{
    printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) fails++;
}

// a pixel of buffer b, row y, column x, as the host's layer reads it: PX_STRIDE = w x 2 bytes from row to row
static uint16_t host_pixel(uint32_t b, uint32_t y, uint32_t x)
{
    const uint32_t a = fb_base + b * fb_stride + y * (FB_W * 2u) + x * 2u;
    return (uint16_t)(ddr.at(a) | ddr.at(a + 1) << 8);
}

// ---------------------------------------------------------------- the sections of docs/specs/msx-architecture.md 9.5 (WP3a), each by the app's own accesses
static std::vector<std::string> only;               // --only a,b: the sections to run (none given: all)
static bool sec(const char *name)
{
    if (only.empty()) return true;
    for (auto &o : only) if (o == name) return true;
    return false;
}
static uint8_t status() { return rd8(R_MACHINE_STATUS); }
static void ctrl_set(uint8_t bits) { wr8(R_MACHINE_CTRL, rd8(R_MACHINE_CTRL) | bits); }     // read-modify-write, as the app's hooks do
static void ctrl_clr(uint8_t bits) { wr8(R_MACHINE_CTRL, rd8(R_MACHINE_CTRL) & ~bits); }
// the app's Freeze: the stop, then STATUS b1 as the base waits for it (freeze.cc); false when b1 does not come in 400 reads (about 40 us; the base waits 200 ms)
static bool freeze()
{
    app_stop = true;
    for (int i = 0; i < 400; i++) if (status() & 2) return true;
    return false;
}
static void unfreeze() { app_stop = false; run_us(2); }
static uint64_t edges_in(uint64_t us) { const uint64_t a = n_mc; run_us(us); return n_mc - a; }
static bool wait_status(uint8_t mask, uint8_t val, uint64_t max_us)
{
    for (uint64_t t0 = now; now - t0 < max_us * 1000000ull;) { if ((status() & mask) == val) return true; }
    return false;
}

// the clock, the halt, STATUS b1: the gate under the freeze
static void sec_gate()
{
    check(n_free > 100, "msx_free runs (the MMCM has locked)");
    run_us(2);
    const uint64_t f0 = n_free, m0 = n_mc;
    run_us(5);
    check(n_free - f0 > 100 && n_free - f0 < 120 && n_mc - m0 == n_free - f0, "no halt: msx_clk passes every msx_free edge (21.48 MHz)");
    // halt alone: STATUS b1 only after the gate has shut, from 24 phases of the halt against msx_free (the clocks are not commensurate)
    int seen = 0, bad = 0, ran = 0;
    for (int i = 0; i < 24; i++) {
        unfreeze();
        run_us(3);
        for (int j = 0; j < i * 7; j++) step();
        ran += edges_in(1) > 15;
        app_stop = true;
        int g = 0;
        while (!(status() & 2) && g < 200) g++;
        if (g < 200) {
            seen++;
            const uint64_t e = n_mc;
            run_us(2);
            if (n_mc != e) bad++;
        }
    }
    printf("halt: b1 seen in %d of 24 tries, %d with an msx_clk edge after it\n", seen, bad);
    check(ran == 24 && seen == 24, "halt: the clock runs before it and STATUS b1 comes (24 phases)");
    check(bad == 0, "halt without a hold: no msx_clk edge after STATUS b1 is seen (b1 is the gate's acknowledge)");
    // under the reset hold or the load hold the gate stays open under the freeze, and b1 still reads 1
    ctrl_set(1);
    run_us(1);
    uint64_t e = edges_in(3);
    check((status() & 2) && e > 50, "halt under CTRL b0: STATUS b1 = 1 and msx_clk runs");
    check(status() & 1, "CTRL b0: STATUS b0 (in reset) = 1");
    ctrl_clr(1);
    run_us(1);
    check(edges_in(3) == 0 && (status() & 2), "halt, CTRL b0 cleared: the gate shuts again");
    ctrl_set(4);
    run_us(1);
    e = edges_in(3);
    check((status() & 2) && e > 50, "halt under CTRL b2 (load hold): STATUS b1 = 1 and msx_clk runs");
    check(status() & 1, "CTRL b2: STATUS b0 (in reset) = 1");
    ctrl_clr(4);
    run_us(1);
    check(edges_in(3) == 0, "halt, CTRL b2 cleared: the gate shuts again");
    unfreeze();
    run_us(3);
    check(!(status() & 2) && edges_in(1) > 15, "the halt released: STATUS b1 = 0 and the machine runs");
}

// STATUS, VARIANT, INVAL, the LEDs, the reserved offsets
static void sec_regs()
{
    const uint8_t st = status();
    check((st & 0x04) && (st & 0x80) && !(st & 0x01) && !(st & 0x02) && !(st & 0x08) && !(st & 0x10), "STATUS: locked (b2), no machine write in flight (b7), not in reset, not held, no load done, no key busy");
    check(rd8(R_MACHINE_VARIANT) == 1, "VARIANT = 1 (MSX1)");
    ROOT(led_kana) = 1; run_us(1);
    check((status() & 0x20) && !(status() & 0x40), "STATUS b5 follows the KANA LED");
    ROOT(led_kana) = 0; ROOT(led_caps) = 1; run_us(1);
    check((status() & 0x40) && !(status() & 0x20), "STATUS b6 follows the CAPS LED");
    ROOT(led_caps) = 0; run_us(1);
    check(!(status() & 0x60), "both LEDs off: b5 and b6 read 0");
    const int ip = inval_pulses;
    wr8(R_MACHINE_INVAL, 0x5A);
    run_us(1);
    check(inval_pulses == ip + 1 && rd8(R_MACHINE_INVAL) == 0, "INVAL: a write pulses inval once, reads 0");
    // CTRL keeps its three bits as written, and the bits of one owner do not move the other's
    wr8(R_MACHINE_CTRL, 0x07);
    check(rd8(R_MACHINE_CTRL) == 0x07, "CTRL b2:0 read back");
    wr8(R_MACHINE_CTRL, 0x00);
    run_us(2);
    // the reserved offsets read 0 and take no write: MOUSE 0B4, RTC 0E4, TAPE 0F0, DISK 100, NV 140, STATS 188, page 2, a stray offset
    const uint32_t resv[] = { 0x0B4, 0x0B6, 0x0E4, 0x0EC, 0x0F0, 0x0F7, 0x100, 0x13F, 0x140, 0x17F, 0x188, 0x1BF, 0x1C0, 0x0E1, 0x0A3, 0x0A7, 0x0AC, 0x2123, 0x3000 };
    bool zero = true;
    for (uint32_t r : resv) { wr8(r, 0xFF); zero &= rd8(r) == 0; }
    check((jt_read(R_MACHINE_STATUS) >> 8 & 0xFF) == 1, "JTAG reads the new registers as the app does (VARIANT)");
    check(zero && rd8(R_MACHINE_CTRL) == 0 && rd8(R_MACHINE_VMODE) == 0 && rd8(R_MACHINE_PICTURE) == 0, "the reserved offsets read 0 after a write of FFh and move no register");
    // the loader page is write only
    bool lz = true;
    for (uint32_t o : { 0u, 1u, 0x123u, 0xFFFu }) lz &= rd8(R_LOADER_DATA + o) == 0;
    check(lz, "the loader page reads 0");
}

// the loader bus (page 1): forwarded under CTRL b2 only
static void sec_loader()
{
    const size_t n0 = ld_events.size();
    wr8(R_LOADER_DATA + 0x123, 0x5A);
    wr8(R_LOADER_DATA + 0x000, 0x01);
    run_us(1);
    check(ld_events.size() == n0, "a loader-bus write outside the load hold (CTRL b2 = 0) is not forwarded");
    ctrl_set(4);
    run_us(1);
    wr8(R_LOADER_DATA + 0x123, 0x5A);
    wr8(R_LOADER_DATA + 0xFFF, 0xA5);
    wr8(R_LOADER_DATA + 0x000, 0x01);
    wr8(R_MACHINE_VMODE, 0);                 // a write of page 0 is no loader write
    wr8(0x2000 + 0x10, 0x77);                // nor is page 2
    run_us(1);
    const size_t n = ld_events.size() - n0;
    check(n == 3 && ld_events[n0].addr == 0x123 && ld_events[n0].data == 0x5A && ld_events[n0 + 1].addr == 0xFFF && ld_events[n0 + 1].data == 0xA5 &&
          ld_events[n0 + 2].addr == 0x000 && ld_events[n0 + 2].data == 0x01,
          "CTRL b2 = 1: the writes of page 1 are forwarded (ld_we, ld_addr[11:0], ld_wdata), those of other pages are not");
    ctrl_clr(4);
    run_us(1);
    wr8(R_LOADER_DATA + 0x10, 0x33);
    run_us(1);
    check(ld_events.size() - n0 == 3, "CTRL b2 cleared: the loader page is shut again");
}

// STATUS b3: the machine side's load counter, in advanced machine clocks
static void sec_load()
{
    check(freeze(), "load: the menu's freeze (STATUS b1)");
    // a hold of about 3,000 advanced clocks: b3 stays 0 (twice 2,048 is the rule: not at 2,048)
    ctrl_set(5);
    const uint64_t lh0 = n_lh;
    while (n_lh - lh0 < 3000) step();
    ctrl_clr(4);
    run_us(5);
    const uint64_t held = n_lh - lh0;
    printf("load: a hold of %llu advanced clocks\n", (unsigned long long)held);
    check(held >= 3000 && held < 3100 && !(status() & 8) && !done_rose, "STATUS b3 stays 0 after a hold of about 3,000 advanced clocks (< 4,096)");
    ctrl_clr(1);
    run_us(2);
    // the whole hold: b3 after 4,096 advanced clocks, exactly
    done_rose = done_fell = false;
    const uint64_t lh_base = n_lh;
    ctrl_set(5);
    check(wait_status(8, 8, 400), "STATUS b3 rises under the load hold");
    printf("load: b3 rose after %llu advanced clocks with the load hold\n", (unsigned long long)(lh_at_done_rise - lh_base));
    check(done_rose && lh_at_done_rise - lh_base == 4096, "STATUS b3 rises on the 4,096th advanced clock with the load hold");
    ctrl_clr(4);                                         // b0 stays: the machine stays in reset, the clock runs under the freeze
    check(wait_status(8, 0, 50), "STATUS b3 falls after the load hold falls (b0 still set)");
    printf("load: b3 fell %llu advanced clocks after the machine saw the hold fall\n", (unsigned long long)(mc_at_done_fall - mc_at_lh_fall));
    check(done_fell && mc_at_done_fall - mc_at_lh_fall == 2, "STATUS b3 falls two advanced clocks after the machine saw the load hold low");
    ctrl_clr(1);
    unfreeze();
}

// the status word and its commit
static void sw_pattern(uint8_t b[16], uint8_t seed) { for (int i = 0; i < 16; i++) b[i] = (uint8_t)(seed + 37 * i + 0x11); }
static void sw_expect(uint8_t b[16], uint32_t w[4], bool hold)
{
    for (int i = 0; i < 4; i++) w[i] = (uint32_t)b[4 * i] | (uint32_t)b[4 * i + 1] << 8 | (uint32_t)b[4 * i + 2] << 16 | (uint32_t)b[4 * i + 3] << 24;
    w[0] &= ~(1u | 1u << 10 | 1u << 21 | 1u << 27);          // 0 is CTRL b0, 10, 21 and 27 are held 0
    w[1] &= ~(1u << 6);                                      // 38
    if (hold) w[0] |= 1;
}
static bool sw_is(const uint32_t w[4])
{
    return ROOT(ms_status)[0] == w[0] && ROOT(ms_status)[1] == w[1] && ROOT(ms_status)[2] == w[2] && ROOT(ms_status)[3] == w[3];
}
static bool sw_wait()
{
    for (uint64_t t0 = now; now - t0 < 50000000ull;) { if (!(rd8(R_STATUS_WORD_COMMIT) & 1)) return true; }
    return false;
}
static void sw_put(const uint8_t b[16]) { for (int i = 0; i < 16; i++) wr8(R_STATUS_WORD_W0 + i, b[i]); }
static void sec_sw()
{
    uint8_t a[16], b[16], w2[16];
    uint32_t e[4];
    check(ROOT(ms_status)[0] == 0 && ROOT(ms_status)[1] == 0 && ROOT(ms_status)[2] == 0 && ROOT(ms_status)[3] == 0, "the machine's status word starts at 0 (MiSTer's start values)");
    sw_pattern(a, 1);
    sw_put(a);
    bool rb = true;
    for (int i = 0; i < 16; i++) rb &= rd8(R_STATUS_WORD_W0 + i) == a[i];
    run_us(2);
    check(rb && ROOT(ms_status)[1] == 0, "the 16 bytes read back from the shadow, and the machine's word has not moved before the commit");
    wr8(R_STATUS_WORD_COMMIT, 1);
    check(sw_wait(), "SW_COMMIT b0 (in flight) falls: the acknowledge came back");
    sw_expect(a, e, false);
    check(sw_is(e), "the committed word is the machine's status, bits 10, 21, 27 and 38 held 0 and bit 0 from CTRL b0");
    ctrl_set(1);
    run_us(5);
    sw_expect(a, e, true);
    check(sw_is(e), "CTRL b0 = 1: status[0] = 1 in the machine's word");
    ctrl_clr(1);
    run_us(5);
    // the gate shut: two commits in a row, the second while the first is in flight: the newest word arrives
    check(freeze(), "sw: the menu's freeze");
    sw_pattern(b, 77);
    sw_put(b);
    const size_t c0 = sw_busy_at_commit.size();
    wr8(R_STATUS_WORD_COMMIT, 1);
    for (int i = 0; i < 16; i++) w2[i] = b[i];
    w2[5] = 0xA5;
    wr8(R_STATUS_WORD_W0 + 5, 0xA5);
    wr8(R_STATUS_WORD_COMMIT, 1);
    const bool merged = sw_busy_at_commit.size() == c0 + 2 && sw_busy_at_commit[c0 + 1] == 1;
    check(merged, "the second commit met the first in flight (the case under test)");
    check(sw_wait(), "SW_COMMIT b0 falls with the gate shut (the handshake runs on msx_free)");
    run_us(2);
    sw_expect(w2, e, false);
    check(sw_is(e), "two commits while the gate is shut: the second word arrives");
    unfreeze();
}

// the key events: KEY, RAWKEY's queue
static void key_put(uint16_t v) { wr8(R_KEY_LO, v & 0xFF); wr8(R_KEY_HI, v >> 8 & 3); }
static void sec_key()
{
    check(freeze(), "key: the menu's freeze");
    key_events.clear();
    const int k0 = (ROOT(ps2_key) >> 10) & 1;
    key_put(0x2A5);
    check(status() & 0x10, "KEY: a written event is pending (STATUS b4)");
    run_us(3);
    check(key_events.empty() && (status() & 0x10), "KEY with the gate shut: the machine has not taken it, b4 stays 1");
    unfreeze();
    run_us(3);
    check(key_events.size() == 1 && key_events[0] == 0x2A5 && ((ROOT(ps2_key) >> 10) & 1) == !k0 && !(status() & 0x10),
          "the gate opens: ps2_key[9:0] = the KEY event, ps2_key[10] flipped, b4 falls");
    key_put(0x155);
    run_us(3);
    check(key_events.size() == 2 && key_events[1] == 0x155 && ((ROOT(ps2_key) >> 10) & 1) == k0, "a second event flips ps2_key[10] back");
    // RAWKEY: room 8 more, up to 16 on cpu_clk, with the gate shut; the order of arrival
    check(rd8(R_KEY_RAWKEY) & 1, "RAWKEY: room for 8 more when empty (b0 = 1)");
    check(freeze(), "rawkey: the menu's freeze");
    key_events.clear();
    bool room_ok = true;
    int first_no_room = 0;
    for (int i = 1; i <= 9; i++) {
        wr8(R_KEY_RAWKEY, (uint8_t)(0x10 + i + (i % 2 ? 0x80 : 0)));
        const bool room = rd8(R_KEY_RAWKEY) & 1;
        if (i <= 8) room_ok &= room;
        if (!room && !first_no_room) first_no_room = i;
    }
    printf("rawkey: room fell at write %d\n", first_no_room);
    check(room_ok && first_no_room == 9, "9 RAWKEY writes with the gate shut: b0 (room for 8 more) falls at the 9th");
    check((status() & 0x10) && key_events.empty(), "RAWKEY queued with the gate shut: b4 = 1, the machine has taken none");
    unfreeze();
    run_us(20);
    bool order = key_events.size() == 9;
    for (int i = 1; i <= 9 && order; i++) order &= key_events[i - 1] == (uint16_t)((i % 2 ? 0 : 0x200) | (0x10 + i));
    printf("rawkey: %zu events arrived\n", key_events.size());
    check(order, "the gate opens: all 9 arrive, in order, as ps2_key[9:0] = {pressed, 00, code}");
    check(!(status() & 0x10) && (rd8(R_KEY_RAWKEY) & 1), "the queue is empty again: b4 = 0, room = 1");
    // a KEY event written while RAWKEY events wait goes before the ones still queued (the one in flight goes first)
    check(freeze(), "key order: the menu's freeze");
    key_events.clear();
    wr8(R_KEY_RAWKEY, 0x41);
    wr8(R_KEY_RAWKEY, 0xC2);
    key_put(0x155);
    unfreeze();
    run_us(20);
    check(key_events.size() == 3 && key_events[0] == 0x241 && key_events[1] == 0x155 && key_events[2] == 0x042,
          "a KEY event goes before the queued RAWKEY events, after the one in flight");
}

// the statistics: the frequency of the machine's clock (the MMCM: 100 MHz x 47.25 / 5 / 44) and the held clocks, against the bench's own count
static void sec_freq()
{
    // the window of 1 s opens at the lock: wait for its first full result
    uint32_t hz = 0, held = 0;
    for (uint64_t t0 = now; now - t0 < 1300000000000ull && hz == 0;) { run_us(2000); hz = rd32(R_STATS_MSX_HZ); }
    held = rd32(R_STATS_HELD);
    printf("freq: MSX_HZ %u, HELD %u; the bench counted windows:", hz, held);
    for (auto &w : windows) printf(" (%llu, %llu)", (unsigned long long)w.free, (unsigned long long)w.shut);
    printf("\n");
    check(hz >= 21477272 && hz <= 21477274, "STATS: the machine clock reads 21,477,27x edges in a second of cpu_clk");
    bool win = windows.size() >= 2;
    if (win) {
        const uint64_t df = windows[1].free - windows[0].free, ds = windows[1].shut - windows[0].shut;
        check(df + 4 >= hz && hz + 4 >= df && ds + 4 >= held && held + 4 >= ds, "STATS: MSX_HZ and HELD are the bench's own counts of msx_free edges and of those the gate shut (the window's edges +-4)");
    } else check(false, "STATS: two window toggles seen");
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    int frames_wanted = 3;
    for (int i = 1; i < argc; i++)
        if (!strcmp(argv[i], "--frames") && i + 1 < argc) frames_wanted = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--only") && i + 1 < argc) {
            std::string a = argv[++i];
            for (size_t p = 0; p < a.size();) { size_t q = a.find(',', p); if (q == std::string::npos) q = a.size(); only.push_back(a.substr(p, q - p)); p = q + 1; }
        }

    t = new VTOP;
    // power-on: every reset of the host for 2 us, ddr_calib high (the DDR2 calibrated)
    t->cpu_rst = 1; t->ui_rst = 1; t->sys_rst = 1; t->mclk_rst = 1; t->ddr_calib = 1;
    eval();
    run_us(2);
    t->cpu_rst = 0; t->ui_rst = 0; t->sys_rst = 0; t->mclk_rst = 0;
    const uint8_t st0 = rd8(R_MACHINE_STATUS);          // the MMCM needs 200 cpu_clk after its reset to lock (the bench model, unisim.v)
    check(!(st0 & 4) && (st0 & 1), "before the lock: STATUS b2 (locked) = 0 and b0 (in reset) = 1");
    run_us(20);
    const uint32_t id = rd32(R_IDENT_ID);
    printf("ident 0x%08X\n", id);
    check((FB_W * 2u) % 16 == 0, "the host's row stride (w x 2 bytes of app/desc.toml [video]) is a multiple of 16 (pix_layer.v PX_STRIDE)");

    // the app's video init (MultiCore coreapp/src/video.cc:300-305): the descriptor's fb_base and fb_stride (DESC_FB_*, from app/desc.toml [video] and the
    // reset states of app/gateware.toml) are written to the registers; the registers' reset values in the RTL must be the same numbers
    const uint32_t reset_base = rd32(R_VIDEO_FB_BASE), reset_stride = rd32(R_VIDEO_FB_STRIDE);
    printf("reset FB_BASE 0x%08X FB_STRIDE 0x%08X; descriptor 0x%08X 0x%08X\n", reset_base, reset_stride, DESC_FB_BASE, DESC_FB_STRIDE);
    check(reset_base == DESC_FB_BASE && reset_stride == DESC_FB_STRIDE, "the registers' reset values are the descriptor's fb_base and fb_stride (RTL and TOML agree)");
    fb_base = DESC_FB_BASE;
    fb_stride = DESC_FB_STRIDE;
    wr32(R_VIDEO_FB_BASE, fb_base);
    wr32(R_VIDEO_FB_STRIDE, fb_stride);
    for (auto &s : fb_seen) s.assign(FB_W * FB_H * 2 / 16, 0);
    const uint8_t seq0 = rd8(R_VIDEO_FRAME_SEQ);

    if (sec("base")) {
    run_us(200);
    check(!(rd8(R_MACHINE_STATUS) & 2), "the machine runs (STATUS b1 held = 0)");

    // N frames, at most 25 ms each (the example's raster makes one in 20.3 ms)
    const uint32_t f0 = rd32(R_MACHINE_FRAMES);
    uint32_t f = f0;
    for (int ms = 0; ms < 25 * (frames_wanted + 1) && f - f0 < (uint32_t)frames_wanted; ms++) { run_us(1000); f = rd32(R_MACHINE_FRAMES); }
    printf("frames %u, e_ writes %llu, c_ reads %llu, c_ writes %llu\n", f - f0, (unsigned long long)e_writes,
           (unsigned long long)c_reads, (unsigned long long)c_writes);
    check(f - f0 >= (uint32_t)frames_wanted, "the machine counts frames (machine.frames)");
    run_us(25000);      // the last frame's lines are on their way to the DDR2 after the count
    const uint8_t latest = rd8(R_VIDEO_FB_LATEST);
    check((latest & 0x80) && e_writes > 0, "a frame is published to the frame buffers (video.fb_latest b7, e_ writes)");
    check(rd8(R_VIDEO_FRAME_SEQ) != seq0, "video.frame_seq moved (the app's flip sees a new frame)");
    size_t whole = 0;
    for (uint8_t s : fb_seen[latest & 3]) whole += s;
    printf("frame buffers at 0x%08X, 0x%X apart; buffer %u: %zu of %zu words of %u x %u written; %llu e_ writes outside\n", fb_base,
           fb_stride, latest & 3, whole, fb_seen[0].size(), FB_W, FB_H, (unsigned long long)e_outside);
    check(e_outside == 0 && whole == fb_seen[0].size(), "the frames lie where the host's layer reads them (rows of w * 2 bytes)");

    // the example's picture (pattern 0, colour bars of w / 8 pixels, white first, yellow second) read with the host's stride
    const uint32_t bar = FB_W / 8;
    bool bars = true;
    const uint32_t rows[] = { 0, 1, 2, FB_H / 2, FB_H - 41 };
    for (uint32_t y : rows)
        bars = bars && host_pixel(latest & 3, y, 0) == 0xFFFF && host_pixel(latest & 3, y, bar - 1) == 0xFFFF &&
               host_pixel(latest & 3, y, bar) == 0xFFE0 && host_pixel(latest & 3, y, 2 * bar) == 0x07FF;
    check(bars, "the colour bars stand in every row read with the host's stride (white, yellow, cyan)");

    // the test picture follows PICTURE b1:0 (the menu's "Test picture", a reg_bind register: app/desc.toml): the grid has no colour bars
    wr8(R_MACHINE_PICTURE, 1);
    run_us(65000);
    const uint8_t lg = rd8(R_VIDEO_FB_LATEST) & 3;
    check(host_pixel(lg, 1, bar) != 0xFFE0 && host_pixel(lg, 1, 2 * bar) != 0x07FF, "PICTURE = 1: the picture is the grid, the colour bars are gone");
    wr8(R_MACHINE_PICTURE, 0);

    // the raster the A/V port counts (av_rgb.v s60: fewer than 288 lines = 60 Hz): 504 x 312 dots of 4 sys_clk, and 501 x 263 with VMODE b0
    // (the app's "Video system" NTSC or PAL-60: app/lib/msx.cc); the System Mode itself is the base's (picture_set_system), no vmode_sys here
    uint32_t rx = 0, ry = 0;
    raster(rx, ry, 45);
    printf("raster: %u x %u dots of 4 sys_clk (%.2f Hz)\n", rx + 1, ry + 1, 1e12 / ((rx + 1) * (ry + 1) * 4.0 * 2 * H_SYS));
    check(rx == 503 && ry == 311, "VMODE 0: the raster is 504 x 312 (50 Hz)");
    wr8(R_MACHINE_VMODE, 1);
    raster(rx, ry, 40);
    printf("raster: %u x %u dots of 4 sys_clk (%.2f Hz)\n", rx + 1, ry + 1, 1e12 / ((rx + 1) * (ry + 1) * 4.0 * 2 * H_SYS));
    check(rx == 500 && ry == 262, "VMODE b0 = 1: the raster is 501 x 263 (60 Hz; the A/V port runs 60 Hz below 288 lines)");
    wr8(R_MACHINE_VMODE, 0);
    raster(rx, ry, 45);
    check(rx == 503 && ry == 311, "VMODE back to 0: the raster is 504 x 312 again");

    // the core hooks: init sets CTRL b0 (the hold), release clears it (app/lib/msx.cc; the base's Reset and Restart Core are these two calls)
    wr8(R_MACHINE_CTRL, rd8(R_MACHINE_CTRL) | 1);
    run_us(20);
    const uint32_t fh = rd32(R_MACHINE_FRAMES);
    run_us(50000);
    check((rd8(R_MACHINE_STATUS) & 1) && rd32(R_MACHINE_FRAMES) == fh, "init's hold (CTRL b0): the machine is in reset (STATUS b0 = 1), no frame");
    wr8(R_MACHINE_CTRL, rd8(R_MACHINE_CTRL) & ~1);
    run_us(50000);
    check(!(rd8(R_MACHINE_STATUS) & 1) && rd32(R_MACHINE_FRAMES) != fh, "release (CTRL b0 = 0): the machine runs again");

    // the window over JTAG (rtl/msx_jrd.v): the words the app reads, one after the other (a word answered before its read is the last one's),
    // and while the app reads the window itself (the port shared, the JTAG reads' acks not the app's)
    const uint32_t j_id = jt_read(R_IDENT_ID), j_fb = jt_read(R_VIDEO_FB_BASE);
    printf("JTAG: ident 0x%08X, fb_base 0x%08X\n", j_id, j_fb);
    check(j_id == id && j_fb == fb_base, "JTAG reads the window as the app does (trxdbg trx: ident, video.fb_base)");
    bool app_ok = true;
    uint32_t j_par = 0;
    int rounds = 0;
    for (int k = 0; k < 8; k++) {
        jt_start(0x101000 + ((R_IDENT_ID & 0xFFF) >> 2), false, 0);
        for (int i = 0; jt != J_DONE && i < 64; i++, rounds++) app_ok &= rd32(R_VIDEO_FB_BASE) == fb_base;
        j_par = jt_wait();
        if (j_par != id) break;
    }
    printf("JTAG beside the app: %d app reads of video.fb_base, last JTAG word 0x%08X\n", rounds, j_par);
    check(app_ok && j_par == id && rounds > 8, "JTAG and the app read the window at the same time, each its own word");

    // Freeze: the app's stop holds the machine, its release lets it run on
    app_stop = true;
    run_us(20);
    check(rd8(R_MACHINE_STATUS) & 2, "Freeze: the app's stop holds the machine (STATUS b1 = 1)");
    const uint32_t fz = rd32(R_MACHINE_FRAMES);
    run_us(50000);
    check(rd32(R_MACHINE_FRAMES) == fz, "Freeze: no frame while held");
    app_stop = false;
    run_us(50000);
    check(!(rd8(R_MACHINE_STATUS) & 2) && rd32(R_MACHINE_FRAMES) != fz, "Freeze released: the machine runs on");
    }
    if (sec("regs")) sec_regs();
    if (sec("gate")) sec_gate();
    if (sec("loader")) sec_loader();
    if (sec("load")) sec_load();
    if (sec("sw")) sec_sw();
    if (sec("key")) sec_key();
    if (sec("freq")) sec_freq();

    printf("%s\n", fails ? "FAIL" : "PASS");
    t->final();
    delete t;
    return fails ? 1 : 0;
}
