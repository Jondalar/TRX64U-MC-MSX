// SPDX-License-Identifier: GPL-3.0-only
// WP-R4b's bench (see tb_tc.sv): one script of a Z80's accesses to the TC8566AF registers, run against the vendored chain (A), then against msx_tcface (B) on the same model, from the same
// phase of the rotation. What the CPU sees (data bytes, result bytes, status at fixed points) must be equal; the time from the last command byte to the result may differ by --tol ms; the
// images of the two must be equal at the end. The FM and unit 2/3 answers (B only) are checked against their rule. Controls: --control N breaks one thing in B, the run must turn red.
//   tb_tc [--tol MS] [--control N] [--only NAME] [--quick]
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "Vtb_tc.h"
#include "verilated.h"

static const uint64_t SYSCLK = SYSCLK_HZ;           // -DSYSCLK_HZ from the build script
static const uint64_t ROT = SYSCLK / 5;
static Vtb_tc *top;
static uint64_t cyc = 0;
static int g_control = 0;

static void tick() { top->clk = 0; top->eval(); top->clk = 1; top->eval(); cyc++; }
static void ticks(uint64_t n) { while (n--) tick(); }
static uint64_t ms(double m) { return (uint64_t)(m * SYSCLK / 1000.0); }

struct Ent { char k; uint32_t v; };
struct Run {
  std::vector<Ent> log;
  std::vector<std::string> tname;
  std::vector<uint64_t> tm;                         // clocks from the last command byte to the end of the execution phase
  std::vector<std::string> fails;                   // rule checks (B)
  bool timeout = false;
};

struct Cpu {
  int which;                                        // 0 = A (vendored chain), 1 = B (msx_tcface)
  Run &r;
  uint64_t deadline;
  Cpu(int w, Run &rr) : which(w), r(rr) { deadline = cyc + ms(60000); }
  void wr_reg(uint16_t a, uint8_t v) {
    top->addr = a; top->wdata = v; top->wr = 1; ticks(5); top->wr = 0; ticks(3);
  }
  uint8_t rd_reg(uint16_t a) {
    top->addr = a; top->rd = 1; ticks(4); uint8_t v = top->rdata; ticks(1); top->rd = 0; ticks(3); return v;
  }
  bool dead() { if (cyc > deadline) { r.timeout = true; } return r.timeout; }
  uint8_t st() { return rd_reg(0x7FFA); }
  void log(char k, uint32_t v) { r.log.push_back({k, v}); }
  void put(uint8_t b) {                              // command / parameter byte
    while (!dead()) { uint8_t s = st(); if ((s & 0xC0) == 0x80) break; ticks(6); }
    if (!dead()) wr_reg(0x7FFB, b);
  }
  uint8_t get(char k) {                              // result byte
    while (!dead()) { uint8_t s = st(); if ((s & 0xC0) == 0xC0) break; ticks(6); }
    if (dead()) return 0;
    uint8_t v = rd_reg(0x7FFB); log(k, v); return v;
  }
  void tcpulse() { if (which == 1 && g_control == 3) return; wr_reg(0x7FF9, 1); wr_reg(0x7FF9, 0); }
  void ticks(uint64_t n) { ::ticks(n); }
  void idle_ms(double m) { ::ticks(ms(m)); }
  void mark(const char *n, uint64_t t0) { r.tname.push_back(n); r.tm.push_back(cyc - t0); }

