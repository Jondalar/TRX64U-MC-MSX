# Integrator, turn 3: block 11 out, lever passes for msx2 (branch `m1`, 2026-12-18)

Alex decided 2026-12-18 (Q-P14): savestates are out of both cores. The state ports measured +6,948 LUT (`msx`) and +9,206 (`msx2`) in turn 2 (`integrator-turn2.md` 2); neither
bitstream fits with them. The specs say so since `453b81c` on main (merged here). Milestone 1 is blocks 1-10.

## 1. What was reverted

`git revert` of `2ca5a57` (block 11 integration) and of the merge `a58053e` (`m1-state`, `-m 1`), in one commit (`a8a9e7b`); no rewrite, no force push. `f48ede5` holds the rest
of this turn (the faces, `build.tcl`, `make_variant.py`), `9e5d4f6` merges main (`453b81c`, the P14 decision in the specs). The state work stays in the history:
`f1114f8` (head of `m1-state`), `docs/specs/msx-savestate.md` and `docs/handover/m1-state*.md` as of `a58053e`.

The design is now the one of `24ad2f8` (the pre-state baseline: 27,888 LUT `msx` / 32,274 `msx2` after synthesis, `integrator-turn2.md` 2) plus what follows. `git diff 24ad2f8 m1` shows exactly this:

