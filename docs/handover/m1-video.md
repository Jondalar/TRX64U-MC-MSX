# Hand-over of block 6 (coder V): `rtl/msx_fbw.v`, `rtl/msx_audio.v`, `rtl/msx_input.v` (branch `m1-video`)

Checked: `verilator --lint-only -Wall` (only PROCASSINIT, the style of the other layer2 files) and a private iverilog run of `msx_fbw` (not committed;
V99 PAL 583 x 293 and TMS NTSC 284 x 244 streams: frames, doubling, row pairs, columns, seq/latest). No whole-machine run (night mode).
`msx_audio` and `msx_input` are lint-only; nothing simulated.

## What replaces what
`msx_video.v`, `msx_dots.v`, `msx_pixw.v` leave the `rtl` list (and the PICTURE test picture); `frames` for INFO now comes from `msx_fbw`.
In the `rtl` list (straight under `rtl/`, plain Verilog): `rtl/msx_fbw.v`, `rtl/msx_audio.v`, `rtl/msx_input.v`.

## Instances (layer2_msx.v)
```
msx_fbw fbw (.clk(msx_clk), .rst(m_reset_hold | m_load_hold | rst_core_s),   // msx_clk, sync; rst_core is async: use m_reset_hold | m_load_hold from msx_clk.v (the VDP in reset shows ce_pix 1, hblank 0)
  .ce_pix(video_ce_pix), .vr(video_r), .vg(video_g), .vb(video_b), .hblank(video_hblank), .vblank(video_vblank),
  .interlace(video_interlace), .f1(video_f1),
  .frames(frames), .overruns(fb_over), .vinfo(vinfo),                        // frames: INFO (msx_clk); fb_over: msx_regs (msx_clk, its two-sample filter); vinfo: see below
  .fb_base(fb_base), .fb_stride(fb_stride),                                  // cpu_clk, from msx_regs
  .ui_clk(ui_clk), .ui_rst(ui_rst), .fb_latest(fb_latest), .fb_seq(fb_seq), // ui_clk outputs into msx_regs' filters (as the old writer's)
  .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren));
msx_audio aud (.clk(msx_clk), .l_in(audio_l16), .r_in(audio_r16), .mute(held), .mclk(mclk), .asen(audio_sample_en), .audio_l(audio_l), .audio_r(audio_r));
msx_input inp (.cpu_clk(cpu_clk), .cpu_rst(cpu_rst), .we(ms_we), .re(ms_re), .addr(fw_addr[3:0]), .wdata(fw_wdata), .rdata(ms_rdata),
  .c64_joy1(c64_joy1), .c64_joy2(c64_joy2), .clk(msx_clk), .joy_a(joy_a), .joy_b(joy_b), .ps2_mouse(ps2_mouse));
```
`msx_top`: `.joy_a/.joy_b/.ps2_mouse` from `inp`, `.audio_l/.audio_r` (16 bit) to `l_in/r_in`, `.video_*` as above. `msx_fbw` has no `msx_regs`-side port beyond those
three registers; `px_*` stay as `msx_regs` has them. `pix_x/pix_y/pix_color` (A/V raster) unchanged.
`GEOM_LINES = 16'd576`, `PIX_W = 16'd576` (layer2 instance of `msx_regs`). `W = 576`, `H = 576` in `app/lib/msx.cc`; `desc.toml [video]`: `w = 576`, `h = 576`
(fb_base 0x01C00000, stride 0x100000, nbuf 4 unchanged: 663,552 bytes a buffer). `scale`/`x0`/`y0` are the app coder's.

## Deviation from the integrator plan (it is the hand-over that wins)
The `ms` bus is 0B4-0B7, four bytes. The mouse needs 0B4 BTN, 0B5 DX, 0B6 DY (that is the whole of it, and the sink's `reg_btn/reg_dx/reg_dy` order). I added **the pad words of the
base's `[pad]` in register mode** (second MSX trigger, which the joystick lines cannot carry): 0B8/0B9 player 1, 0BA/0BB player 2. **The integrator widens `ms` to 0B4-0BB** (8 bytes,
`fw_addr[3:0]` is all I decode). Without it the pad words are unreachable and only the joystick lines (`c64_joy1/2`, 5 bits, one fire) work; nothing else breaks.
Reads return the last written value (registered at `ms_re`, no ack, as the plan says). Not in the plan: `held` goes to `msx_audio.mute`; `msx_fbw.rst` needs a `msx_clk`-synchronous reset (above).

