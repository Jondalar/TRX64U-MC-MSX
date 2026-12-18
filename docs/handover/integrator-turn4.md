# Integrator, turn 4 prepared (branch `m1`, 2026-12-18, not pushed)

Input: turn 3, run 50374832426 (m1 `8f682c7`). `msx` routed: 26,513 LUT (81.3 %), WNS +0.127 ns, 0 routing errors. `msx2`: DRC REQP-1962 (16 errors, every RAMB36 pair of
`vram_lo` and `g_vram_hi.vram_hi`), placer not run; LUT after `opt_design` 31,886 (97.8 %), levers N6 30,552, L3 31,178, L1 31,329, all three 29,356. The levers stay Alex's
decision: nothing here switches one (flat flow, `core.toml` unchanged). The push waits for that decision (orchestrator).

## 1. REQP-1962 in `msx2`: each 64K plane as two 32K banks

- **Cause.** `spram #(.addr_width(16))` (`rtl/msx_ram.sv`, single port: write address = read address, the read address registered, `q = mem[raddr]`) is one 64K x 8 array.
  Vivado maps it to eight cascaded RAMB36E1 pairs (64K x 1, `vivado.log` block RAM table: `64 K x 8 (WRITE_FIRST)`, port A only, 16 RAMB36 a plane), and the placer's DRC
  rejects their ADDRARDADDR[15] pins. The single port is not enough: turn 3 had no second port (`msx_vram` was gone) and still failed. MultiCore's 64K arrays that place
  are written with the output register (`cores/snes/trx/snes_core.v:204-215`, `aram`), `spram` with the address register (Vivado: "Read Address Register Found ... will not
  be able to pipeline it"); its C128 split its dual port 64K arrays into 32K ones for the same DRC (`cores/c128/c64_mem_c128.v:98-104`). Which of the two styles Vivado
  cascades badly is not proven here; the split removes the cascade whatever the reason.
- **Fix** (`rtl/patched/msx_system.sv`, `g_vram64`, only for `MSX::VRAM_AW == 16`): `vram_lo0/1`, `vram_hi0/1`, four `spram #(.addr_width(15))`, write enable gated by
  address bit 15, `q` chosen by bit 15 registered beside the address (`a15_q`, the same clock as `spram`'s `raddr`), so `q` is the byte of last clock's address with that
  clock's write, as before. A 32K x 8 bank is eight RAMB36 of 32K x 1: no cascade, the same 16 tiles a plane (`msx2` 55 RAMB36 / 23 RAMB18 as before). Cost: 16 LUT (two
  8-bit 2:1 muxes) + 1 FF. Same as turn 2's `msx_vram` split (`348c7e7`), which made REQP-1962 go away then.
- **`msx` unaffected:** `VRAM_AW = 14` (`MSX_V_VRAM16`) takes `g_vram16`, the single 16K `spram` as before (only the generate name changed; nothing refers to it:
  grep over `sim/`, `measure/*.tcl`, `build.tcl`, `msx.xdc`). Why not `msx_ram.sv` itself (output-register `spram`): it changes every `spram` of the machine (keyboard,
  nvram, track buffer), not only the one that fails.
- `msx_system.sv.diff` regenerated (`diff -u`, labels `a/`, `b/`), first line names the split; `app/data/NOTICE` regenerated (`make_notice.py`: it carries that line).

## 2. Slimming our own blocks (function and register map unchanged)

Where the counts come from: turn 3's `utilization_hier_synth.rpt` (flat synthesis, `rebuilt` hierarchy) and turn 2's `-flatten_hierarchy none` pass of the pre-state
design (`utilization_pass_prestate_msx2_none.rpt`, run 50341373962; these four files have not changed since, but for the state words of the faces). yosys 0.70
`synth_xilinx -family xc7 -flatten` of one module (scratch copies with the package types as plain arrays and `return` as assignments; `nice -n 20`, seconds each).

| Block | rebuilt (turn 3) | own, `none` (turn 2) | yosys alone, before | Change | yosys after | Vivado estimate |
|---|---|---|---|---|---|---|
| `msx_loader` (R1) | 1,442 + 70 LUTRAM, 904 FF | **250** + 70 LUTRAM, 904 FF | not parsed (unpacked struct ports) | none | | 0 |
| `msx_devram` (R2) | 1,213, 698 FF | 1,220, 698 FF | 2,143 LUT, 693 FF | FLMAP and FLASH readback into distributed RAM, shared borrow | 540 LUT + 8 RAM32M + 8 RAM64X1S, 469 FF | **-500 .. -800 LUT, -224 FF** |
| `msx_tcface` (R4b) | 1,425, 716 FF | 1,483 (with state words) | 1,634 LUT, 726 FF | none | | 0 (items below: -30) |
| `msx_wdface` (R4a) | 723, 470 FF | 805 (with state words) | 859 LUT, 473 FF | none | | 0 |

**`msx_loader`: nothing to slim.** Its own logic is 250 LUT: the write enables of the tables (`io_device` 32 x 3 x 4 fields, `lookup_SRAM`, `io_memory`, expanders,
`fw_block`, `msx_config`; one per field, the data straight from `ld_wdata`) and the 64:1 mux `fw_block[layout_id]`. The tables that are read by one index are already
distributed RAM (`lay`, `ram`: the 70 LUTRAM). The other 1,190 LUT the `rebuilt` hierarchy puts under it are its readers' logic merged into cones that start at its flip-flops
(`msx_slots`' address arithmetic on `active_RAM` / `lookup_SRAM`, the devices' port compares `(addr & mask) == port`, the `io_memory[mem_ref]` muxes of `kanji`, `kanji12`,
`opl4`): in the `none` pass those LUTs are counted in `msx_slots` and `devices`. Moving them needs the readers (vendored) or the contract changed: section 3.

**`msx_devram`** (`rtl/own/msx_devram.sv`):
- FLMAP (2 x 128 marks) was 256 flip-flops, each with its own next-state logic (window byte write, or set by one of two flash entries through a 7-bit block decode) and a
  256:8 read mux. yosys with FLMAP cut out: 570 LUT instead of 2,143, i.e. 1,573 LUT of its count were FLMAP. Now: eight banks of 32 x 1 distributed RAM (bank b, address
  {cartridge, k} = bit b of byte k = chip block 8k + b), one shared write address, a write enable per bank: the window's byte writes all eight banks, a mark one. A hit of entry n
  is held in `mk_p[n]` / `mk_b[n]` and written the clock after (lowest entry first, one per clock); a window write of FLMAP waits in S_A0 while a mark is pending, so the marks
  are written after it, as a mark won over a window write of the same clock before. The window reads the eight banks at its address (no mux).
- FLASH readback was a mux of 44 field bytes; now a 64 x 8 distributed RAM copy written with the same window write, masked to the bits the field keeps (bytes 0/10 b0, 4 b2:0,
  7 b6:0, 11-15 nothing). The table changes only by those writes, so the copy is always the table (both start at 0). yosys: 116 LUT for the old mux.
- The hit's `fl_addr_q >= addr` is the borrow of the `fl_addr_q - addr` the offset computes anyway (`fl_dif[27]`), one 27-bit comparator less per entry (4 x ~14 LUT).
- What is different, cycle by cycle: a mark reaches FLMAP one clock later (the dirty bit is set in the clock it was before), and a window write of FLMAP can be one clock later.
  The window is asynchronous to the flash engine (two crossings), so both are outcomes the old design also produced for another arrival phase. One corner is not: if two
  flash areas overlap (one write hits two entries in one clock) and the flash engine issues a new write to the same entry in the very next clock, the waiting mark is replaced.
  Upstream's areas do not overlap (two areas of a cartridge are two RAM entries, `memory_upload.sv:228-241`); the app's writer of the FLASH table (the R2 app side) does not
  exist yet (grep `app/lib`: no writer of 0040-007F) and must keep that property. The flash engine holds `sdram_req` until `sdram_done` and drops it for at least one clock
  between writes (`flash.sv:221-232`).
- **Not proven yet:** `sim/nv` (arm B = this module against the vendored `nvram.sv`, flash areas with marks, save images compared) is a Verilator model build and did not
  run (day rule). It must be green before the push.

**`msx_tcface`, `msx_wdface`: no cone to take.** The widest coarse cells (yosys, before techmap) are small: the command decode (5 x 20 pmux), `seclen` (8 x 7 pmux, twice),
the stream byte `sb_b` (8 x 6), 15-bit counters. The two CRC16 units cost nothing measurable (cut out: 1,639 LUT against 1,634). The LUTs are the controllers themselves
(command / result phase, rotation, seek engine and Sense Interrupt queue, timers, status), the vendored chain's behaviour that the benches `sim/fdc`, `sim/fdc/tc` hold.
Exact items left, each under 30 LUT, not done because no bench may run today and they are small: `seclen` once (the format's length through the same function), the 0.5 ms
tick (`hms_cnt`, 14 bit) from `msx_secbuf` beside `t_ms`.

## 3. Savings that need the contract (or the vendored readers) changed: not done

- `io_memory[io_device[t][k].mem_ref]` resolved per device by the app (a base / size per device copy instead of an index into 8 entries): removes the 8:1 x 35-bit muxes of
  `kanji`, `kanji12`, `opl4` (~70 LUT each); needs patched devices and a new loader-page range.
- The firmware switch bit in the layout entry (byte 2 bit 4 of `lay`) instead of `fw_block` (0x180-0x187): -64 FF, -~16 LUT (the 64:1 mux).
- FLASH `addr` and `lo` 8 KiB aligned by contract (upstream's `lo` is 0, 0x10000 or 0x700000, `memory_upload.sv:240`): the offset add and subtract shrink from 23/27 to 10/14
  bits, ~-60 LUT.

## 4. What else in the reports matters for turn 4

- **`msx` timing +0.127 ns:** the worst paths are the host's (`cpu_mmcm`: `ult/i_cpu/r_icache.i_cache/dmem_r_reg` -> `i_tag_ram/dat_o_reg`, 12 levels, +0.127; `ult/i_cpu/i_dmem` ->
  `ai2c/park_cnt_reg`, +0.178). Ours: `mmcm_o` (the machine) +12.823 (Z80 address -> `l2/mem/collide_q`, 29 levels), `l2/regs` / `l2/mem` only in hold (+0.052, met). Nothing of
  ours to fix; a host path near 0 can move either way with any change of placement.
- **Critical warnings:** `msx` none. `msx2` six, all inside the lever passes with `TRX_FEATURES none` (N6): `pins.xdc` names `dbg/bscan/TCK` and `jtag_tck`, which a build
  without the JTAG master does not have. If N6 goes into `core.toml`, the flat flow prints them too (expected, not a fault).
- **`msx2` errors:** only the 16 REQP-1962.
- **`msx2` fit:** without a lever it places now but will not route: 31,886 - devram's ~0.5-0.8k = ~31.1-31.4k after `opt_design` (95-96 %). N6+L3+L1: 29,356 -> ~28.6-28.9k
  (~88 %), still above the ~87 % line (28,362). That figure is Alex's.

## 5. Checks (day rule: `nice -n 20`, one at a time, no model builds)

- `sim/lint.sh`: green (both lists; the `msx2` variant elaborates with `g_vram64` without a warning; steps 1-7 with controls).
- `make_variant.py --check`: green (3.10, 3.12) after `--write` (`cores/msx2`: `msx_devram.sv`, `msx_system.sv`, `NOTICE`). `test_make_variant.py` (3.10): all green.
- `make_notice.py --check`: green after the regeneration.
- `ci/lint.sh core:msx`, `core:msx2` with python3 = 3.10 and no verilator on the PATH: green (the machine bench and the l2 bench did not run).
- `verilator --lint-only -Wall` of `msx_devram.sv` alone: the same warning classes as before (PROCASSINIT on initialised registers, the unused `nv_addr[11:6]`, `sram_wr[0]`,
  `dev_we`, `init_x`), `mk_p` in the place of `fl_map`.
- Not run: `sim/nv` (needed, section 2), `sim/fdc`, `sim/l2`, `sim/machine`, `ci/lint.sh tree`.

## 6. What turn 4 should show

- `msx2`: no REQP-1962 in `vivado.log`; the placer runs (then fails on density unless a lever is on); the block RAM map lists `vram_lo0/1`, `vram_hi0/1` as `32 K x 8`, 8 RAMB36 each.
- Both: `msx_devram` in `utilization_hier_synth.rpt` about 450-700 LUT (from 1,213), ~474 FF (from 698), 24 LUTRAM (16 for FLMAP as RAM32X1D, 8 for the FLASH copy) where it was 0.
- `msx`: routed again, ~25.8-26.0k LUT; WNS decided by the host's `cpu_mmcm` paths.

## Paths

`cores/msx/rtl/patched/msx_system.sv` (+ `.diff`), `cores/msx/rtl/own/msx_devram.sv`, `cores/msx/app/data/NOTICE`, `cores/msx2/` (generated), `docs/specs/msx.md` (progress line).
Measurement copies (not committed): `/private/tmp/claude-501/s/735930973863/scratchpad/t4ys/`.
