# Integrator, push 1: what the first full build says (run 50331129895, branch `m1`, head 2ca5a57+1, 2026-12-18)

Both bitstreams failed **before place**; there is no routed design, so no WNS, no route status, no timing report. What exists: the synthesis reports (`utilization_synth.rpt`,
`utilization_hier_synth.rpt`, depth 8) and `vivado.log` in the pre-releases `bitlog-msx-a52fdb016f89d052-1797609328` and `bitlog-msx2-d632fb0106d2d483-1797609329`. Nothing was pushed after the run.
Lanes: `Lint (tree)` green, `Lint (core:msx2)` green, `Lint (core:msx)` red (3), builder `msx` red (1), builder `msx2` red (2).

## 1. Figures (synthesis, `report_utilization -hierarchical`; device xc7a50t: 32,600 LUT, 75 block RAM tiles, 120 DSP)

| | `msx` | `msx2` |
|---|---|---|
| Total LUT (synth) | 34,836 (107 %) | 41,517 (127 %) |
| after `opt_design`, at the placer | 33,294 (error UTLZ-1: 32,600 sites) | not reached |
| FF | 30,812 | 34,222 |
| RAMB36 / RAMB18 (tiles) | 27 / 18 (36) | 55 / 23 (66.5) |
| DSP | 18 | 42 |
| WNS | none (no place) | none (no place) |
| `layer2` (the core) | 21,054 LUT | 27,782 LUT |
| host (top minus `l2`) | 13,782 | 13,735 |

Before the integration the flat core was 13.2-13.5k LUT in total (`bit-msx-0151bda02db5a475`: `l2` 984, the machine was swept because its ports were tied): these are the first numbers of the real machine.

`layer2` by hierarchy (LUT / FF):

| Instance | `msx` | `msx2` | File, owner |
|---|---|---|---|
| `machine` (`msx_top`) | 13,805 / 8,448 | 18,790 / 11,267 | |
| - `MSX` (`msx.sv` copy) | 9,861 | 14,557 | |
| - - `devices` | 5,543 | 9,950 | `rtl/patched/devices.sv` + the device copies |
| - - `cpu` (`msx_cpu`, TV80) | 3,134 | 3,434 | `rtl/patched/msx_cpu.sv`, `tv80*.sv` (S: state; WP5 N1/N2) |
| - - `msx_slots` | 1,183 | 1,172 | `rtl/patched/msx_slots.sv`, mappers (S/m1) |
| - `msx_loader` | 1,388 | 1,659 | `rtl/own/msx_loader.sv` (R1) |
| - `msx_devram` | 1,178 | 1,206 | `rtl/own/msx_devram.sv` (R2) |
| - `flash` | 889 | 889 | `rtl/patched/flash.sv` (S/m1: 473 covered FF) |
| - `tape` | 283 | 283 | `rtl/patched/tape.sv` (S/d1) |
| - `msx_vram` | 14 LUT, 4 RAMB36 | 8 LUT, 32 RAMB36 | `rtl/own/msx_vram.sv` |
| `clk_i` (`msx_clk`) | **3,219** / 396 | **4,296** / 441 | `rtl/msx_clk.v` (integrator) |
| `mem` (`msx_mem`) | 798 | 798 | M |
| `state` (`msx_state`) | 688 / 171 | 786 / 669 | `rtl/own/msx_state.sv` (S) |
| `sb` (`msx_secbuf`) | 485 | 494 | R4a |
| `fbw` | 419 | 421 | V |
| `regs` (`msx_regs`) | 392 | 1,005 | integrator |
| `jrd` | 375 | 317 | `rtl/msx_jrd.v` |
| `ddr`, `avl`, `aud`, `inp` | 286, 159, 205, 147 | same | |

## 2. Causes, each with file and owner

1. **`msx` does not fit: 33,294 LUT after `opt_design` against 32,600** (`vivado.log` line 4203, `DRC UTLZ-1`, then `place_design` failed). Over by 694 (2.1 %). Where it can come from, by the table: the CPU (3,134), `devices` (5,543),
   `msx_loader` (1,388), `msx_devram` (1,178), `flash` (889: a flash controller the MSX1 machine list barely uses), and `msx_clk` below. Owner: integrator for the decision, the block owners for the cuts. No cut was made in this session.
