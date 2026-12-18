# Hand-over m1-r4b: the TC8566AF face (WP-R4b, 9.1 row 9), msx2 list only

Branch `m1-r4b`. Files: `cores/msx/rtl/own/msx_tcface.sv` (GPL-3.0-only header: behaviour derived from `tc8566af.sv`, `headseek.sv`, `seekcont.sv`, `fdd`), `cores/msx/sim/fdc/tc/{tc.sh,build.sh,tb_tc.sv,tb_tc.cpp}`.
**Not run:** day mode. `verilator --lint-only -Wall` of the face and of the bench model is clean in the four classes (WIDTHEXPAND, WIDTHTRUNC, PINMISSING, MULTIDRIVEN); `g++ -fsyntax-only` of `tb_tc.cpp` against a stub header passes. `tc.sh` is for night mode; **expect fixes after its first run** (the equivalence is written from reading the code, never measured).

## What it is
`msx_tcface` replaces `dev_TC8566AF` (registers in 3FF0-3FFF, ROM bank, DSKCHG read-clear, same ports) *and* the chain behind it (`tc8566af`, `headseek`, `seekcont`, `nrdet`, `sftdiv`, `digifilter`, `signext`, `sftfrac`, the modem library, the TC half of `fdd`). One clock: `cpu_bus.clk` (= `msx_clk`). Sector level: the drive is a model
(2 drives, head, spin-up, 300 rpm rotation counted in 32 us bytes, index 4 ms, settle 15 ms, TRACK0/WPROT only with the motor, READY = disk in), data goes through a 512-byte window.
Complete: READ DATA, READ DELETED DATA (SK), READ A TRACK, WRITE DATA, WRITE DELETED DATA, READ ID, FORMAT, SCAN EQ/LE/HE, RECALIBRATE, SEEK, SENSE INT, SENSE DRIVE, SPECIFY, invalid (80h); each with its command, execution and result phase; MT, TC, overrun/underrun, EOT end, WC/ND/MA/NW/NR/DE/DD/CM/SH, the 93 us before a read result, head load/unload, step rate, 800 ms not ready, the seek queue.
**Rule (6.5.3, recorded differences to the vendored chain):** FM command (MF = 0, incl. FORMAT) ends after two index holes IC = 01, MA (N4 TC); SEEK/RECALIBRATE on unit 2/3: seek error IC = 01 SE EC, PCN 0 (N5); READ A TRACK with N != 2 reads 512 bytes then zeros (DE DD set); WRITE DELETED DATA writes a normal sector (as the vendored chain's `receive`).
**First-cut timing:** no whole-track load delay (a sector is fetched when its ID has passed; a late fetch stalls the byte stream), gap after a write GPL/4 bytes, format body counted not generated. INT/DRQ/DACK not modelled (open in `dev_TC8566AF`).
Weighed first: MultiCore `cores/cpc/rtl/u765/u765.sv` (GPL-2.0+), not taken (EDSK track-info and sector scan through `sd_lba`; no flat `.DSK`); reason in the file header.

## Instance (replaces `dev_TC8566AF` in `dev_FDC`, `devices.sv` patched copy; `i == 0`, `N_TC8566AF > 0` branch)
```
msx_tcface #(.sysCLK(sysCLK)) TC8566AF (
   .cpu_bus(cpu_bus), .block_info(block_info), .model(io_device[DEV_TC8566AF][i].param[1:0]), .twoside(!io_device[DEV_TC8566AF][i].param[4]),
   .cs(cs_dev), .data(tc_data), .data_oe_rq(tc_oe_rq),
   .m_present, .m_ro, .m_ds, .m_spt, .m_changed,               // 2 x 1 bit, 2 x 1, 2 x 1, 2 x 5 bits {drive1, drive0} (8 or 9), 2 x 1; from msx_secbuf
   .sb_req, .sb_wr, .sb_drv, .sb_lba[19:0], .sb_done, .sb_err, // request pulse: 0 load / 1 store the sector into / from the window; done pulse (+ err) later; one request at a time
   .sb_addr[8:0], .sb_wdata[7:0], .sb_we, .sb_rdata[7:0],     // window; sb_rdata one clock behind sb_addr
   .busy(tc_busy), .motor_led(tc_motor));
```
`tc_enable` stays (`io_device[DEV_TC8566AF][i].enable`). `tc_busy` -> `fdc_busy[fi]` (replaces `FDD_bus.BUSY`), `tc_motor` -> `leds.fdd`. The `tc_bus`/`fdd_if_mux` path and the TC `fdd` instance (`msx_system.sv` `g_fdd`, `fdc_param` TC branch) leave with R4a's patch: the drive parameter of the TC (`param[4]` single sided -> `twoside`) is on the face, `need_motor` is 1 and `motor_off_ms` 0 by construction. All in `msx_clk`; the window and the media bus are in R4a's domain: **crossing: none new** (R4a's secbuf and this face are both `msx_clk`/`cpu_clk` logic; if `msx_secbuf` keeps the window on `ui_clk` it owns the crossing and `sb_done`).
**Assumption (R4a had not committed; `git show m1-r4a:docs/handover/m1-r4a.md` was empty):** the window interface above. If R4a's differs, a thin adapter between the face and `msx_secbuf` is all that changes. Geometry: `m_spt` must be 8 or 9 (the LBA uses shift-and-add), `m_present` means a valid 720/640/360/320 KB image.

## core.toml / variants.tcl (msx2 list only)
Add `rtl/own/msx_tcface.sv` after `rtl/own/msx_loader.sv`. Remove from the msx2 list: `vendor/.../msx/devices/tc8566af.sv`, `rtl/patched/tc8566af.sv`, `.../FDC/TC8566AF/{digifilter,headseek,nrdet,seekcont,sftdiv,sftfrac,signext}.sv`, and what only they use (`modem/*`, `rtl/patched/receive.sv`, `transmit.sv`, `fdd`, `motor`, `track`, `track_buffer`, `clockEnabler`) once R4a's WD face has dropped its own `fdd` use; `rtl/patched/fdc_package.sv` stays while any WD file uses `FDC_PKG`. `measure/lever/tc8566af.sv` (+diff) and `measure/stub/*` for the TC become unused. MSX1 (`MSX_V_NO_TC`) untouched.
No XDC, no gateware.toml field (the face has no registers beyond the Z80's).

## NOTICE / PROVENANCE
`rtl/own/msx_tcface.sv`: GPL-3.0-only; derived in behaviour from Molekula's `tc8566af.sv` (GPL-3.0-only; PC88_MiSTer FDCs.vhd, Yoshiaki Okuyama), `headseek.sv`, `seekcont.sv` (GPL-3.0-only), `msx/devices/tc8566af.sv`, `FDD/*` (GPL-3.0-or-later). u765.sv weighed, not used. Bench files: GPL-3.0-only.

## Not done / open
- **State port (WP19):** `docs/specs/msx-savestate.md` does not exist on `m1-state` yet. To add when it does: the registers of the controller (command/result phase, ST bits, C H R N, SRT/HUT/HLT/ND, `ctl0`, `bank`, `tc`, `dskchg`), the seek engine, the head positions `trk`, motor/spin counters, `pos/ph/blk/off`, the queue `sq*`/`sis*`. Until then the face is not savable (the integrator must not tie the state port off silently).
- Bench: first night run pending; timing tolerance default 15 ms is a guess; READ A TRACK with N != 2, SCAN, and the 800 ms not ready case are the likeliest to need a fix. Unused `rxH` in the face (harmless).
- Decision for Alex: the FM rule also ends FORMAT with MF = 0 after two index holes with MA (the vendored chain would format in FM); and `READ A TRACK` N != 2 is a recorded difference. Both stated in the file header.
- S15 (Panasonic ROM on the board) and "our Z80 program in `sim/machine/`" (read ID, read, write a sector) are not written: the latter needs the integrated top (`msx_top` with the face wired through `msx_secbuf`), which does not exist before the merge of R4a.
