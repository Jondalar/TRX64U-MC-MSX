# m1-state-v1: TMS9918 (VDP18) state port, words 0x0C0-0x0C8

Branch `m1-state`. Lint (verilator --lint-only, flags of the brief): `vdp18_core` as top with the packages first: clean. `dev_tms` as top
(fdc_package, msx_package, vdp_package, vdp18 packs, the copies): clean with `-Wno-SYMRSVDWORD` (`interrupt` port name, vendored, not mine).
Licence tag of the vdp18 copies: `modification notice, Arnim Laeuger's licence` (BSD upstream; its notice is untouched); `tms.sv`: `GPL-3.0 section 5(a)`.

## Modules (REL under `vendor/msx_mister/rtl/`, NAME in `rtl/patched/`)

| REL | NAME | Word | Covered FF |
|---|---|---|---|
| peripheral/VIDEO/VDP18/vdp18_clk_gen.sv | vdp18_clk_gen.sv | 0x0C0 | 4 |
| .../vdp18_hor_vert.sv | vdp18_hor_vert.sv | 0x0C1 | 22 |
| .../vdp18_ctrl.sv | vdp18_ctrl.sv | 0x0C2 | 6 |
| .../vdp18_cpuio.sv | vdp18_cpuio.sv | 0x0C3, 0x0C4 | 64 + 46 |
| .../vdp18_pattern.sv | vdp18_pattern.sv | 0x0C5 | 42 |
| .../vdp18_sprite.sv | vdp18_sprite.sv | 0x0C6, 0x0C7, 0x0C8 | 64 + 64 + 37 |
| .../vdp18_core.sv | vdp18_core.sv | (passes down, ORs 6 Douts) | 0 |
| msx/devices/tms.sv | tms.sv | (passes down) | 0 |

Words 0x0C9-0x0FF unused. Total covered: **349 FF**; extra LUT guess ~350 (one mux input per bit, mostly absorbed in the enable) + ~9 x 22 for the
word compares/Dout muxes: **~550 LUT**.

Async-reset blocks (clk_gen, ctrl, cpuio, pattern, sprite, ctrl): the act branch sits **after** `if (reset_i)` (`if (reset_i) ... else if (act) ... else <original>`),
since an async reset must be the first branch. Equal to section 3 only because the integrator masks `reset` with `~act` (**the VDP's reset is `cpu_bus.reset`,
`reset_n_i(~cpu_bus.reset)`: the mask must reach that signal**). On act the write does not wait for `clk_en_*`. `hor_vert` has a sync reset: act is first.

## Bit maps

| Word | Bits | Register |
|---|---|---|
| 0x0C0 | 3:0 | clk_gen `cnt_q` |
| 0x0C1 | 8:0 | hor_vert `cnt_hor_q` |
| | 17:9 | `cnt_vert_q` |
| | 18 / 19 / 20 / 21 | `hsync_n_o` / `vsync_n_o` / `hblank_q` / `vblank_q` |
| 0x0C2 | 0 / 1 / 2 / 3 | ctrl `vert_active_q` / `window_v_q` / `sprite_active_q` / `sprite_line_act_q` |
| | 4 / 5 | `hor_active_q` / `window_h_q` |
| 0x0C3 | 8i+7:8i | cpuio `ctrl_reg_q[i]`, i = 0..7 (VDP registers R0-R7) |
| 0x0C4 | 3:0 | `state_q` (enum, 9 values) |
| | 11:4 | `buffer_q` |
| | 25:12 | `addr_q` |
| | 26 / 27 / 28 / 29 | `rdvram_sched_q` / `rdvram_q` / `wrvram_sched_q` / `wrvram_q` |
| | 37:30 | `tmp_q` |
| | 38 / 39 | `sprite_coll_q` / `sprite_5th_q` |
| | 44:40 | `sprite_5th_num_q` |
| | 45 | `int_n_q` |
| 0x0C5 | 9:0 | pattern `pat_cnt_q` |
| | 17:10 / 25:18 / 33:26 / 41:34 | `pat_name_q` / `pat_tmp_q` / `pat_shift_q` / `pat_col_q` |
| 0x0C6 | 8i+7:8i | sprite `sprite_xpos_q[i]` (i = 0..3) |
| | 32+4i+3:32+4i | `sprite_cols_q[i]` |
| | 48+i | `sprite_ec_q[i]` |
| | 52+i | `sprite_xtog_q[i]` |
| | 58:56 | `sprite_idx_q` |
| | 63:59 | `sprite_num_q` |
| 0x0C7 | 16i+15:16i | `sprite_pats_q[i]` |
| 0x0C8 | 5i+4:5i | `sprite_numbers_q[i]` (i = 0..3) |
| | 24:20 | `stat_num_q` |
| | 32:25 | `sprite_name_q` |
| | 36:33 | `sprite_line_q` |

## RAMs
None (VRAM is `msx_vram`, coder S's; the VDP18 has no RAM of its own, no block RAM).

## Not covered
| What | Why |
|---|---|
| col_mux `rgb_r/g/b_o` (24), `blank_n_o`, `hblank_n_o`, `vblank_n_o` | output pipe, refilled from covered state at the first `clk_en_5m37` (one pixel); no copy made, **no patched copy of `vdp18_col_mux.sv`**, no port |
| `vdp18_addr_mux.sv` | combinational, no state, no copy |
| `video_idle.sv` (`h`,`v`,`pal`,`hs_q`,`vs_q`,`lines`: 30 FF) | picture-side fallback sync only while no VDP is live; it never feeds the machine; `pal` re-learns after one VDP frame. No copy, no port |
| `vdp18_pack-p.sv`, `vdp18_col_pack-p.sv` | packages |

## Hunks for the parents I may not edit
`devices.sv` (instance at vendored line 328, `dev_tms tms (`): add after the `.border(...)` port, as the last ports:
```
        .SaveStateBus_Din  (SaveStateBus_Din),
        .SaveStateBus_Adr  (SaveStateBus_Adr),
        .SaveStateBus_wren (SaveStateBus_wren),
        .SaveStateBus_act  (SaveStateBus_act),
        .SaveStateBus_Dout (ss_dout_tms)
```
and `SaveStateBus_Dout` of `devices` = `... | ss_dout_tms` (64 bit wire, 0 on the msx2 bitstream if `dev_tms` is not instantiated there). `dev_tms` does not mask
`Dout` with `io_device[0].enable`: the VDP18 runs in both device slots' absence too (reset/idle); the app writes/reads the words in every bitstream that has the module.
`msx.sv`: nothing for the VDP18 beyond the generic fan-out.

## Open points
- The mask `reset & ~act` must reach `cpu_bus.reset` (the VDP's only reset); same for the other modules.
- `vert_inc_o`, `clk_en_acc_o`, `access_type_o` are combinational from covered state; no flip-flops left out of the VDP18 timing.
- No bench run (day mode). Restore control for S14: write R0-R7, addr, a sprite set, read back all 9 words, run 1 frame, compare the picture with an unsaved twin.