| Kept / changed | Why |
|---|---|
| `make_variant.py` `toml_load` | turn 2's path fix (the repository's `tools/`, beside the script), and new: on Python < 3.11 it reads TOML with the pinned SDK's subset reader (`.sdk/trx64-sdk-<sdk_version>/tools/descrec.py`), then `trx64cfg`. `trx64cfg` reads no `[[array.of.tables]]`, so `test_make_variant.py` died in T2 on `desc.toml` under the CI's 3.10 (also at `0891736`: turn 2's "passes under 3.10" was wrong). The subset reader gives the same data as `tomllib` for every TOML of both cores (compared) |
| `test_vendor.cc` | turn 2: the generator test's output is no longer discarded; turn 1 (`2ca5a57`): `apply_diff` takes `\ No newline at end of file` (a correct reading of `diff -u`, no state in it) |
| `layer2_msx.v` comment above `msx_top` | `26e2f1b`'s cleanup, without "the state bus (block 11)"; it now names the two inputs tied 0 (`osd_status`, `tape_adc`) instead of "no port tied" |
| `trx64.toml` `cores = ["msx", "msx2"]` | push config of `2ca5a57`: the pipeline builds both bitstreams |
| `rtl/FROM` | `2ca5a57`: `msx_dots.v`, `msx_pixw.v` are gone from `rtl/` |
| `rtl/patched/msx_system.sv.orig` deleted | a leftover of block 7's `patch -F3` (since `a220fa2`), named by nothing |
| `cores/msx2/` | regenerated (163 files) |
| `build.tcl` | see 3 |
| `docs/handover/integrator-turn1.md`, `-turn2.md`, `integrator-plan.md` | history; the plan marks block 11 out |

Removed beyond the two reverted commits (they predate `m1-state`): the state ports of R4a's and R4b's faces. `rtl/own/msx_wdface.sv` (words 0x300-0x302) and `rtl/own/msx_tcface.sv`
(0x340-0x349, 0x37F) lose the five `SaveStateBus_*` ports, the word writes and the read mux; every `if (act) ... else <logic>` is now `<logic>` (in `24ad2f8` the ports were tied
in `rtl/patched/fdc.sv`: `act` 0, `wren` 0, so the function is the same as before; Vivado had swept them). `fdc.sv` (+ `.diff`, regenerated with `diff -u`), the benches
`sim/fdc/tb_fdc.sv`, `sim/fdc/tc/tb_tc.sv` and a comment in `msx_devram.sv` follow.

`grep` over the tree (outside `vendor/`) for `ss_`, `SaveState`, `savestate`, `save state`, `state port`, `state bus`, `state word`, `state mode`, `cpu_bnd`, `msx_state`, every remaining hit:
- `rtl/patched/tv80.sv`, `tv80_reg.sv` (+ `.diff` context), `msx_cpu.sv`: upstream's text about TV80's REG / DIRSet / DIR ports, which `msx_cpu.sv` uses for the Z80 / R800 register transfer. Vendored function, not ours.
- `blocks/host/top.v`, `blocks/common/*.v`, `docs/upstream/multicore/core-app-guide.md`: the host's own C64 state bus. Upstream.
- `docs/specs/*`, `docs/reviews/*`, `docs/handover/m1-r2.md`, `m1-r4a.md`, `m1-r4b.md`, `r4b-2026-12-18.md`, `integrator-plan.md`, `integrator-turn1.md`, `-turn2.md`: the record (the specs are the Doku agent's, P14 recorded there).
- `app/gateware.toml`, the register map: no `state` / `vram` range any more (`gateware.toml` is the `24ad2f8` one); `[[block.property.state]]` there is a register's reset value.

## 2. `msx_vram`: dropped

It came with `m1-state` (`5e41796`) and exists for the state bus: its port B (`cpu_clk`, `addr_b[16]` plane select) is the state VRAM port, nothing else uses it. N7 (16 KiB in `msx`,
128 KiB in `msx2`) is older: `24ad2f8` has it in `rtl/patched/msx_system.sv` (`spram #(.addr_width(MSX::VRAM_AW))` `vram_lo`, `vram_hi` only when `VRAM_AW == 16`; `MSX_V_VRAM16` in the
`msx` defines), and that is back. `sim/lint.sh`'s exception for `msx_ram.sv` is gone with it (`spram` is reached again).

REQP-1962 (turn 1) was a cascade of a true dual port with two clocks: port B, with its plane gating, reached the RAMB36 pair's ADDR15 differently from port A. `spram` has one port
(`msx_ram.sv`: one write port, the address registered, the read behind it). MultiCore's prior art names the same cause, the second port (`docs/specs/done/T113-c128-core.md:401`,
`cores/c128/c64_mem_c128.v:100`: "fails ... once the second port ties bit 15"), and builds single-port 64K arrays as they are (`cores/snes/trx/snes_core.v:204`, `aram [0:65535]`).
Not proven for this design until a run places it: the placer's DRC reports REQP-1962 beside UTLZ-1, so the run below answers it even if `msx2` does not fit.

## 3. `build.tcl` (both cores, generated into `cores/msx2`)

- The pre-state passes and `measure/prestate/` are gone. `msx_passes` (item 5: `none`, `rebuilt`) stays, 0.
- New item 6, `msx_levers` = `{msx2}`: after the flat flow, `lever_base` (the flat flow's `opt.dcp`, LUT after `opt_design`), then four passes, each synthesis plus the flat flow's
  two `opt_design` calls, LUT after `opt_design` on the `=== PASS` line (`msx_pass` takes `feat` and `opt`):

| Pass | Lever | Switch in the code |
|---|---|---|
| `lever_n6` | N6 JTAG debug master off | `TRX_FEATURES none` (`tools/build_core.tcl`: `jtag` absent -> `NO_JTAG_DBG`; the core's features are `jtag` only, so nothing else changes) |
| `lever_l3` | L3 no Ethernet | define `NO_NET` (`blocks/host/top.v:126`, `780`, `1260`) |
| `lever_l1` | L1 one SCC | define `MSX_V_SCC1` (`rtl/msx_package.sv`: `N_SCC = 1`; `scc.sv:56` instantiates `i < N_SCC`) |
| `lever_n6_l3_l1` | all three | `none` + `NO_NET MSX_V_SCC1` |

  All three switches existed; nothing was added to the RTL. `core.toml`, the flat flow and the bitstream stay without levers (Alex's open decision, msx-architecture 6.5.2).
- The flat flow's post-route hierarchy (item 4) is taken right after the flat flow now: the passes close its design.
- Checked with a mock of the Vivado commands (`tclsh`, flat flow failing and passing): the passes run, the environment comes back, the files are written.

## 4. The run

The push of this branch (the commit that adds this file, merged with main) starts the pipeline; its id is in the integrator's report (`gh run list -R Jondalar/TRX64U-MC-MSX --branch m1 -L 1`;
a file cannot name the run its own push starts). What to read:
- `msx`: does it place and route now (27,888 synth; turn 1's ratio puts it near 26.6k after `opt_design`, 82 %)? `utilization.rpt` (post-route, depth 4 hierarchy), `timing.rpt` WNS, `route_status.rpt`; on failure the `vivado.log` lines of place/route.
- `msx2`: `UTLZ-1` and its LUT figure, and whether `REQP-1962` is in `vivado.log` (section 2).
- `msx2` levers: `grep '=== PASS lever_' vivado.log` (bitlog `bitlog-msx2-*`), `utilization_pass_lever_*.rpt` where the bitlog carries them. The figure for Alex: LUT after `opt_design` of each against `lever_base` and against 32,600 (and the ~87 % routing line).
- Lanes: `Lint (core:msx)` must be green now (section 1, `make_variant.py`).

## 5. Checks before the push (day rule: `nice -n 20`, one at a time, no model builds)

All on the tree of `f48ede5` (the merge after it changes only `docs/specs/`):
- `sim/lint.sh` (both lists, steps 1-7 with controls): green.
- `make_variant.py --check`: green under 3.10 and 3.12. `test_make_variant.py`: all green (35 checks) under 3.10 and 3.12.
- `ci/lint.sh core:msx` and `core:msx2` with python3 = 3.10 and without verilator on the PATH: green (core.toml, layer2 ports, stage, desc.toml and TOML A/B against SDK 0.6.6, the host
  tests including `test_vendor.cc` with its S1.8 generator checks). The l2 bench and the machine bench (Verilator model builds) did not run: day rule.
- Not run: `ci/lint.sh tree` (nothing of its inputs changed since the last green lane), every bench.