## Registers for `app/gateware.toml` (names are mine to propose)
| Offset | Name | Content |
|---|---|---|
| 0B4 | `mouse.btn` | b0 left, b1 right, b2 middle |
| 0B5 | `mouse.dx` | signed 8 bit, x step |
| 0B6 | `mouse.dy` | signed 8 bit, y step, USB convention (down positive); this write sends the pair |
| 0B8-0B9 | `pad.p1` | 16 bit, low first; b0 up, b1 down, b2 left, b3 right, b4 trigger A, b5 trigger B |
| 0BA-0BB | `pad.p2` | the same, port B |
App (`desc.toml`): `[mouse] kind = "counters"`, `reg_btn = "mouse.btn"`, `reg_dx = "mouse.dx"`, `reg_dy = "mouse.dy"`, `clamp = 4000`, `step = 127`, `interval_ms = 2` (the Amiga's
values, `cores/amiga/app/desc.toml:480-486`); `[pad]` register mode `reg = [pad.p1, pad.p2]`, `nbuttons = 6`, names `Up Down Left Right A B`; or `output = "joystick"` for the
5-bit lines. Both can be on. Mouse port and mode are the status word's [95:96] (app). The mouse needs `mouse` in `caps`.
Host lines: `c64_joy1` -> MSX port 1 (joy_a), `c64_joy2` -> port 2 (joy_b), straight; the machine's own swap (status 13) moves them.
`vinfo` (msx_clk, quasi static, optional register for the app, e.g. beside GEOM): [9:0] dots of the last line, [19:10] lines of the last field, [29:20] lines of the last field with
blanking, [30] interlace, [31] 50 Hz (>= 288 lines). It is what `video_set_system` (WP14) can read; first cut: the app does not use it yet.

## Crossings and constraints
| Crossing | Kind | Constraint |
|---|---|---|
| `msx_clk` -> `ui_clk`: `jreq` toggle, payload `j_type/j_row/j_cnt/j_buf/j_half` | toggle, 3 flops `ln_s` (ASYNC_REG); payload set 2 `msx_clk` before the toggle, held until the ack | none beyond `msx.xdc`'s group (MMCM object asynchronous to all); the payload is quasi static, the group makes it untimed |
| `ui_clk` -> `msx_clk`: `ack_r` toggle | 2 flops `ack_s` (ASYNC_REG) | same |
| line buffer `lb` (write `msx_clk`, read `ui_clk`) | dual-clock RAM; a half is read only after the job toggle, written again two lines later | same (no timed path RAM -> RAM) |
| `cpu_clk` -> `ui_clk`: `fb_base/fb_stride` | two samples agree (as the old writer) | cpu_clk/ui_clk are the host's async pair |
| `fb_latest/fb_seq` (`ui_clk`), `fb_over/frames/vinfo` (`msx_clk`) -> `cpu_clk` | msx_regs' two-sample filter; `latest` written 5 `ui_clk` before `seq` | none |
| audio `rq` (`mclk`->`msx_clk`), `ak` (`msx_clk`->`mclk`), `hl/hr` payload, `mute` (`cpu_clk`->`mclk`) | toggles, 3 flops each way, `hl/hr` set 3 clocks before `ak`; mute 2 flops | none beyond the group |
| input: `m_tgl` (`cpu_clk`->`msx_clk`), `m_ack` back, packet payload | toggle 3 flops / 2 flops, payload set 2 `cpu_clk` before | none |
| input: pad words, `c64_joy1/2` -> `msx_clk` | 2 flops a bit (states, not events) | none |
The group is a false path: a `set_max_delay -datapath_only` on those pairs would be ignored, so none is given. CDC report may list `lb` (RAM across clocks) and the payload buses
as "quasi static" findings: that is the intended pattern.

## RAMB use
`lb`: 256 x 128, 2 RAMB36 (the old `msx_pixw` also used 2: no change). `msx_audio` delay RAM 512 x 32: 1 RAMB18. Total of block 6: 2 RAMB36 + 1 RAMB18 (net +1 RAMB18 over today).
No DSP (adders only), no other RAM.

## NOTICE / PROVENANCE
Three own files under `rtl/` (not vendored, no `.diff`): "written for this project", GPL-3.0-or-later; `msx_fbw.v` derives its shape from `rtl/msx_pixw.v` (our file, made from the
example core's), `msx_audio.v` its request/answer handshake from MultiCore `cores/snes/trx/snes_audio.v` (written for that project, same owners), `msx_input.v` its mouse toggle from
`cores/amiga/rtl/trx/amiga_input.v`. Nothing from upstream MSX_MiSTer is copied; `msx_pixw.v`, `msx_dots.v`, `msx_video.v` go out of the list.

## First-cut / open points
- Picture complete: 576 x 576, TMS doubling, V99 border on/off, PAL/NTSC by measurement, interlace weave. **First-cut:** `UPPER_F1` (which `video_f1` value starts the upper field)
  is taken from the VDP comment, not measured: a swapped field order shows as line jitter in interlace; flip the parameter. The first frame after a mode change is placed by the old N.
- Audio: boxcar of 512 clocks, no second stage (first-cut). Silent under halt by construction (mclk-side mute).
- Mouse y sign (negated here) and port polarity: board check. Motion is summed, none lost.
- **Alex:** aspect. The buffer is a 1:1 grid of 10.74 MHz dots by doubled lines; a 4:3 picture needs 4/3 horizontal stretch (576 x 576 shown square is ~25 % too narrow). `desc.toml` has an integer `scale` only: decision for the app/Alex (or `h` 432 with line doubling dropped).
- Joystick port mapping (host port 1 -> MSX port 1) is straight; C64 players use port 2: `Joysticks swap` covers it.
