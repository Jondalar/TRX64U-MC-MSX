# Integrator, push 2: where the LUTs are (run 50341373962, branch `m1`, head 348c7e7, 2026-12-18)

Both bitstreams red again, as the flat flow must be (no place): `msx` DRC UTLZ-1 (33,294 LUT after `opt_design` > 32,600), `msx2` UTLZ-1 (39,927). The passes of `build.tcl` item 5 ran after the flat flow
(`msx_passes` was 1, now 0) and wrote `utilization_pass_*.rpt` into the bitlogs `bitlog-msx-c0c58b206232a4b8-1797612630`, `bitlog-msx2-ee41df368bb93ea7-1797612631`.

## 3 (the faults)
- **REQP-1962 is gone**: `msx2` reaches UTLZ-1 and the log holds no REQP-1962 (`msx_vram` planes are two 32K banks, `rtl/own/msx_vram.sv`; RAMB36 55 / RAMB18 23 as before).
- **`Lint (core:msx)` was red twice, one cause: Python 3.10 in the CI image.** `make_variant.py toml_load` falls back to `trx64cfg` (no `tomllib` < 3.11) via a path relative to the *root it is given* (`cores/msx/../../tools`): a test's temporary root has no `tools/`
  (the test log, now visible because `test_vendor.cc` no longer discards it: `ModuleNotFoundError: No module named 'trx64cfg'`). Fix: the path is relative to the script (`.../cores/msx/app/tools/../../../../tools`). My first fix was one level short and turned `--check` red too (run log line 376); both now pass under python3.10 (`make_variant.py --check`, `test_make_variant.py`: 0 FAIL).

## 1. Why `clk_i` is 3,219 LUT (msx) / 4,296 (msx2) and `regs` 392 / 1,005
Not a fault of `msx_clk.v` and not a wide bus mis-wired: **Vivado's `rebuilt` hierarchy attributes logic of the machine to it.**
- `none` pass (`-flatten_hierarchy none`, `utilization_pass_none.rpt`): `clk_i` **129** LUT (msx) / 129 (msx2), `regs` 454 / 468. The same file, own LUT 129 (yosys, alone: ~110).
- `rebuilt` pass (the flat flow's own synthesis, 34,836 / 41,480; `utilization_pass_rebuilt.rpt`) lists the 3,467 LUT cells under `l2/clk_i` by name (msx2: 4,625):
  - **2,268 (msx2: 2,951) are `q_r[n]_i_k`**: the OR tree of the state bus's read data, `msx_state.sv:60` `q_r <= ss_dout | ...` with `ss_dout` the OR of every state-port module's `Dout` (64 bit). 394 of them carry the name `msx_slots/mappers_inst/`, 73 `tms/tms_i/`: their owners are the state ports of the mappers, devices, VDP. The tree ends in a register of `msx_state` (on `cpu_clk`) and starts in the machine; the cells sit in `clk_i` because the flatten-and-rebuild puts a LUT that merged cones of several modules with one of them.
  - ~1,200 more are machine logic named by their own nets: `bank_i`, `sramBank`, `out_mul` (55+35), `reg_freq`, `wc_i` (SCC/PSG/OPLL, mappers), `sound_mix/...`, `SCC_INSTANCES...`. Their owners are `devices`, `msx_slots`.
  - Of `regs` (msx2: 945): `g_iomem.io_memory[memory]`, `g_sram.lookup_SRAM[addr]`, `g_dev.g_copy.io_device[param/port/mask]`, `vadr`: the machine's I/O and device tables (`msx_loader` side), not the register block.
- Check by the same numbers: `rebuilt` -> `none`: machine 13,805 -> 20,074, `devices` 5,543 -> 9,288, `msx_slots` 1,183 -> 4,944, `clk_i` 3,219 -> 129. The total does not move by the attribution (34,836 rebuilt; 37,404 `none` = no cross-boundary merging).
- **The status constants are not the cause**: `status` bits drive `msx_config` (slot types, options), real by design (architecture I11, cartridge types accepted); no trim relied on a constant `status`.
So: the 3.2k/4.3k "clk_i" LUT are the machine's, mostly the state read-back tree. Cut the machine, not `msx_clk`.

## 2. The state ports' share (synthesis, whole design; pre-state = `m1` at 24ad2f8, `measure/prestate/`, same flat flow, pass in the msx job)
| LUT / FF | with state ports (now) | pre-state | share |
|---|---|---|---|
| `msx` rebuilt (the flow's synthesis) | 34,836 / 30,812 | 27,888 / 29,174 | **+6,948 LUT (+25 %), +1,638 FF** |
| `msx` none | 37,404 | 28,826 | +8,578 |
| `msx2` rebuilt | 41,480 / 34,191 | 32,274 / 32,108 | **+9,206 LUT (+29 %), +2,083 FF** |
| `msx2` none | 43,407 | 33,030 | +10,377 |
Per module (`none`, msx; msx2 in brackets): `devices` 9,288 vs 4,571 (15,152 vs 8,681), `msx_slots` 4,944 vs 2,572 (4,944 vs 2,571), `flash` 1,344 vs 858, `cpu` 2,089 vs 1,771, `msx_state` 107, `clk_i`/`regs`/`mem` unchanged. The ports are the read data trees and the per-register state muxes of devices and slots, not the CPU.
Budget (87 % routed, ~28.4k): `msx` pre-state 27,888 fits, the state ports take it to 34,836 (-6.4k to find); `msx2` pre-state 32,274 was already 3.9k over, now 41,480 (-13.1k).
This is the figure Q-P14 told to bring to Alex; the lever is the state-port read side (the OR tree, one mux per word), not the machines' functions.

## Not done / open
- The per-module `rebuilt`/`none` tables above are read from the pass reports (all of them are in the bitlogs); no place, no timing yet.
- `msx_passes` is 0 again; `measure/prestate/` stays (make.py regenerates it from a commit).