2. **`msx_clk` is 3,219 / 4,296 LUT; before the merge it was 109-132.** Its source has about 100 LUT of logic (counters, two toggles, the 128-bit status mask); the 3.1-4.2k are not in its code. Not explained. Hypotheses to test, in this order:
   (a) the `step_p` / `ss_act_m` terms added by block 11 (`rtl/msx_clk.v`, new in this push) make Vivado attribute logic of the machine that depends on `ss_act_m` (`reset`, `hard_reset`, `sram_init`, `ram_cs` masks in `msx.sv`, `msx_system.sv`) to the cell that drives it;
   (b) the 128-bit `status` (= `sw_m & ~FORCE0`) fanned into `user_config`/`msx_loader` and absorbed there. Check: the post-opt hierarchy report (needs a run that gets past place), or one OOC run of `msx_clk` alone. Owner: integrator (`rtl/msx_clk.v`).
3. **`msx2` DRC `REQP-1962` (8 + 4 cells, `vivado.log` lines 4316-4327): `l2/machine/msx_system/vram/lo_reg_*` and `g_hi.hi_reg_*` are cascaded RAMB36E1 pairs whose `ADDRARDADDR[15]` is not tied like the lower cell's.** The 64K x 8 planes of `msx_vram` (true dual port,
   port A `msx_clk` 16 bit address, port B `cpu_clk` 17 bit address with a plane select) infer the cascade, and the two ports' address bit 15 differ in how they reach the pair. Fix candidates (not done): build each plane from four 16K x 8 banks selected by `addr[15:14]`
   (no cascade); or give port B the same address width path as port A. Owner: `rtl/own/msx_vram.sv` (integrator, from S's file). The 41,517 LUT total is also over the device: see 4.
4. **`msx2` is 41,517 LUT (127 %).** Even with the cascade fixed it needs 8.9k LUT less. `devices` 9,950 (V99, TC face, RTC, S1985, Matsushita, Kanji12 are in and carry state ports), `msx_cpu` 3,434, `msx_loader` 1,659, `msx_devram` 1,206, `msx_regs` 1,005
   (it was 392 in `msx`: the same file; Vivado's attribution of the `VARIANT` constant and the wider forwarded bus read mux differs: not understood). This is the figure Q-P14 said to bring back to Alex: **the state ports and the whole MSX2/2+ machine do not fit as built; MSX1 is 2.1 % over.**
5. **State ports' share of the LUT: not separable from this run.** There is no baseline with the ports off; `msx_state` itself is 688 / 786 LUT. The S coders' estimate was 7-9k (rough); `devices` + `cpu` + `msx_slots` + `flash` + `tape` + `msx_clk` carry it. To measure it: the next run of `msx` with
   `SaveStateBus_act`/`Adr` tied to constants in `layer2_msx.v` (the Dout cones then fold away) beside the normal one, or an OOC pair of `msx_top`. Not guessed here.
6. **CI `Lint (core:msx)` red: `test_vendor` line 377, `test_make_variant.py` dies in T2 (`FileNotFoundError: .../t2/cores/msx2/layer2_msx2.v`).** The test's `--write` into its temporary root fails in the CI container (`python3` there is not the one on the Mac; `git version 2.34.1`, Ubuntu image)
   and passes locally (`all green`); `test_vendor.cc` sends the test's stdout to `/dev/null`, so the reason of the failed `--write` is not in the log. Next step: drop `> /dev/null` in `test_vendor.cc` line 377 so the next run shows it. Owner: integrator (`app/tests/test_vendor.cc`, `app/tools/test_make_variant.py`).
   (`make_variant.py --check` right before it passes in CI: the generator itself works there.)

## 3. What the push did and did not prove

- Proven by the builder: `msx` and `msx2` elaborate, synthesize and write a hierarchy in Vivado 2024.1 (no elaboration or synthesis error; the CDC/XDC were not reached). The state bus, the `ss` forwarded bus, `msx_state`, the stubs' ports and `cores/msx2/` are all accepted by Vivado.
- Not proven: timing (the gate path, `step_p` into the BUFGCE CE, the cache path), route, DRC after place, methodology, CDC, power. The next run has to carry the fixes of 1, 3 and 6 and decide 4 with Alex.
- Per-core local checks before the push (all green): `sim/lint.sh` (both lists), yosys implicit-net check of the 27 plain-Verilog files, `make_notice.py --check`, `test_vendor.cc`, `ci/lint.sh tree`, `layer2_ports.py check msx msx2`, `descrec.py drivers` on `gateware.toml`.
