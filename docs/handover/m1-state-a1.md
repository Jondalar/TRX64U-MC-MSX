# m1-state-a1: PSG (jt49), YM2413 (IKAOPLL) and SCC state ports

Branch `m1-state`, agent a1 (sub-coder of S). Words 0x040-0x04C (PSG), 0x240-0x27B (OPLL, 2 instances), 0x280-0x29B and 0x2A0-0x2BB (SCC, 2 instances).
Bit = position in the 64-bit word. Rules as `docs/specs/msx-savestate.md`: act branch first (after the reset branch where the block has an async reset, as in m1-state-v1), `Dout` combinational, ORed upward.

## Checks run

- `verilator --lint-only -sv -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN`, tops `dev_psg`, `dev_opll`, `dev_scc` (packages `fdc_package.sv`, `msx_package.sv`, then my copies, `ps2mouse.sv` for the PSG): clean. Run alone, not under `msx_top` (the parents are not patched yet).
- Save / restore round trip (iverilog, 1 thread, `nice`, a few seconds each, **not committed**; sources in the session scratchpad `ss/a1/tb/`): a running instance A is frozen, all words read, a cold instance B (held in reset until the freeze) gets every word with `act` = 1 on single gated clock edges, `act` falls, both run on with the same inputs.
  - `IKAOPLL`: read-back 0 errors; 30000 `msx` clocks: output `o_ACC_SIGNED` 0 differing clocks, all 27 words equal afterwards. Control: leaving out the word of `timinggen`, of `reg`, of the d9reg shift registers, of the pg phase sr or the eg sr turns the output wrong for the whole run.
  - `jt49_bus` (whole PSG without `dev_psg`): read-back 0, words equal after 60000 clocks, `sound`/`dout` differ for 38 clocks after the release (uncovered mixer pipeline refilling), then equal. Controls: leaving out words +1, +3, +4, +6, +12 gives a wrong sound for the rest of the run.
  - `scc_wave` (test copy with the declare-after-use and `'{}` lines of the vendored file rewritten for iverilog): read-back 0, words equal after 80000 clocks, 7 differing output clocks after the release, 160 CPU reads of the wave RAM equal.
  - Not tested: the `dev_*` wrappers (their words are the register groups listed under each module).

## Requirements on the parent (coder S)

1. **`SaveStateBus_Adr` must read 0x3FF (no module) whenever the machine runs** (`msx_state` forces it unless held). The SCC wave RAM (and only that RAM) reads and writes through port A's row address muxed with the state index; a state address left in 0x288-0x29B / 0x2A8-0x2BB while the machine runs would move the SCC's RAM port. The same holds for any LUT RAM of the other coders.
2. `reset`, `hard_reset`, `sram_init` of the machine masked with `~act` (as the spec says): `cpu_bus.reset` reaches `psg.sv`, `opll.sv`, `scc.sv` and all `jt49` / `IKAOPLL` / `scc_wave` resets; an async reset (`jt49*`) is in sensitivity list and would clear the state otherwise.
3. The `IKAOPLL` copies cover **one configuration only**: `FULLY_SYNCHRONOUS = 1, FAST_RESET = 1, USE_PIPELINED_MULTIPLIER = 1` (what `dev_opll` instantiates). Any other value instantiates a module that does not exist (elaboration error `IKAOPLL_state_port_covers_..._only`), so the dead arms of the generate blocks are untouched.
4. Only PSG instance 0 and OPLL / SCC instances 0, 1 have words; `dev_psg` stops elaboration (`$error`) for `N_PSG > 1`, `dev_opll` for `N_OPLL > 2`.

## Hunks for the parents (not edited by me)