  // the execution phase of a command that moves data: read bytes until the execution ends
  uint64_t t_cmd0 = 0;
  void send(std::vector<uint8_t> c) { for (size_t i = 0; i < c.size() && !dead(); i++) put(c[i]); t_cmd0 = cyc; }
  void exec_read(int delay_clk, int tc_at, int maxb = 1 << 20) {
    int n = 0;
    while (!dead()) {
      uint8_t s = st();
      if ((s & 0xE0) == 0xE0) { uint8_t b = rd_reg(0x7FFB); log('D', b); n++; if (n == tc_at) tcpulse(); if (delay_clk) ticks(delay_clk); if (n >= maxb) break; }
      else if ((s & 0x20) == 0) break;
      else ticks(2);
    }
  }
  void exec_write(int ngen, int delay_clk, int tc_at, int seed) {
    int n = 0;
    while (!dead()) {
      uint8_t s = st();
      if ((s & 0xE0) == 0xA0) { wr_reg(0x7FFB, (uint8_t)((n * 7 + seed) & 0xFF)); n++; if (n == tc_at) tcpulse(); if (delay_clk) ticks(delay_clk); }
      else if ((s & 0x20) == 0) break;
      else ticks(2);
      (void)ngen;
    }
  }
  void exec_wait() { while (!dead()) { uint8_t s = st(); if ((s & 0x20) == 0) break; ticks(20); } }
  void results(const char *name, int n, uint64_t t0) {
    // the result phase starts when RQM and DIO and CB are set
    while (!dead()) { uint8_t s = st(); if ((s & 0xD0) == 0xD0) break; ticks(6); }
    mark(name, t0);
    for (int i = 0; i < n; i++) get('R');
    uint8_t s = st(); log('S', s);                   // back to the command phase
  }
  void sis(int expect_tries = 4000) {
    for (int i = 0; i < expect_tries && !dead(); i++) {
      put(0x08);
      uint8_t s0 = get('R');
      if (s0 == 0x80) { idle_ms(2); continue; }
      get('R'); return;
    }
  }
  void specify() { send({0x03, 0xDF, 0x05}); }
  void cmd_rw(uint8_t op, int us, int hd, int c, int h, int r_, int n, int eot, int gpl, int dtl) {
    send({op, (uint8_t)((hd << 2) | us), (uint8_t)c, (uint8_t)h, (uint8_t)r_, (uint8_t)n, (uint8_t)eot, (uint8_t)gpl, (uint8_t)dtl});
  }
  void seek(int us, int c) { send({0x0F, (uint8_t)us, (uint8_t)c}); }
  void recal(int us) { send({0x07, (uint8_t)us}); }
  void ctl(uint8_t v) { wr_reg(0x7FF8, v); }
};

