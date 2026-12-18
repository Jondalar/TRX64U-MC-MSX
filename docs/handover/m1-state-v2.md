# m1-state-v2: V9938/V9958 (VDP) state port, words 0x100-0x170

Branch `m1-state`. Lint (`verilator --lint-only -sv -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN`, file list of `core.toml` `rtl` with the
patched copies substituted, packages first, no duplicates): `--top-module dev_v99` clean with `-Wno-SYMRSVDWORD` (port name `interrupt`, vendored, not mine).
`-Wall` shows no latch / multidriven / blk-and-nonblk class in my files (BLKSEQ is the vendored `VDP_COMMAND` style). The 13 `.diff` apply with `patch -F0` to the
vendored files and give exactly the copies; first lines match the `lint.sh` regex. No bench run (day mode).
Licence tags: the 12 `VDP/` files `modification notice, ESE licence` except `vdp_ram.sv` (no header upstream, NOTICE reads it as GPL-3.0-or-later: `GPL-3.0 section 5(a)`);
`v99.sv`: `GPL-3.0 section 5(a)`.

## Modules (REL under `vendor/msx_mister/rtl/`, NAME in `rtl/patched/`, = basename)

| REL | Word(s) | Covered FF |
|---|---|---|
| peripheral/VIDEO/VDP/vdp_register.sv | 0x100-0x103 (+ palette 0x110-0x11F through its `U_PALETTEMEMRGB`) | 62 + 53 + 62 + 58 |
| peripheral/VIDEO/VDP/vdp_ram.sv (`PALETE_RAM`; `RAM`, `VDP_LINEBUF` unchanged: line buffers) | 0x110-0x11F | 16 x 9 = 144 (RAM) |
| .../vdp_command.sv | 0x120, 0x121, 0x122 | 64 + 62 + 25 |
| .../vdp_hvcounter.sv | 0x130 | 37 |
| .../vdp_ssg.sv (instances `vdp_hvcounter`, ORs its Dout) | 0x131 | 62 |
| .../vdp_interrupt.sv | 0x132 | 10 |
| .../vdp_ntsc_pal.sv | 0x133 | 1 |
| .../vdp_access_slots.sv | 0x134, 0x135 | 57 + 33 |
| .../vdp_text12.sv | 0x140 | 35 |
| .../vdp_graphic4567.sv | 0x141 | 9 |
| .../vdp_sprite.sv | 0x150, 0x151 | 62 + 62 |
| .../vdp.sv (top: arbiter / read buffers / windows, ORs 9 children) | 0x160, 0x161 | 49 + 34 |
| msx/devices/v99.sv (`dev_v99`) | 0x170 | 1 |
| vdp_colordec.sv, vdp_graphic123m.sv, vdp_package.sv | none: no port, see "not covered" | 0 |
| vdp_spinforam.sv | not in the `rtl` list (core.toml says so): no port | - |

Words 0x112-0x11F are the palette (one entry per word), 0x123-0x12F, 0x136-0x13F, 0x142-0x14F, 0x152-0x15F, 0x162-0x16F, 0x171-0x1FF unused.
**Total covered: 838 FF + 144 palette-RAM bits = 982.** Extra LUT guess: one mux input per bit, mostly absorbed in the enable (~900) + per word compare / Dout
OR (~25 words x 20) + the palette 16:1 read mux (9 x ~5) = **~1400 LUT** (guess, 1.0-1.6 LUT per covered bit).

Async-reset processes (all but a few): the act branch sits **after** `if (RESET)` (`if (RESET) .. else if (SaveStateBus_act) .. else <original>`); equal to spec 3 only
because the integrator masks the reset: **the VDP's `RESET` is `cpu_bus.reset` (`dev_v99`); the mask `reset & ~act` must reach it** (sync resets in `vdp_ram.sv`,
`vdp_access_slots.sv` (`RESET || !CE || START` is not the external reset only: act is first there) have act as first branch). On act a write does not wait for any
enable (`DOTSTATE`, `W_H_CNT[..]` ...). `VDP_COMMAND` has blocking-assigned state (`INITIALIZING`, `RDXLOW`, `VDPVRAMACCESSX/Y`): written with `=` in the act branch.

## Bit maps (word: bits = register)