`devices.sv` (`msx/devices.sv` of the vendored tree, your copy): add three wires, the five ports on the three instances, and OR the Dout (`SaveStateBus_*` are `devices`' own new ports):

```
wire [63:0] ss_dout_opll, ss_dout_scc, ss_dout_psg;      // next to opll_sound / scc_sound / psg_sound

dev_opll opll ( ... , .sound(opll_sound),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_opll) );
dev_scc scc ( ... , .data(scc_data),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_scc) );
dev_psg dev_psg ( ... , .kana_led(kana_led),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_psg) );
// into the OR of devices' SaveStateBus_Dout:   ... | ss_dout_opll | ss_dout_scc | ss_dout_psg
```
(The ports go after the instance's existing last port.) `msx.sv` only passes `devices`' Dout up.
`sound_mix.sv`: no state (gains and the two mix stages are registered from the OSD and the machine's sound outputs; the first sample after a restore is the mixer refilling). No copy, no port.
`core.toml` `rtl`: replace `vendor/.../msx/devices/{psg,opll,scc}.sv`, `.../peripheral/SOUND/scc_wave.sv`, `.../jt49/hdl/{jt49,jt49_bus,jt49_cen,jt49_div,jt49_eg,jt49_noise}.v`, `.../ikaopll/src/IKAOPLL.v` and `IKAOPLL_modules/IKAOPLL_{dac,eg,lfo,pg,primitives,reg,timinggen}.v` by `rtl/patched/<same basename>` (`IKAOPLL_op.v` and `jt49_exp.v` already are). `rtl/patched/IKAOPLL_op.v` was extended (its first line now carries `WP19`).
`jt49/hdl/filter/*` are not in the list (nothing instantiates them): no port. `jt49_exp.v`: no state (a ROM with a registered output refilled from `log`): unchanged.
All three exist in **both** bitstreams: PSG (every MSX), SCC (cartridge devices of decision 1), OPLL (`N_OPLL` = 1 in each split bitstream per 9.4; `N_OPLL = 2` of `msx_package.sv` as built today makes the second instance's words 0x260-0x27B appear in the bus ID).

## PSG, words 0x040-0x04C (instance 0)

| Word | Module | Content |
|---|---|---|
| 0x040 | `dev_psg` (psg.sv) | 3:0 `reg_sel` |
| 0x041 | `jt49_bus` | 7:0 `din_latch`, 11:8 `addr`, 12 `addr_ok`, 13 `wr_n`, 14 `cs_n` |
| 0x042 | `jt49` | 3:0 `acc_st`, 4 `last_write`, 5 `eg_restart` |
| 0x043 | `jt49` | `regarray[0..7]`, byte k at 8k+7:8k |
| 0x044 | `jt49` | `regarray[8..15]`, byte k at 8k+7:8k |
| 0x045 | `jt49_cen` | 9:0 `cencnt`, 10 `cen16`, 11 `cen256` |
| 0x046 / 0x047 / 0x048 | `jt49_div` u_chA / B / C | 11:0 `count`, 12 `div` |
| 0x049 | `jt49_div` u_envdiv | 15:0 `count`, 16 `div` |
| 0x04A | `jt49_div` (noise) | 4:0 `count`, 5 `div` |
| 0x04B | `jt49_noise` | 16:0 `poly17`, 17 `last_en` |
| 0x04C | `jt49_eg` | 4:0 `gain`, 5 `inv`, 6 `stop`, 7 `rst_clr`, 8 `rst_latch`, 9 `last_step`, 14:10 `env` |

Not covered (jt49): `dout`, `Amix/Bmix/Cmix`, `logA/B/C`, `log`, `acc`, `A/B/C`, `sound` (mixer pipeline, refilled within one 4-step `acc_st` pass), `noise` (refilled at the next `cen16`), `jt49_exp.dout`. `ps2mouse` (in `psg.sv`) is not mine (its own copy exists; its state is the owner's).
Covered FF: 15 + 134 + 12 + 62 + 18 + 15 + 4 = **260**. Extra LUT guess: ~280 (mux per FF, word compares, Dout OR).
Async resets (`jt49*` blocks with `negedge rst_n`): the act branch sits after the reset branch; equal to the spec only because the integrator masks `reset`.

## YM2413 (IKAOPLL), 27 words from B (B = 0x240 + 32 i), +27 = `dev_opll`

| Word | Module |
|---|---|
| B+0 | `IKAOPLL_timinggen` |
| B+1..B+3 | `IKAOPLL_reg` registers (bit 0..157 of its flat map), its two `rw_synchronizer` (bits 152..157 inside B+3) |
| B+3..B+6 | the seven `d9reg` shift registers (flat bit 158..355 from B+1) |
| B+7 | `IKAOPLL_lfo` |
| B+8..B+10 | `IKAOPLL_pg` registers; B+10..B+14 the phase shift register (flat bit 151..435 from B+8) |
| B+15..B+17 | `IKAOPLL_eg` registers; the two shift registers flat bit 135..289 from B+15 (to B+19) |
| B+20 | `IKAOPLL_op` registers; the two feedback shift registers flat bit 60..275 from B+20 (to B+24) |
| B+25 | `IKAOPLL_dac` registers; the percussion shift register flat bit 54..98 from B+25 (to B+26) |
| B+27 | `dev_opll` instance i: 0 `pend`, 1 `a0_q`, 9:2 `d_q`, 19:10 `busy`, 23:20 `strobe`, 24 `opll_enabled[i]` |

Shift registers (`IKAOPLL_sr`): flat bit f = start + stage * WIDTH + bit; word = first word + f / 64, bit f % 64; stage 0 = the input stage (`sr[0]`). Shared words are filled from several modules at other bits; the Dout is ORed.

| sr instance | WIDTH x LENGTH | first word | start bit | covers |
|---|---|---|---|---|
| reg `u_fnum_lsbs` | 8 x 9 | B+1 | 158 | `FNUM[7:0]` of the nine channels (9 stages) |
| reg `u_fnum_msb` | 1 x 9 | B+1 | 230 | FNUM[8] |
| reg `u_block` | 3 x 9 | B+1 | 239 | BLOCK |
| reg `u_kon` | 1 x 9 | B+1 | 266 | key on |
| reg `u_susen` | 1 x 9 | B+1 | 275 | sustain |
| reg `u_vol` | 4 x 9 | B+1 | 284 | volume |
| reg `u_inst` | 4 x 9 | B+1 | 320 | instrument |
| pg `u_cyc4r_cyc18r_phase_sr` | 19 x 15 | B+8 | 151 | phase accumulators |
| eg `u_cyc2r_cyc19r_envstatreg` | 2 x 18 | B+15 | 135 | envelope state |
| eg `u_cyc3r_cyc19r_attnlvreg` | 7 x 17 | B+15 | 171 | attenuation level |
| op `u_op_z_reg` | 12 x 9 | B+20 | 60 | feedback z |
| op `u_op_zz_reg` | 12 x 9 | B+20 | 168 | feedback zz |
| dac `u_percussion_sr` | 9 x 5 | B+25 | 54 | percussion sample |

Register bit maps (word = B + n):

#### IKAOPLL_timinggen (19 FF in words, 0 bit of IKAOPLL_sr)

| word | bits | register |
|---|---|---|
| B+0 | 4:0 | ic_n_internal[4:0] (FS=1 chain) |
| B+0 | 5 | ic_n_negedge |
| B+0 | 9:6 | phisr |
| B+0 | 12:10 | mcyccntr_lo |
| B+0 | 14:13 | mcyccntr_hi |
| B+0 | 16:15 | mc_d4_dly |
| B+0 | 18:17 | mc_d3_dly |

#### IKAOPLL_reg (regs; then the sr below) (155 FF in words, 198 bit of IKAOPLL_sr)

| word | bits | register |
|---|---|---|
| B+1 | 7:0 | bus data sync stage 0 |
| B+1 | 15:8 | bus data sync stage 1 |
| B+1 | 17:16 | CS_n sync chain |
| B+1 | 19:18 | WR_n sync chain |
| B+1 | 27:20 | data latch (dbus_inlatch) |
| B+1 | 35:28 | d1reg_addr |
| B+1 | 37:36 | am_reg (mod, car) |
| B+1 | 39:38 | pm_reg |
| B+1 | 41:40 | etyp_reg |
| B+1 | 43:42 | ksr_reg |
| B+1 | 47:44 | mul_reg[0] |
| B+1 | 51:48 | mul_reg[1] |
| B+1 | 53:52 | ksl_reg[0] |
| B+1 | 55:54 | ksl_reg[1] |
| B+1 | 59:56 | ar_reg[0] |
| B+1 | 63:60 | ar_reg[1] |
| B+2 | 3:0 | dr_reg[0] |
| B+2 | 7:4 | dr_reg[1] |
| B+2 | 11:8 | sl_reg[0] |
| B+2 | 15:12 | sl_reg[1] |
| B+2 | 19:16 | rr_reg[0] |
| B+2 | 23:20 | rr_reg[1] |
| B+2 | 29:24 | tl_reg |
| B+2 | 30 | dc_reg |
| B+2 | 31 | dm_reg |
| B+2 | 34:32 | fb_reg |
| B+2 | 38:35 | test_reg |
| B+2 | 44:39 | rhythm_reg |
| B+2 | 45 | altpatch_en_reg |
| B+2 | 51:46 | d9reg_addr |
| B+2 | 52 | d9reg_en |
| B+2 | 60:53 | d9reg_data |
| B+3 | 4:0 | d9reg_addrcntr |
| B+3 | 5 | d9reg_wrdata_queued_n |
| B+3 | 6 | cyc13 |
| B+3 | 11:7 | perc_proc |
| B+3 | 12 | m_nc_sel_z |
| B+3 | 13 | cust_inst_sel_z |
| B+3 | 14 | inst_latch_oe |
| B+3 | 18:15 | vol_reg_latch |
| B+3 | 22:19 | inst_reg_latch |
| B+3 | 23 | kon_z |
| B+3 | 26:24 | u_sync_addrreg inreg (own module, shares this word) |
| B+3 | 29:27 | u_sync_datareg inreg |

#### IKAOPLL_lfo (30 FF in words, 0 bit of IKAOPLL_sr)

| word | bits | register |
|---|---|---|
| B+7 | 5:0 | prescaler |
| B+7 | 9:6 | pm_prescaler |
| B+7 | 12:10 | pm_cntr |
| B+7 | 13 | amval_cntup |
| B+7 | 14 | cycle_d3_zzz |
| B+7 | 15 | amval_addend_co_z |
| B+7 | 16 | amval_tff |
| B+7 | 25:17 | amval_sr |
| B+7 | 29:26 | o_AMVAL (latched AM value) |

#### IKAOPLL_pg (143 FF in words, 285 bit of IKAOPLL_sr)

| word | bits | register |
|---|---|---|
| B+8 | 8:0 | cyc0r_fnum |
| B+8 | 11:9 | cyc0r_block |
| B+8 | 15:12 | cyc0r_mul |
| B+8 | 16 | cyc0r_pm |
| B+8 | 20:17 | cyc1r_mul |
| B+8 | 37:21 | cyc1r_pdelta_shifted |
| B+8 | 56:38 | cyc1r_phase_prev |
| B+9 | 18:0 | cyc2r_pdelta_multiplied[18:0] (bits 20:19 unused) |
| B+9 | 37:19 | cyc2r_phase_prev |
| B+9 | 56:38 | cyc3r_phase_current |
| B+9 | 60:57 | hh_phase_z |
| B+9 | 62:61 | tc_phase_z |
| B+10 | 22:0 | noise_lfsr |

#### IKAOPLL_eg (121 FF in words, 155 bit of IKAOPLL_sr)

| word | bits | register |
|---|---|---|
| B+15 | 1:0 | eg_prescaler |
| B+15 | 2 | eg_prescaler_d0_z |
| B+15 | 3 | envcntr_adder_co_z |
| B+15 | 21:4 | envcntr_sr |
| B+15 | 23:22 | envcntr |
| B+15 | 24 | rst_z |
| B+15 | 25 | det_one |
| B+15 | 42:26 | zb_sr |
| B+15 | 46:43 | conseczerobitcntr |
| B+15 | 47 | cyc18r_kon |
| B+15 | 48 | cyc19r_kon |
| B+15 | 49 | cyc18r_attnlv_quite |
| B+15 | 50 | cyc19r_attnlv_quite |
| B+15 | 51 | cyc18r_start_attack |
| B+15 | 52 | cyc19r_start_attack |
| B+16 | 14:0 | hh_tt_start_attack_dly |
| B+16 | 18:15 | cyc0r_egparam_muxed |
| B+16 | 22:19 | cyc0r_ksr_factor |
| B+16 | 24:23 | cyc1r_eg_prescaler |
| B+16 | 28:25 | cyc1r_egparam_saturated |
| B+16 | 32:29 | cyc1r_attenrate |
| B+16 | 33 | cyc1r_envdeltaweight_intensity |
| B+16 | 35:34 | cyc1r_ksr_factor_lo |
| B+16 | 36 | cyc1r_egparam_zero |
| B+16 | 43:37 | cyc2r_attnlv |
| B+16 | 47:44 | cyc18r_sl |
| B+16 | 51:48 | cyc19r_sl |
| B+16 | 59:52 | cyc18r_ksval_tl |
| B+16 | 60 | cyc18r_am[0] (bits 7:1 are constant 0) |
| B+17 | 6:0 | cyc19r_final_attnlv |

#### IKAOPLL_op (60 FF in words, 216 bit of IKAOPLL_sr)

| word | bits | register |
|---|---|---|
| B+20 | 0 | cyc18r_dc |
| B+20 | 1 | cyc18r_dm |
| B+20 | 4:2 | cyc18r_fb |
| B+20 | 16:5 | cyc19r_lswave_raw |
| B+20 | 17 | cyc19r_lswave_sign |
| B+20 | 18 | cyc19r_dc |
| B+20 | 19 | cyc19r_dm |
| B+20 | 29:20 | cyc20r_fpwave_mantissa |
| B+20 | 33:30 | cyc20r_fpwave_exponent |
| B+20 | 34 | cyc20r_fpwave_sign |
| B+20 | 35 | cyc20r_dc |
| B+20 | 36 | cyc20r_dm |
| B+20 | 37 | cyc20r_attnlv_max |
| B+20 | 46:38 | cyc21r_intwave |
| B+20 | 58:47 | cyc21r_modsum |
| B+20 | 59 | cyc21r_inhibit_fdbk |

#### IKAOPLL_dac (54 FF in words, 45 bit of IKAOPLL_sr)

| word | bits | register |
|---|---|---|
| B+25 | 8:0 | snddata_signmag |
| B+25 | 9 | mo_ctrl_z |
| B+25 | 10 | ro_ctrl_z |
| B+25 | 13:11 | cyc0_dly |
| B+25 | 14 | dac_acc_en |
| B+25 | 31:15 | dac_acc |
| B+25 | 47:32 | o_ACC_SIGNED (the held sample) |
| B+25 | 52:48 | dac_acc_outcyc |
| B+25 | 53 | o_ACC_SIGNED_STRB |

Not covered (IKAOPLL): the instrument ROM's registered outputs and the log-sin / exp ROM output registers (`IKAOPLL_instrom` `mem_q`, `ipsel`, `m_nc_sel_z`; `IKAOPLL_logsinrom` / `IKAOPLL_exprom` `o_DATA`: refilled from covered phase / attenuation within one half step), the test data serialiser `d0_testreg` / `d1_testreg` (drives `o_D`, which `dev_opll` leaves open), all `debug_*` registers (no reader, synthesis drops them), `cyc18r_am[7:1]` (constant 0), `timinggen.o_HH_TT_SEL` (refilled in one step), `cyc2r_pdelta_multiplied[20:19]` (unused), the other arm of each generate (FULLY_SYNCHRONOUS = 0, FAST_RESET = 0, USE_PIPELINED_MULTIPLIER = 0: error, see above).
Covered FF per instance: registers 19 + 155 + 30 + 143 + 121 + 60 + 54 = **582**, shift registers 198 + 285 + 155 + 216 + 45 = **899**, `dev_opll` 25: **1,506**. **The 899 shift-register bits were SRL16 (about 70 LUT per instance, "137 SRL16" for two); with a write path they are flip-flops: +899 FF and ~+830 LUT per OPLL**, registers ~+400 LUT, Dout words ~+500 LUT: **~+1,700 LUT, +900 FF per instance** over the 913 LUT of an OPLL today. One OPLL per bitstream (L2) halves it.
`dev_opll`'s `opll_enabled[3]` write loop covers `k < N_OPLL`.

## SCC (`scc_wave`), 28 words from S = 0x280 + 32 i

| Word | Content |
|---|---|
| S+0..S+6 | registers (below) |
| S+7 | `dev_scc` instance i: 0 `scc_mode[i]`, 1 `scc_plus[i]` |
| S+8..S+27 | wave RAM: word r = addresses 8 r .. 8 r + 7, byte k at 8k+7:8k (addresses 0x00-0x9F; 0xA0-0xFF of the 256-byte array are never read or written by the SCC or SCC+) |

| word | bits | register |
|---|---|---|
| S+0 | 11:0 | reg_freq[0] |
| S+0 | 23:12 | reg_freq[1] |
| S+0 | 35:24 | reg_freq[2] |
| S+0 | 47:36 | reg_freq[3] |
| S+0 | 59:48 | reg_freq[4] |
| S+0 | 63:60 | reg_vol[0] |
| S+1 | 11:0 | reg_per[0] |
| S+1 | 23:12 | reg_per[1] |
| S+1 | 35:24 | reg_per[2] |
| S+1 | 47:36 | reg_per[3] |
| S+1 | 59:48 | reg_per[4] |
| S+1 | 63:60 | reg_vol[1] |
| S+2 | 11:0 | ff_cnt[0] |
| S+2 | 23:12 | ff_cnt[1] |
| S+2 | 35:24 | ff_cnt[2] |
| S+2 | 47:36 | ff_cnt[3] |
| S+2 | 59:48 | ff_cnt[4] |
| S+2 | 63:60 | reg_vol[2] |
| S+3 | 11:0 | rot_cnt[0] |
| S+3 | 23:12 | rot_cnt[1] |
| S+3 | 35:24 | rot_cnt[2] |
| S+3 | 47:36 | rot_cnt[3] |
| S+3 | 59:48 | rot_cnt[4] |
| S+3 | 63:60 | reg_vol[3] |
| S+4 | 11:0 | out_mul[0] |
| S+4 | 23:12 | out_mul[1] |
| S+4 | 35:24 | out_mul[2] |
| S+4 | 47:36 | out_mul[3] |
| S+4 | 59:48 | out_mul[4] |
| S+4 | 63:60 | reg_vol[4] |
| S+5 | 4:0 | ff_ptr[0] |
| S+5 | 9:5 | ff_ptr[1] |
| S+5 | 14:10 | ff_ptr[2] |
| S+5 | 19:15 | ff_ptr[3] |
| S+5 | 24:20 | ff_ptr[4] |
| S+5 | 29:25 | rot_shift[0] |
| S+5 | 34:30 | rot_shift[1] |
| S+5 | 39:35 | rot_shift[2] |
| S+5 | 44:40 | rot_shift[3] |
| S+5 | 49:45 | rot_shift[4] |
| S+5 | 54:50 | ff_wr |
| S+5 | 59:55 | ff_rst |
| S+6 | 4:0 | reg_ch_sel |
| S+6 | 12:5 | reg_mode_sel |
| S+6 | 13 | ff_req_dl |
| S+6 | 14 | copy_wr |
| S+6 | 22:15 | copy_adr |
| S+6 | 30:23 | copy_dat |
| S+6 | 35:31 | lat_req |
| S+6 | 36 | ff_lat1 |
| S+6 | 37 | ff_lat2 |
| S+6 | 40:38 | ff_ch_num |
| S+6 | 48:41 | clear_cnt |
| S+6 | 49 | clear_wr |
| S+6 | 50 | clear_wave |
| S+6 | 51 | old_reset |

RAM: `wave_ram` is **eight banks of 32 x 8 distributed RAM** (bank k = addresses with adr[2:0] = k) in place of one 256 x 8, so a state word is one row of all banks; port A's row is muxed with the state row (requirement 1), the machine write is ignored while `act` is high. Block RAM: none; no port B needed. `old_reset` was a block-local static in the clear block: hoisted to module level (it is state).
Not covered: `ff_wave_dat`, `ff_ch_num_dl`, `ff_mix`, `ff_wave` (refilled within the six-step channel counter, ~6 clk), `wave_ram.iadr_b` (address register of port B, refilled every clock), `scc_wave_mul` (combinational).
Covered FF per instance: 432 + 2 = **434**, RAM 1,280 bit (distributed, as before). Extra LUT guess ~500 per instance (mux per FF, Dout, the two 8:1 byte muxes of the banks); two instances if `N_SCC` = 2.

## Totals for the LUT figure (one PSG, one OPLL, one SCC; for the second OPLL / SCC add its line once more)

| Block | Covered FF | Extra FF | Extra LUT guess |
|---|---|---|---|
| PSG | 260 | 0 | ~280 |
| OPLL (per instance) | 1,506 | +899 (SRL16 -> FF) | ~+1,700 |
| SCC (per instance) | 434 (+ RAM) | 0 | ~500 |

## Open points

- The OPLL is the expensive one (the plan has it at ~913 LUT). Cheaper cut (a decision for Alex, not taken): leave the pipeline registers of pg / eg / op (about 340 FF) uncovered, accept a click of up to a few slots after a restore. Not done: "Specs werden KOMPLETT gebaut".
- `old_reset` hoist and the eight-bank `wave_ram` change `scc_wave.sv` beyond the pure wrapper: a reviewer should read `scc_wave.sv.diff` (308 lines) first.
- `IKAOPLL_sr` uses `integer` loops with `/` and `%` of constants and `ss_flat` as a padded vector; plain Verilog-2001 (the files are `.v`), not tried in Vivado.
- After a restore the first output sample(s) differ for a few dozen clocks (uncovered pipelines, see the controls above): the first-cut allowance of 9.1.
