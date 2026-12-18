# m1-mem: memory block (9.1 row 5: WP3b + WP7). Branch `m1-mem`, files `cores/msx/rtl/msx_ddr.v`, `msx_mem.v`, `msx_avl.sv`

Section 1 is the contract for R4a (the sector buffer).

## 1. The hub port for the sector buffer (R4a): `msx_ddr`, clock `ui_clk`

The sector buffer (`rtl/own/msx_secbuf.sv`) is a client of `msx_ddr` on `ui_clk`. `msx_ddr` drives the host's `c_*` port; the client never sees `c_*`.
One command at a time, fixed priority: the cache's write queue / fills, then the tape adapter, then the sector buffer.

| Port of `msx_ddr` | Dir (hub) | Meaning |
|---|---|---|
| `sb_req` | in | A command is asked. Raise it with the other `sb_*` stable; hold both until `sb_done`; drop `sb_req` in the clock after `sb_done` (the hub sees it low after `sb_done`; it waits two clocks before it arbitrates again) |
| `sb_we` | in | 1 write, 0 read |
| `sb_line[22:0]` | in | the 16-byte line: **DDR2 byte address >> 4**. The sector buffer is `0x01B10000-0x01B1FFFF`, so lines `0x1B1000 .. 0x1B1FFF` (64 KiB = 4,096 lines; integrator 2026-12-18: the first draft said 0x01B100..0x01B1FF, msx_secbuf's REGION 0x1B1000 is right). The hub forms `c_addr = {1'b0, sb_line, 3'b000}` |
| `sb_wdata[127:0]` | in | write data; byte `i` of the line = `sb_wdata[8*i +: 8]` (little endian, the DDR2 word as the host's other clients use it) |
| `sb_mask[15:0]` | in | `c_wdf_mask` polarity: **bit i = 1: byte i is NOT written**. A whole-line write is `16'h0000` |
| `sb_done` | out | one `ui_clk` pulse: a write was taken by the port (`c_rdy`), or a read's data is in `sb_rdata` |
| `sb_rdata[127:0]` | out | the last read of the sector buffer **or the tape adapter** (one shared register): latch it in the clock of `sb_done`; a later tape read overwrites it |

Write: ~3 `ui_clk` from `sb_req` to `sb_done` when the port is free. Read: the DDR2 latency (293-693 ns random). Ordering: the port keeps the commands of
all clients in order of acceptance; a read after your own accepted write sees it. The cache is not involved: the sector buffer is outside system
memory (3.2), so no invalidate is needed. `ui_rst` resets the hub's state machine; a client that is waiting then waits for ever: hold `sb_req` only
while `ui_rst` is low or drop your own state with `ui_rst` as well (the hub replays nothing for you).

Instance (the integrator wires it; R4a takes `sb_*` from it):
```
msx_ddr ddr (.fclk(msx_free), .ui_clk(ui_clk), .ui_rst(ui_rst), ...  .sb_req(sb_req), .sb_we(sb_we), .sb_line(sb_line), .sb_wdata(sb_wdata),
             .sb_mask(sb_mask), .sb_done(sb_done), .sb_rdata(sb_rdata), ...);
```

## 2. Files and what is where

| File | Clock(s) | Content |
|---|---|---|
| `rtl/msx_mem.v` | `fclk` = `msx_free`; register bus and 3 crossings on `cpu_clk` | cache (16 KiB, 2-way, 16-byte lines), stage L/C pipeline, write-queue front (open entry with combining, 64-clock age), fill engine, bypass, INVAL sweep, ch2, ch3 idle, STATUS b7, statistics, the `mm` register bus (TAPE 0F0-0F7, STATS 188-194) |
| `rtl/msx_ddr.v` | `fclk` (FIFO write side), `ui_clk` | the 16 x 168-bit command FIFO (distributed RAM, gray pointers), the hub on `c_*`, fixed priority FIFO > tape > sector buffer, `c_en` gap |
| `rtl/msx_avl.sv` | `msx_clk`, `ui_clk`, `cpu_clk` | Avalon slave for `ddram.sv` (`DDRAM_*`), cassette area -> 3.2 map, the hub's tape client, the index-5 download emulation (`ioctl_*`), TAPE status |

`core.toml` `rtl` lines, in this order (`msx_mem.v` / `msx_ddr.v` straight under `rtl/`; **`sim/lint.sh` step 3 treats every `.v` straight under `rtl/` as the layer2's own and leaves it out of the msx_top list: right for these two, but `rtl/msx_avl.sv` is a `.sv` and would be taken into the msx_top list, where step 4 cannot reach it (it is instantiated in `layer2_msx`, not in `msx_top`) - exclude it by name in that filter, or call it `.v`-less; I did not touch `sim/lint.sh`**):
```
  "rtl/msx_mem.v",          # after rtl/msx_clk.v
  "rtl/msx_ddr.v",
  "rtl/msx_avl.sv",         # after rtl/msx_ram.sv (a .sv: read with -sv)
```

## 3. Instances in `layer2_msx.v` (the integrator's file)

```verilog
wire        mem_stall, mem_idle_c, dd_fq_we;
wire [167:0] dd_fq_wd;  wire [4:0] dd_fq_cnt;  wire dd_cc_tgl;  wire [127:0] dd_cc_line;
wire [26:0] t_size;  wire t_go, t_clr;  wire [7:0] t_stat;
wire        tp_req, tp_we, tp_done;  wire [22:0] tp_line;  wire [127:0] tp_wdata, rd_line;  wire [15:0] tp_mask;
wire [7:0]  mm_rdata;  // into msx_regs .mm_rdata
msx_mem mem (.fclk(msx_free), .cpu_clk(cpu_clk),
    .ch1_addr(c1_addr), .ch1_data(c1_data), .ch1_rnw(c1_rnw), .ch1_ram_cs(c1_ram_cs), .ch1_q(c1_q), .ch1_ready(c1_ready), .ch1_done(c1_done),
    .ch2_addr(c2_addr), .ch2_data(c2_data), .ch2_rnw(c2_rnw), .ch2_ram_cs(c2_ram_cs), .ch2_q(c2_q), .ch2_ready(c2_ready), .ch2_done(c2_done),
    .ch3_q(c3_q), .ch3_ready(c3_ready), .ch3_done(c3_done),               // ch3_addr/data/rnw/sram_cs/ram_cs of msx_top stay unconnected
    .acc_start(cpu_acc_start), .stall(mem_stall),
    .bypass_c(ctrl[3]), .inval_c(inval), .wr_idle_c(mem_idle_c),
    .mm_we(mm_we), .mm_re(mm_re), .fw_addr(fw_addr), .fw_wdata(fw_wdata), .mm_rdata(mm_rdata),
    .tape_size(t_size), .tape_go_tgl(t_go), .tape_clr_tgl(t_clr), .tape_stat(t_stat),
    .fq_we(dd_fq_we), .fq_wd(dd_fq_wd), .fq_cnt(dd_fq_cnt), .cc_done_tgl(dd_cc_tgl), .cc_line(dd_cc_line));
msx_ddr ddr (.fclk(msx_free), .ui_clk(ui_clk), .ui_rst(ui_rst),
    .fq_we(dd_fq_we), .fq_wd(dd_fq_wd), .fq_cnt(dd_fq_cnt), .cc_done_tgl(dd_cc_tgl), .cc_line(dd_cc_line),
    .tp_req(tp_req), .tp_we(tp_we), .tp_line(tp_line), .tp_wdata(tp_wdata), .tp_mask(tp_mask), .tp_done(tp_done),
    .sb_req(sb_req), .sb_we(sb_we), .sb_line(sb_line), .sb_wdata(sb_wdata), .sb_mask(sb_mask), .sb_done(sb_done), .rd_line(rd_line),
    .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren),
    .c_wdf_rdy(c_wdf_rdy), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid));
msx_avl avl (.msx_clk(msx_clk), .ui_clk(ui_clk), .ui_rst(ui_rst), .cpu_clk(cpu_clk),
    .DDRAM_BUSY(ddram_busy), .DDRAM_BURSTCNT(ddram_burst), .DDRAM_ADDR(ddram_addr), .DDRAM_DOUT(ddram_dout), .DDRAM_DOUT_READY(ddram_dout_ready),
    .DDRAM_RD(ddram_rd), .DDRAM_DIN(ddram_din), .DDRAM_BE(ddram_be), .DDRAM_WE(ddram_we),   // machine.DDRAM_*, the busy/dout/ready are inputs of machine
    .ioctl_download(io_dl), .ioctl_index(io_idx), .ioctl_addr(io_addr),                       // to machine.ioctl_*
    .tape_size(t_size), .tape_go_tgl(t_go), .tape_clr_tgl(t_clr), .tape_stat(t_stat),
    .tp_req(tp_req), .tp_we(tp_we), .tp_line(tp_line), .tp_wdata(tp_wdata), .tp_mask(tp_mask), .tp_done(tp_done), .rd_line(rd_line));
```
- `msx_clk` instance: `.stall(mem_stall)` (was `1'b0`). `mem_stall` is a function of `msx_free` flops and the machine's combinational bus only (no `msx_clk` flop but the machine's own registers feeding `ch1_*`, which is the pacer's design, 3.3).
- `status` (layer2): `status[7] = mem_idle_c` (was `1'b1`). Already on `cpu_clk` and filtered inside the block.
- `msx_regs`: `ctrl[3]` -> `.bypass_c`; `inval` -> `.inval_c` (one `cpu_clk`); the `mm` bus as `integrator-plan.md` 0 (`fw_addr[12:0]`; I decode `fw_addr[8:0]`).
- `c_*`: the idle `assign c_* = 0` lines go; `c_wdf_rdy`, `c_rdy`, `c_rd_valid`, `c_rd_data` come from the layer2's inputs. `msx_top`'s `ch*_ready/_done/_q` and `ioctl_*` and `DDRAM_*` are driven as above; `.ch3_*` outputs of `msx_top` stay open.
- `msx_top` `ch1_ready`/`ch1_done` are constant 1 on purpose: the pacer holds the clock instead of a wait, a request is always accepted (only `memory_upload`, tied idle, reads them).

**Where it differs from `integrator-plan.md` and why:** (a) the `mm` bus: I decode TAPE and STATS myself in `msx_mem` (`cpu_clk`, read registered at `mm_re`, no ack) as the plan says; the TAPE registers' *outputs* (`t_size/t_go/t_clr`) go to `msx_avl`, so the integrator wires them between my two modules. (b) `.stall` is combinational as the plan says. (c) the register map of TAPE is concretised (below). (d) `msx_avl.sv` is instantiated in `layer2_msx`, so `sim/lint.sh` needs the exclusion above.

## 4. Registers (`app/gateware.toml`; offsets from `0x101A0000`, page 0)

| Offset | Name | Dir | Content |
|---|---|---|---|
| 0F0-0F3 | TAPE_SIZE | RW | bytes of the `.CAS` in the cassette area, 27 bits little endian (0F3 b2:0); the value of `ioctl_addr` |
| 0F4 | TAPE_CTL | W | b0 start the index-5 event (toggle), b1 clear the sticky error (toggle); wait for STAT b1 = 0 before the next strobe |
| 0F5 | TAPE_STAT | R | b0 sticky error (a `ddram` access outside the cassette area), b1 an event not through the machine yet |
| 0F6-0F7 | | | read 0 |
| 188-18B | FILLS | R | line fills asked (cache misses and bypass reads) |
| 18C-18F | WRITES | R | machine writes committed (ch1 + ch2) |
| 190-193 | STALL | R | `msx_free` clocks with the cache's stall up (misses, write-queue full, sweeps; the held share of the gate is HELD 184) |
| 194 | QHW | R | high water of the command FIFO, entries 0..16 |
| 195-1BF | | | read 0 |

A read of byte 0 of a 32-bit field copies the whole field; bytes 1-3 read the copy (a four-byte read is consistent). Values refresh about every 10 ms (a snapshot handshake). CTRL b3 = bypass (`ctrl[3]`, the app's own read-modify-write); STATUS b7 = no write in flight and no invalidate under way; INVAL = any write to 0A6.
App needs (the app coder's): the cassette is written to `0x01000000` (limit 1 MiB), SIZE, then CTL b0. After R1 or R2 wrote system memory: write INVAL, wait for STATUS b7 = 1 (the sweep takes 512 `msx_free` clocks and the machine's gate is shut meanwhile). Before the app reads system memory: STATUS b7 = 1 (all machine writes have been taken by the DDR2 port).

## 5. Constraints (`msx.xdc`; every crossing is already untimed by the `msx_free` `set_clock_groups`)

All first flops of a crossing are `(* ASYNC_REG = "TRUE" *)`. Quasi-static or toggle-qualified data (nothing needs a bound):
- toggles: `inval_tgl` (cpu->free), `inv_ack` (free->cpu), `cc_done_tgl` (ui->free), `sn_req`/`sn_ack` (statistics), `req_tgl`/`dn_tgl` of `msx_avl` (msx_clk<->ui), `tape_go_tgl`/`tape_clr_tgl` (cpu->msx_clk), `go_ack` (msx_clk->cpu), `err` (msx_clk->cpu);
- levels: `bypass_c` (cpu->free), `idle_f` (free->cpu);
- data beside a toggle, set at least one clock of the sender before it and held until its answer: `cc_line` (ui -> read by the engine and **written straight into the data RAM as `d_wd`**), `sh_*` statistics shadows, the request fields of `msx_avl` (`a_w`, `a_be`, `a_din`, `a_we` msx_clk -> ui), `rd64` (ui -> msx_clk), `tape_size` / `size_m`.
Needs a bound: the **gray pointers of the FIFO** (`wpg` free->ui, `rpg` ui->free, 5 bits each): they must arrive together within less than one period of the receiving clock, otherwise a one-clock-old pointer mixes bits. Proposed, if the clock-group statement leaves them unbounded:
```
set_max_delay -datapath_only 10.0 -from [get_cells -hier -filter {NAME =~ *ddr/wpg_reg*}] -to [get_cells -hier -filter {NAME =~ *ddr/wp_s1_reg*}]
set_max_delay -datapath_only 10.0 -from [get_cells -hier -filter {NAME =~ *ddr/rpg_reg*}] -to [get_cells -hier -filter {NAME =~ *ddr/rp_s1_reg*}]
```
The FIFO's LUT-RAM data (`fmem`, written on `msx_free`, read asynchronously on `ui_clk` at a pointer the writer has already passed by >= 2 `ui_clk`) is a clock-group crossing by construction, the standard asynchronous-FIFO argument; no constraint.

## 6. Provenance / NOTICE

Own code (SPDX GPL-3.0-or-later). The structure of the lookup/fill/queue follows MultiCore `cores/snes/trx/snes_mem.v` and `snes_cch.v` (read in full; "Written for this project (TREX), no upstream code" in those files, no line copied: this cache is 2-way with 256-bit sets, byte-enable data RAM, a combining queue and the msx_free/msx_clk gate, none of which is in the SNES one). The hub's issue/gap/wait pattern is `snes_mem.v` `U_IDLE/U_ISSUE/U_WAITR`; the Avalon slave answers `ddram.sv` (MiSTer, GPL-3.0, vendored unchanged). No NOTICE line is needed beyond the existing ones; PROVENANCE: "msx_mem.v, msx_ddr.v, msx_avl.sv: own, after MultiCore snes_mem.v/snes_cch.v (structure)".

## 7. Resources and the critical path (expected, nothing measured; no Vivado run)

- **Block RAM:** 4 RAMB36 (`dmem`, 512 x 256, 32 byte enables, SDP) + 1 RAMB18 (`tmem`, 512 x 30) = 4.5 tiles. The FIFO is **not** block RAM (9.2: no tile left): distributed RAM 16 x 168 ~ 28 RAM32M = ~112 LUT (as RAM) + pointers; the LRU bits 512 x 1 ~ 8 LUT as RAM. Whole block estimate: ~450-550 LUT, ~700 FF (the 128-bit `op_data`, `cc_line`, `ub_line`, `c_wdf_data`, `rd_line`, `tp_wdata`).
- **Critical path (3.3):** `tmem` clk-to-out -> compare of 14 tag bits + valid, two ways (xnor pairs + AND: 2 LUT6 levels) -> `hit_all` -> `miss` (1 level, with `cs1_q`, `rd_q`) -> `stall` OR with three registered terms (same LUT or +1) -> `msx_clk.v` `run` (+1) -> BUFGCE CE: **about 4-5 LUT levels** behind the tag RAM, in one 46.6 ns period. Second: machine registers -> slots -> `ch1_addr` -> `rset` mux (`sel2` from `ch1_ram_cs`) -> `tmem`/`dmem` address in one period (the mapper logic's depth is the machine's). Third: `dmem` clk-to-out -> 16:1 byte select from `a_q` -> `h1` select (1 LUT) -> `bypass` select -> `ch1_q` -> `d_to_cpu` (the CPU samples it at a clock edge later).
- Smoke test I ran (iverilog, scratch, **not committed, not a bench**): random reads/writes of ch1 (1 KiB hot area and 1 MiB) against a DDR2 model with latency, ch2 writes among them, bypass on/off, direct DDR2 writes + INVAL: 0 read errors in 17,000 reads; controls (INVAL left out) fail with 1,477; tape read of both halves, the outside-area read (FF + error), index-5 download. This does not replace S4.

## 8. Open points

1. **CPU timing assumption.** The pacer relies on ch1's address staying put until the CPU samples (>= 3 `msx_clk` per bus cycle: true for the Z80 at 3.58 MHz (6), the R800 (3) is out of scope). `cpu_acc_start` only makes a back-to-back read a new request. S4 checks it.
2. **Write cycles are taken once per change of (address, rnw, data, cs)**, as `sdram.sv` starts on a rising `ram_cs` (the spec's cite; `sdram.sv` is not in the tree, I took that from 3.3 and the review, not from code). Two identical writes with `ram_cs` never dropping between are one write.
3. **ch2** is write-only (`flash.sv` never reads; `ch2_q` = FF). A ch2 write waits for a clock where ch1 has no request: a program that never leaves ch1 idle for a clock would starve it (the Z80 does, between bus cycles).
4. **Bypass** is per read: one fill, the line held for the access, not cached; a write in bypass still goes through the queue. Both edges of CTRL b3 sweep the cache (the machine stalls 512 clocks).
5. **Statistics are first-cut** (4 counters, no hit/miss split by channel). Hit rate = 1 - FILLS / accesses is not available (no access counter): decision for Alex if wanted before the board test.
6. **`ch1_ready/_done` = 1, `ch3_q` = FF, `ch3_ready/_done` = 1**: protocol constants, listed in section 3.
7. ui_rst in the middle of a fill replays it (the FIFO pointer moves when the data came); a tape/sector-buffer client waiting for `*_done` across a `ui_rst` waits for ever (stated in section 1 for R4a).