**0x100 `VDP_REGISTER`** 0 `VDPP1IS1STBYTE`; 1 `VDPP2IS1STBYTE`; 9:2 `VDPP1DATA`; 15:10 `VDPREGPTR`; 16 `VDPREGWRPULSE`; 20:17 `VDPR15STATUSREGNUM`; 24:21 `VDPR16PALNUM`;
30:25 `VDPR17REGNUM`; 31 `VDPR17INCREGNUM`; 32 `VDPVRAMRDREQ`; 33 `VDPVRAMWRREQ`; 34 `VDPVRAMADDRSETREQ`; 51:35 `VDPVRAMACCESSADDRTMP`; 52 `CLR_HSYNC_INT`; 53 `CLR_VSYNC_INT`;
54 `FF_SPVDPS0RESETREQ`; 55 `SPVDPS5RESETREQ`; 56 `VDPCMDTRCLRREQ`; 57 `VDPCMDREGWRREQ`; 58 `FF_PALETTE_WR_REQ`; 59 `FF_PALETTE_WR_ACK`; 60 `FF_PALETTE_IN`; 61 `REG_R1_DISP_ON` (the HSYNC-latched one).
**0x101** 7:0 `VDPVRAMACCESSDATA`; 15:8 `DBI`; 19:16 `VDPCMDREGNUM`; 27:20 `VDPCMDREGDATA`; 31:28 `PALETTEWRNUM`; 40:32 `PALETTEDATARGB_IN` (palette write latch);
43:41 `REG_R0_DISP_MODE`; 45:44 `REG_R1_DISP_MODE` (latched at HSYNC); 46 `REG_R25_SP2`; 52:47 `REG_R26_H_SCROLL`.
**0x102** 2:0 `FF_R0_DISP_MODE`; 3 `REG_R0_HSYNC_INT_EN`; 4 `REG_R1_SP_ZOOM`; 5 `REG_R1_SP_SIZE`; 6 `REG_R1_BL_CLKS`; 8:7 `FF_R1_DISP_MODE`; 9 `REG_R1_VSYNC_INT_EN`; 10 `FF_R1_DISP_ON`;
17:11 `FF_R2_PT_NAM_ADDR`; 23:18 `REG_R4_PT_GEN_ADDR`; 34:24 `REG_R10R3_COL_ADDR`; 44:35 `REG_R11R5_SP_ATR_ADDR`; 50:45 `REG_R6_SP_GEN_ADDR`; 58:51 `REG_R7_FRAME_COL`; 59 `REG_R8_SP_OFF`; 60 `REG_R8_COL0_ON`; 61 `REG_R8_VR`.
**0x103** 0 `REG_R9_PAL_MODE`; 1 `FF_R9_2PAGE_MODE`; 2 `REG_R9_INTERLACE_MODE`; 3 `REG_R9_Y_DOTS`; 11:4 `REG_R12`; 19:12 `REG_R13`; 23:20 `REG_R18_VERT`; 27:24 `REG_R18_HORZ`; 35:28 `REG_R19`; 43:36 `REG_R23`;
44 `REG_R25_CMD`; 45 `_YAE`; 46 `_YJK`; 47 `_MSK`; 48 `FF_R25_SP2`; 54:49 `FF_R26_H_SCROLL`; 57:55 `REG_R27_H_SCROLL`.
**0x110 + n** (n = 0..15): 8:0 palette entry n (RGB 3+3+3 as `PALETTEDATARGB_IN`), 63:9 read 0, ignored on write.
**0x120 `VDP_COMMAND`** 8:0 `SX`; 18:9 `SY`; 27:19 `DX`; 37:28 `DY`; 47:38 `NX`; 57:48 `NY`; 58 `MM`; 59 `EQ`; 60 `DIX`; 61 `DIY`; 62 `CE`; 63 `BD`.
**0x121** 7:0 `CLR`; 15:8 `CMR`; 26:16 `SXTMP`; 36:27 `DXTMP`; 46:37 `NXTMP`; 54:47 `VRAMWRDATA`; 55 `TR`; 56 `CMRWR`; 57 `REGWRACK`; 58 `TRCLRACK`; 59 `VRAMWRREQ`; 60 `VRAMRDREQ`; 61 `INITIALIZING`.
**0x122** 3:0 `STATE` (enum); 5:4 `RDXLOW`; 14:6 `VDPVRAMACCESSX`; 24:15 `VDPVRAMACCESSY`.
**0x130 `hvcounter`** 0 `FF_PAL_MODE`; 1 `FF_INTERLACE_MODE`; 12:2 `FF_H_CNT`; 22:13 `FF_V_CNT_IN_FIELD`; 23 `FF_FIELD`; 34:24 `FF_V_CNT_IN_FRAME`; 35 `FF_H_BLANK`; 36 `FF_V_BLANK`.
**0x131 `ssg`** 1:0 `FF_DOTSTATE`; 2 `FF_VIDEO_DH_CLK`; 3 `FF_VIDEO_DL_CLK`; 6:4 `FF_EIGHTDOTSTATE`; 15:7 `FF_PRE_X_CNT`; 24:16 `FF_X_CNT`; 25 `IVIDEOVS_N`; 26 `FF_WINDOW_X`; 35:27 `FF_MONITOR_LINE`;
36 `PREWINDOW_Y`; 37 `PREWINDOW_Y_SP`; 38 `ENAHSYNC`; 47:39 `FF_LINE_FIXED`; 48 `FF_VR`; 49 `SLOTAREA`; 50 `OWINDOW_X`; 51 `OWINDOW_Y`; 60:52 `FF_OUT_LINE`; 61 `FF_OUT_HELD`.
**0x132 `interrupt`** 0 `FF_ACTIVE_LINE`; 6:1 `FF_HSCAN_CNT`; 7 `FF_VSYNC_INT_N`; 8 `FF_HSYNC_INT_N`; 9 `FF_FH_LEVEL`. **0x133** 0 `FF_HSYNC_N` (ntsc_pal).
**0x134 `access_slots`** 0 `wr_q`; 1 `rd_q`; 6:2 `dly_q`; 7 `dly_on_q`; 10:8 `dly_tab_q`; 11 `s_on_q`; 12 `s_any_q`; 15:13 `s_tab_q`; 25:16 `s_since_q`; 33:26 `s_real_q`; 34 `s_next_q`; 37:35 `s_next_tab_q`;
47:38 `s_next_since_q`; 55:48 `s_next_real_q`; 56 `g_late_q`.
**0x135** 9:0 `g_since_q`; 10 `first_q`; 11 `row_q`; 12 `minor_q`; 13 `after_wr_q`; 15:14 `ph_q`; 17:16 `tokens_q`; 19:18 `settle_q`; 22:20 `tab_q`; 32:23 `since_q`.
**0x140 `text12`** 4:0 `DOTCOUNTER24`; 5 `TXPREWINDOWX`; 6 `TXWINDOWX`; 13:7 `TXCHARCOUNTERX`; 25:14 `TXCHARCOUNTERSTARTOFLINE`; 29:26 `FF_BLINK_CLK_CNT`; 30 `FF_BLINK_STATE`; 34:31 `FF_BLINK_PERIOD_CNT`.
**0x141 `graphic4567`** 3:0 `FF_BLINK_CLK_CNT`; 4 `FF_BLINK_STATE`; 8:5 `FF_BLINK_PERIOD_CNT`.
**0x150 `sprite`** 1:0 `SPSTATE`; 10:2 `FF_CUR_Y`; 20:11 `SPATTRTBLBASEADDR`; 26:21 `SPPTNGENETBLBASEADDR`; 27 `SPVRAMACCESSING`; 28 `FF_Y_TEST_EN`; 29 `FF_SP_LINE_EN`; 34:30 `FF_Y_TEST_SP_NUM`;
38:35 `FF_Y_TEST_LISTUP_ADDR`; 39 `FF_SP_OVERMAP`; 44:40 `FF_SP_OVERMAP_NUM`; 45 `FF_VDPS0RESETACK`; 46 `FF_VDPS5RESETACK`; 47 `PVDPS0SPCOLLISIONINCIDENCE`; 55:48 `SPLINEBUFDISPX`; 56 `SPWINDOWX`; 57 (0); 62:58 `SPPREPAREPLANENUM`.
**0x151** 5i+4:5i `SPRENDERPLANES[i]` (i = 0..7, 40 bit); 48:40 `PVDPS3S4SPCOLLISIONX`; 57:49 `PVDPS5S6SPCOLLISIONY`; 60:58 `SPPREPARELOCALPLANENUM`; 61 `SPPREPAREEND`.
**0x160 `vdp.sv`** 0 `ACTIVE_LINE`; 1 `BWINDOW_X`; 2 `BWINDOW_Y`; 3 `PREWINDOW_X`; 11:4 `VDPVRAMRDDATA`; 12 `VDPVRAMREADINGA`; 20:13 `VDPCMDVRAMRDDATA`; 21 `VDPCMDVRAMRDACK`; 22 `VDPCMDVRAMREADINGA`;
31:23 `FF_HR_CNT`; 32 `VDPVRAMREADINGR`; 33 `VDPVRAMRDACK`; 34 `VDPVRAMWRACK`; 35 `VDPVRAMADDRSETACK`; 36 `VDPCMDVRAMWRACK`; 37 `VDPCMDVRAMREADINGR`; 38 `VDP_CMD_XFER`; 39 `PRAMOE_N`; 40 `PRAMWE_N`; 48:41 `PRAMDBO`.
**0x161** 16:0 `IRAMADR`; 33:17 `VDPVRAMACCESSADDR`. **0x170 `dev_v99`** 0 `hblank_cor`.