static void scenario(Cpu &c, bool quick) {
  Run &r = c.r;
  c.ctl(0x11);                                       // drive 0, motor 0
  c.idle_ms(30);
  c.specify();
  c.log('S', c.st());
  // recalibrate, seek, read id
  c.recal(0); c.sis();
  c.seek(0, 5); c.sis();
  c.send({0x4A, 0x00}); c.results("readid", 7, c.t_cmd0);
  c.send({0x4A, 0x04}); c.results("readid h1", 7, c.t_cmd0);
  // sense drive status
  c.send({0x04, 0x00}); c.get('R'); c.send({0x04, 0x04}); c.get('R'); c.send({0x04, 0x01}); c.get('R');
  // invalid command
  c.send({0x0B}); c.get('R');
  // read one sector, with and without TC, several
  c.cmd_rw(0x46, 0, 0, 5, 0, 3, 2, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read 5/0/3", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 3, 2, 3, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read to EOT", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 1, 2, 9, 0x1B, 0xFF); c.exec_read(0, 512 * 2 + 17); c.results("read 2 sectors + TC", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 9, 2, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read 9 EOT", 7, c.t_cmd0);
  // errors: wrong C (WC), wrong R (ND), wrong N (ND), wrong H
  c.cmd_rw(0x46, 0, 0, 6, 0, 1, 2, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read wrong C", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 10, 2, 10, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read R 10", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 1, 3, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read N 3", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 1, 1, 2, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read H 1 side 0", 7, c.t_cmd0);
  // overrun: a CPU that takes 100 us a byte
  c.cmd_rw(0x46, 0, 0, 5, 0, 2, 2, 2, 0x1B, 0xFF); c.exec_read((int)ms(0.05), 0); c.results("read overrun", 7, c.t_cmd0);
  // the other side, MT over both
  c.cmd_rw(0xC6, 0, 1, 5, 1, 8, 2, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read MT side 1", 7, c.t_cmd0);
  c.cmd_rw(0xC6, 0, 0, 5, 0, 9, 2, 2, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read MT 0 to 1", 7, c.t_cmd0);
  // read deleted data (skip and no skip), read a track
  c.cmd_rw(0x4C, 0, 0, 5, 0, 4, 2, 4, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read deleted", 7, c.t_cmd0);
  c.cmd_rw(0x6C, 0, 0, 5, 0, 4, 2, 6, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read deleted SK", 7, c.t_cmd0);
  c.cmd_rw(0x42, 0, 0, 5, 0, 1, 2, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read a track", 7, c.t_cmd0);
  // N other than 2: the controller counts 128 << N bytes of the track's stream (CRC, gaps, the next sector's marks and ID and data) and two after them; both chains must deliver the same
  // bytes and the same DE DD. N 3 reads across the next sector (and, with EOT 7, over the index into the head gap), N 0 stops inside the data field, N 4 spans four sectors.
  c.cmd_rw(0x42, 0, 0, 5, 0, 1, 3, 3, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read a track N 3", 7, c.t_cmd0);
  if (!quick) {
    c.cmd_rw(0x42, 0, 0, 5, 0, 1, 1, 3, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read a track N 1", 7, c.t_cmd0);
    c.cmd_rw(0x42, 0, 0, 5, 0, 1, 0, 2, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read a track N 0", 7, c.t_cmd0);
    c.cmd_rw(0x42, 0, 0, 5, 0, 1, 4, 2, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read a track N 4", 7, c.t_cmd0);
    c.cmd_rw(0x42, 0, 0, 5, 0, 1, 3, 7, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read a track N 3 over the index", 7, c.t_cmd0);
  }
  // scan: the compare bytes are what the sector holds (equal) or FF
  c.cmd_rw(0x51, 0, 0, 5, 0, 2, 2, 2, 0x1B, 0xFF); c.exec_write(512, 0, 0, 0); c.results("scan eq", 7, c.t_cmd0);
  // write a sector, read it back, and the track of a write over the seek
  c.cmd_rw(0x45, 0, 0, 5, 0, 4, 2, 4, 0x1B, 0xFF); c.exec_write(512, 0, 0, 3); c.results("write 5/0/4", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 4, 2, 4, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read back 5/0/4", 7, c.t_cmd0);
  c.cmd_rw(0x45, 0, 0, 5, 0, 6, 2, 7, 0x1B, 0xFF); c.exec_write(1024, 0, 700, 9); c.results("write 2 sectors + TC", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 6, 2, 7, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read back 6-7", 7, c.t_cmd0);
  c.cmd_rw(0x45, 0, 0, 5, 0, 2, 2, 2, 0x1B, 0xFF); c.exec_write(512, (int)ms(0.05), 0, 5); c.results("write underrun", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 5, 0, 2, 2, 2, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read back 2", 7, c.t_cmd0);
  // seek elsewhere, write there, read there; far seek
  c.seek(0, 40); c.sis();
  c.cmd_rw(0x45, 0, 0, 40, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_write(512, 0, 0, 77); c.results("write 40/0/1", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 40, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read 40/0/1", 7, c.t_cmd0);
  c.seek(0, 84); c.sis();
  c.cmd_rw(0x46, 0, 0, 84, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read 84 (not recorded)", 7, c.t_cmd0);
  c.recal(0); c.sis();
  // format track 3 with E5, N 2, 9 sectors, then N 3 (no change), then read it
  c.seek(0, 3); c.sis();
  c.send({0x4D, 0x00, 0x02, 0x09, 0x2A, 0xE5});
  for (int s = 1; s <= 9 && !c.dead(); s++) {
    int need = 4, got = 0; uint8_t idb[4] = {3, 0, (uint8_t)s, 2};
    while (got < need && !c.dead()) { uint8_t x = c.st(); if ((x & 0xE0) == 0xA0) { c.wr_reg(0x7FFB, idb[got]); got++; } else c.ticks(2); }
  }
  c.exec_wait(); c.results("format 3/0", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 3, 0, 1, 2, 9, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read formatted", 7, c.t_cmd0);
  c.send({0x4D, 0x00, 0x03, 0x01, 0x2A, 0x11});
  { uint8_t idb[4] = {3, 0, 1, 3}; int got = 0; while (got < 4 && !c.dead()) { uint8_t x = c.st(); if ((x & 0xE0) == 0xA0) { c.wr_reg(0x7FFB, idb[got]); got++; } else c.ticks(2); } }
  c.exec_wait(); c.results("format N 3", 7, c.t_cmd0);
  c.cmd_rw(0x46, 0, 0, 3, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read after N 3 format", 7, c.t_cmd0);
  // write protected: drive 0 read only (the media are mounted again): a write and a format end with NW
  top->ro = 1; top->mount = 1; c.ticks(8); top->mount = 0; c.idle_ms(5);
  c.log('S', c.st());
  c.send({0x04, 0x00}); c.get('R');
  c.cmd_rw(0x45, 0, 0, 3, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_write(512, 0, 0, 1); c.results("write protected", 7, c.t_cmd0);
  c.send({0x4D, 0x00, 0x02, 0x09, 0x2A, 0xE5}); c.exec_wait(); c.results("format protected", 7, c.t_cmd0);
  top->ro = 0; top->mount = 1; c.ticks(8); top->mount = 0; c.idle_ms(5);
  // a seek on the second drive with no disk, a read on it (not ready: 800 ms)
  c.ctl(0x21); c.idle_ms(10);
  c.send({0x04, 0x01}); c.get('R');
  c.seek(1, 4); c.sis();
  if (!quick) { c.cmd_rw(0x46, 1, 0, 4, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_read(0, 0); c.results("read not ready", 7, c.t_cmd0); }
  c.ctl(0x11); c.idle_ms(10);
  c.log('S', c.st());
  (void)r;
}

// the rule of 6.5.3 (N4 TC, N5): B only
static void rules(Cpu &c) {
  Run &r = c.r;
  auto check = [&](bool ok, const char *what) { if (!ok) r.fails.push_back(what); };
  c.ctl(0x11); c.idle_ms(10);
  c.recal(0); c.sis();
  // FM read id, FM read data, FM write: two index holes, IC 01, MA, nothing moved
  uint64_t t0;
  c.send({0x0A, 0x00}); t0 = c.t_cmd0; c.results("rule fm readid", 7, t0);
  { size_t n = r.log.size(); uint8_t st0 = r.log[n - 8].v, st1 = r.log[n - 7].v, st2 = r.log[n - 6].v;
    check(st0 == 0x40, "FM read id: ST0 is not 40h"); check(st1 == 0x01, "FM read id: ST1 is not MA"); check(st2 == 0x00, "FM read id: ST2 is not 0");
    uint64_t dt = r.tm.back(); check(dt > ms(190) && dt < ms(520), "FM read id: not two index holes long"); }
  c.cmd_rw(0x06, 0, 0, 0, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_read(0, 0); c.results("rule fm read", 7, c.t_cmd0);
  { size_t n = r.log.size(); check(r.log[n - 8].v == 0x40 && r.log[n - 7].v == 0x01, "FM read: not IC 01 MA"); }
  c.cmd_rw(0x05, 0, 0, 0, 0, 1, 2, 1, 0x1B, 0xFF); c.exec_write(512, 0, 0, 1); c.results("rule fm write", 7, c.t_cmd0);
  { size_t n = r.log.size(); check(r.log[n - 8].v == 0x40 && r.log[n - 7].v == 0x01, "FM write: not IC 01 MA"); }
  // units 2 and 3: a seek error
  c.seek(2, 5); c.sis();
  { size_t n = r.log.size(); check(r.log[n - 2].v == 0x72, "unit 2 seek: ST0 is not 72h"); check(r.log[n - 1].v == 0x00, "unit 2 seek: PCN is not 0"); }
  c.recal(3); c.sis();
  { size_t n = r.log.size(); check(r.log[n - 2].v == 0x73, "unit 3 recalibrate: ST0 is not 73h"); check(r.log[n - 1].v == 0x00, "unit 3 recalibrate: PCN is not 0"); }
}

static bool run_one(int which, Run &run, bool quick, uint64_t phase) {
  // reset at the same phase of the rotation in both runs (A's index follows the free running clock, B's the reset)
  while ((cyc % ROT) != phase) tick();
  top->reset = 1; top->sel_b = which; top->rd = 0; top->wr = 0; ticks(16); top->reset = 0; ticks(8);
  Cpu c(which, run);
  scenario(c, quick);
  if (which == 1) rules(c);
  return !run.timeout;
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  double tol = 15.0; bool quick = false;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--tol") && i + 1 < argc) tol = atof(argv[++i]);
    else if (!strcmp(argv[i], "--control") && i + 1 < argc) g_control = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--quick")) quick = true;
  }
  top = new Vtb_tc;
  top->geo0 = 1; top->geo1 = 3; top->ro = 0; top->mount = 0; top->cmp_go = 0; top->reset = 1; top->rd = 0; top->wr = 0; top->sel_b = 0;
  top->ctl = (g_control == 1) ? 1 : (g_control == 2) ? 2 : (g_control == 4) ? 4 : 0;
  ticks(4);
  // the media are mounted before the first reset
  top->mount = 1; ticks(6); top->mount = 0; ticks(4);
  Run A, B;
  const uint64_t phase = 16;
  bool okA = run_one(0, A, quick, phase);
  bool okB = run_one(1, B, quick, phase);
  int fails = 0;
  if (!okA) { printf("FAIL  run A timed out\n"); fails++; }
  if (!okB) { printf("FAIL  run B timed out\n"); fails++; }
  // what the CPU saw
  size_t nA = A.log.size(), nB = B.log.size(), n = 0; int shown = 0;
  size_t nEq = nA < nB ? nA : nB;
  // B's log has the rule checks after the common part: compare the common part only
  for (size_t i = 0; i < nEq; i++) {
    if (A.log[i].k != B.log[i].k || A.log[i].v != B.log[i].v) {
      if (shown++ < 12) printf("FAIL  log[%zu]: A %c %02X, B %c %02X\n", i, A.log[i].k, A.log[i].v, B.log[i].k, B.log[i].v);
      n++;
    }
  }
  size_t common = A.log.size();
  if (nB < common) { printf("FAIL  B's log is shorter (%zu) than A's (%zu)\n", nB, common); fails++; }
  if (n) { printf("FAIL  %zu of %zu entries differ\n", n, common); fails++; }
  else if (nB >= common) printf("pass  %zu entries (data, results, status) equal\n", common);
  // timing
  double worst = 0; size_t nt = A.tm.size() < B.tm.size() ? A.tm.size() : B.tm.size(); int tbad = 0;
  for (size_t i = 0; i < nt; i++) {
    double a = A.tm[i] * 1000.0 / SYSCLK, b = B.tm[i] * 1000.0 / SYSCLK, d = b - a; if (d < 0) d = -d;
    if (d > worst) worst = d;
    if (d > tol) { tbad++; printf("FAIL  time %-28s A %8.2f ms  B %8.2f ms\n", A.tname[i].c_str(), a, b); }
  }
  if (tbad) { printf("FAIL  %d of %zu execution times differ by more than %.1f ms\n", tbad, nt, tol); fails++; }
  else printf("pass  %zu execution times within %.1f ms (worst %.2f)\n", nt, tol, worst);
  // images
  top->cmp_go = 1; tick(); top->cmp_go = 0; ticks(3);
  uint32_t diff = top->img_diff;
  if (diff) { printf("FAIL  the images differ in %u bytes\n", diff); fails++; } else printf("pass  the images of A and B are equal\n");
  // the rule
  for (auto &f : B.fails) { printf("FAIL  rule: %s\n", f.c_str()); fails++; }
  if (B.fails.empty() && okB) printf("pass  FM commands and units 2 / 3 answer as the rule says\n");
  printf("B loaded %u sectors and stored %u\n", top->b_loads, top->b_stores);
  printf("%s\n", fails ? "tb_tc: RED" : "tb_tc: green");
  delete top;
  return fails ? 1 : 0;
}