## RAMs

| RAM | Verdict |
|---|---|
| `PALETE_RAM` (256 x 9, `vdp_ram.sv`) | **state, covered**: words 0x110-0x11F, one entry per word, read through `blkram[{4'd0, Adr[3:0]}]` (async), written on act at the same index. Only entries 0-15 are ever addressed (`PALETTEADDR` = `{4'b0000, n}`) |
| `RAM` U_FIFOMEM (256 x 8, graphic4567) | line FIFO, refilled every line: not state |
| `VDP_LINEBUF` x2 (sprite, 256 x 8) | line buffers (even/odd line): not state (first-cut allowance of 9.1: the sprites of one line after a restore may be missing) |
| `VDP_SPINFORAM` | not in the `rtl` list: no port |
| VRAM | coder S's `spram` pair, not touched |

No block RAM of the VDP is state; the palette is an async-read array: **no port B needed** (a registered read address `iADR` exists, it is pipeline).

## NOT covered (and why)

| Register | Why |
|---|---|
| `VDP_REGISTER`: `FF_ACK` (ACK output is unconnected), `REG_R2_PT_NAM_ADDR` (registered each clock from `FF_R2_PT_NAM_ADDR`, `FIELD`) | pipeline, refilled in 1 clock |
| `VDP_COMMAND`: `VRAMACCESSADDR` (from `VDPVRAMACCESSX/Y` each clock), `PROWSTEP`, `PMINORSTEP`, `PSTART` (1-clock pulses to `access_slots`: a lost one only shifts the timing model), `NXCOUNT`, `XCOUNTDELTA`, `YCOUNTDELTA`, `COLMASK`, `NXLOOPEND`, `RDPOINT`, `LOGOPDESTCOL`, `MAXXMASK` (blocking, assigned before use in the same clock) | pipeline / combinational temporaries |
| `vdp_access_slots`: `sv_q`, `sv_h[0..5]` (7 x 5 FF) | pure function of `H_CNT` (covered), refilled in 7 clocks: `tight` is wrong for <= 6 clocks after a restore |
| `vdp_ssg`: `FF_PRE_Y_CNT` (= `FF_MONITOR_LINE` + R#23, 1 clock), `FF_PRE_X_CNT_START1` (from R#18, 1 clock) | pipeline |
| `vdp.sv`: `BWINDOW`, `FF_HBLANK`, `FF_VBLANK` | output pipeline of the covered `BWINDOW_X/Y`, `OWINDOW_*`, 1 clock |
| `vdp_text12`: `PATTERNNUM`, `PREPATTERN`, `PREBLINK`, `PATTERN`, `BLINK`, `TXCOLORCODE`, `PRAMADR`, `ITXVRAMREADEN`, `ITXVRAMREADEN2` | character pipeline, refilled within <= 8 dots: first-cut allowance (a glitch of one character in the first line after a restore) |
| `vdp_graphic4567`: `FF_FIFO0-3`, `FF_PIX0-3`, `COLORDATA`, `PCOLORCODE`, `P_YJK_*`, `FIFOADDR_IN/OUT`, `FIFOIN`, `PRAMADR`, `LATCHEDPTNNAMETBLBASEADDR` (latched per line from R#2), `LOCALDOTCOUNTERX` | line pipeline / line-scoped latch: first-cut allowance (one line) |
| `vdp_graphic123m` (whole module: `FF_PAT_*`, `FF_COL_CODE`, `FF_REQ_ADDR`), `vdp_colordec` (whole module: output latches, `FF_BG_DLY` 14 x 27 delay line for R#27) | video pipeline, refilled in <= 8 dots / 14 samples: no port added, no word |
| `vdp_sprite`: `IRAMADRPREPARE`, `FF_Y_TEST_VRAM_ADDR` (rewritten every slot), `SPINFORAM*_IN`, `SPPREPARELINENUM`, `SPPREPAREPATTERNNUM` (re-fetched per plane), draw stage `FF_DRAW_*`, `SPDRAW*`, `FF_SPCC0FOUND`, `FF_LASTCC0LOCALPLANENUM`, `FF_WR_*`, `FF_FWD_*` (only feed the uncovered line buffer), `SPLINEBUFDISPWE`, `SPCOLOROUT`, `SPCOLORCODE` | pipeline / line buffer path: first-cut allowance (sprites of the line being prepared are lost) |
| `dev_v99` | no other flip-flop |

Consequence for the first line after a restore (spec 3 / 9.1 allowance): up to one line of background (a character or 8 dots) and the sprites prepared for the next line may differ.
The **status/interrupt/command/palette/register state is exact**, including the toggle handshakes (both ends covered) and the in-flight VRAM request.

## Hunks for parents I may not edit

1. `msx/devices.sv`, instance `dev_v99 v99 (` (vendored line 341): after `.border(msx_user_config.border)` add (comma after `border`):
```
        .SaveStateBus_Din  (SaveStateBus_Din),
        .SaveStateBus_Adr  (SaveStateBus_Adr),
        .SaveStateBus_wren (SaveStateBus_wren),
        .SaveStateBus_act  (SaveStateBus_act),
        .SaveStateBus_Dout (ss_dout_v99)
```
and `wire [63:0] ss_dout_v99;` and `... | ss_dout_v99` in the OR of the `devices` `SaveStateBus_Dout`. On the msx1 bitstream, if `dev_v99` is not instantiated: nothing to wire.
2. `msx.sv` / `msx_system.sv`: only the pass-through of the five signals through `devices` (nothing VDP-specific); `msx_top.sv`'s bus-ID word must count 0x170 as highest VDP index (highest used index of this block = **0x170**).
3. `msx_system.sv`: `VRAM`: `dev_v99` already masks its own `we_lo`/`we_hi` with `~SaveStateBus_act`. The integrator needs no extra mask for the VDP's writes, but the **reset mask `cpu_bus.reset & ~act`** must be in place (`RESET` of `VDP_i` is `cpu_bus.reset`). `dev_v99` has no `ram_cs`.
4. `core.toml` `rtl` list: replace the 13 vendored lines (`v99.sv`, `vdp.sv`, `vdp_access_slots.sv`, `vdp_command.sv`, `vdp_graphic4567.sv`, `vdp_hvcounter.sv`, `vdp_interrupt.sv`, `vdp_ntsc_pal.sv`, `vdp_ram.sv`, `vdp_register.sv`, `vdp_sprite.sv`, `vdp_ssg.sv`, `vdp_text12.sv`) by `rtl/patched/<same basename>`; `vdp_colordec.sv`, `vdp_graphic123m.sv`, `vdp_package.sv` stay vendored (3 files).

## Open points

- **Reset mask on `cpu_bus.reset`**: every covered register of the VDP sits behind `posedge RESET` (async). With `RESET` high and `act` high the covered register would still clear. The note above makes it a hard requirement; a cheap check for the bench: restore, assert `reset` once while `act` is high, read back.
- **`PALETE_RAM` is probably flip-flops today**, not RAM: sixteen constant-address writes in one `if (RESET)` branch cannot map onto a RAM primitive, so Vivado builds 16 x 9 FF (+ muxes) and prunes the unwritten entries. Covering it by index does not change that; shrinking the array to 16 x 9 would be equivalent (the upper address nibble is tied 0 in `VDP_REGISTER`). Not done (diff stays minimal); Alex's / S's call.
- `dev_v99` leaves `OFFSET_Y` of `VDP` unconnected (vendored, pre-existing): an undriven input; not touched.
- The sequence "PRAMWE_N low at the saved edge" restores to a write that is performed again by the first edge after `act` falls (same address, same data: idempotent).
- Not run: no bench (day mode). Controls for S14: poke a palette entry / R#7 / a command register, save, change, restore, read back all 0x100-0x170; a restore with one word skipped must differ.
