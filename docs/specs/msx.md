# Spec: MSX and Sony HitBit core (`cores/msx/`)

**Status:** PROPOSED (2026-12-17). Nothing built yet. The questions in section 3 are asked to Alex first, one at a time.

**Origin:** Alex, 2026-12-17 (translated): "Note this down as a test project for the SDK:
https://github.com/opengateware/computer-msx. Build the possible Sony HitBit and MSX computers as FPGA, not in the MultiCore folder but in
separate sessions, like GameBoy. ... MiSTer has cores too, experimental ones, put them into the spec. ... Here is
https://github.com/MiSTer-devel/MSX_MiSTer, the MiSTer stuff."

**What this repository is:**
- A fork of `trx64-mc/core-example`, like `Jondalar/TRX64U-MC-GameBoy`. It was set up on 2026-12-17 as a clone of core-example main
  `c7ab838` in `~/Development/TRX64U-MC-MSX`, with the remote `upstream`. There is no `origin` yet and no GitHub repository.
- It is a test project for the SDK and the fork kit (MultiCore T321). Whatever the SDK or core-example lacks is reported to MultiCore
  as an issue, or built there on a branch that the MultiCore coordinator reviews and pushes, as the GameBoy session does.

**Start here:**
1. Read `docs/upstream/fork.md` and `docs/upstream/core-guide.md`. Read the GameBoy fork's spec
   (`~/TRX64U-MC-GameBoy/docs/specs/gameboy.md`): it walks the same path, from a DDR2 cartridge port to saves and the menu.
2. Ask Alex the questions of section 3, one at a time. Record each answer, quoted, in section 3.
3. Then build in the order of section 5.
4. Context rule: past about 250k tokens of context, finish the step, commit (own paths only), write a hand-over (done, next step, paths,
   open points) and stop.

---

## 1. The machines and the sources

### 1.1 Sources read on 2026-12-17

| Source | What it is | Licence | Use here |
|---|---|---|---|
| [MiSTer-devel/MSX_MiSTer](https://github.com/MiSTer-devel/MSX_MiSTer) `0aac8a51` (2026-12-16) | Molekula's former MSX1_MiSTer, renamed and grown into one core configured at run time. It covers MSX1, MSX2, MSX2+, turbo R and the 1chipMSX with 256 machine definitions, all 37 Sony models among them (`tools/CreateMSXpack/Computer/Sony/`, counted). README: WIP. It is MiSTer's official MSX core now (`MSX_20261212.rbf`). `MiSTer-devel/MSX1_MiSTer` forwards to it | Repository GPL-3.0. Per file: Molekula GPL-3.0-or-later; jt49/jt51 GPL-3; TC8566AF GPL-3.0-only; T80/TV80 BSD-style (tv80n MIT); vdp18 BSD-style; IKAOPLL BSD-2. **ESE licence** on the V9938/V9958 (`rtl/peripheral/VIDEO/VDP/*`, 14 files), `scc_wave.sv`, `eseRam.sv`, `megaram.sv`, `ocm.sv` and `rtc.sv` (checked: `grep -l commercial`) | **the source** (D1) |
| [opengateware/computer-msx](https://github.com/opengateware/computer-msx) `0ee7a742` (2024-11-12, the only commit) | Molekula's MSX1_MiSTer as of 2022 on the Analogue Pocket. One fixed machine after the Philips VG8020/00: C-BIOS, 64 KB RAM, two cartridge slots, TMS9918 (vdp18), YM2149. No disk and no cassette in its menus | GPL-3.0-or-later; ESE on `rtl/cart/scc_wave.vhd`, `rtl/cart/ram.vhd`. It embeds the Philips VY-0010 disk ROM (`rtl/rom/vy0010.mif`) | reference: an older state of the same code |
| [MiSTer-devel/MSX-old_MiSTer](https://github.com/MiSTer-devel/MSX-old_MiSTer) (archived 2026-12-02) | Sorgelig's port of KdL's OCM-PLD 3.4.1: one machine, the 1chipMSX (MSX2+ class, V9958). Everything in SDRAM. Its nightly MiSTer-unstable-nightlies/MSX_MiSTer is measured at 29,944 logic cells on the Cyclone V, with MiSTer's `sys` | ESE (MSX-SYSTEM3) on nearly all of `rtl/` | not used: archived, superseded |
| [muhanpong/MSX1_MiSTer](https://github.com/muhanpong/MSX1_MiSTer) (fork of MSX_MiSTer, pushed 2026-12-07) | experimental "MSX2++": HRA!'s V9968 VDP (4 MB VRAM), Geo3D, MSX-AUDIO, a Y8960 cartridge; branches for V9990 and NextZ80. Needs SDRAM (128 MB recommended) | GitHub: GPL-2.0. README: V9968 "no commercial use without permission", Geo3D MIT | later (section 6) |
| [uiterlix/MiSTeR-NMS8245](https://github.com/uiterlix/MiSTeR-NMS8245) (created 2026-12-16) | experimental, Philips NMS 8245 only (MSX2): T80, its own V9938 written after openMSX, WD2793. README: "block RAM was 98% used", the cartridge from SDRAM within 9 clocks of MREQ | no LICENSE file; `v9938.sv` header GPL-2.0-or-later | the only V9938 without the ESE clause; a fallback for Q1 |
| MSX1FPGA ports (fbelavenuto/msx1fpga GPL-3.0; MiSTer and MiSTeX ports 2022-2025) | MSX1 | GPL-3.0 plus OCM (ESE) parts | not used |
| [cbios/cbios](https://github.com/cbios/cbios) (pushed 2026-12-12) | C-BIOS, a free MSX1/2/2+ BIOS. It runs cartridges. Since 0.33 it boots MSX-DOS 1 from a WD2793 disk, since 0.32 it handles cassette, since 0.31 mouse. **No MSX-BASIC** | BSD-2 | the BIOS that ships (Q3) |

Related, not MiSTer:
- **ohrz/fpga-mister** (GPL-2.0, Zynq, Vivado) [their measurement]: `emsx_top` is 6,374 LUT and 10.5 RAMB36 out of context, the VRAM pages in BRAM, other memory through a cache to DDR with a "pacer" that stalls the core's clock enable on a miss and catches up. This is the pattern for our DDR2 (P4).
- **msxinart** (OCM on an XC7A35T, no licence) [their measurement]: 128 KB VRAM = 64 RAMB18; SCREEN 7/8 need the VDP's interleaved VRAM addressing (`vdp_graphic4567`).

Already in MultiCore: `cores/coleco` vendors T80, vdp18 and YM2149; `cores/zx` T80 and `ym2149.sv`. MultiCore ships non-commercial
licences already (`cores/atari800`, `cores/defender`; MultiCore `LICENSING.md`, `PROVENANCE.md`).

### 1.2 How MSX_MiSTer is built (code read)

- **The machine comes from files at run time.** A machine pack `<model>.msx` holds slots, blocks, devices and keyboard tables in 8-byte records
  with the ROM data inline. `tools/CreateMSXpack/createComp.py` builds it from `Computer/<Vendor>/<Model>.xml` plus ROM dumps matched by SHA1.
  A firmware pack `CART_FW_EN/JP.msx` holds the cartridge firmwares (FM-PAC, GM2, VY0010, MegaFlashROM SD, yrw801). `vampier.db` maps a
  cartridge's CRC32 to its mapper. The core's own loader (`rtl/memory_upload.sv`) reads them. MiSTer's ARM side only puts the files at fixed
  DDR3 addresses (`package.sv`).
- **Devices are build parameters** (`rtl/package.sv`): `N_OPLL=2`, `N_OPM=1`, `N_SCC=2`, `N_PSG=2`, `N_OPL4=1`, `N_TC8566AF=1`, and others.
  The core can be trimmed.
- **Memory.** System memory below `2^BRAM_WIDTH` (`BRAM_WIDTH = 18`: 256 KB, `package.sv:615`) is BRAM, the rest SDRAM
  (`system_memory.sv`, 4 channels). VRAM is 128 KB in BRAM. 213 of the 256 machines need no SDRAM; the largest pack (1chipMSX) is about
  8 MB.
- **Timing.** Core clock 21.477 MHz (6 x 3.58 MHz), SDRAM 85.909 MHz. The CPU path assumes a fixed SDRAM latency; there is no ready-wait on
  channel 1. `ext_wait` exists for devices.
- **Not implemented there** [README]: MSX-AUDIO, V9990, printer, paddles, light gun, RS-232, tape output, 1.44 MB/XSA/DMK disks.

### 1.3 The Sony HitBit models

All 37 openMSX Sony definitions are in MSX_MiSTer. File names and SHA1s: `docs/research/openmsx-sony-roms.txt`.

| Generation | Models | VDP | Notes |
|---|---|---|---|
| MSX1 | HB-10, HB-10P, HB-11, HB-20P, HB-55P, HB-75, HB-75D, HB-75P, HB-101, HB-101P, HB-201, HB-201P, HB-501P, HB-701, HB-701FD | TMS9918/9928/9929/9118/9129, T6950 | most with the 16 KB Personal Data Bank firmware; HB-701FD with a WD2793 drive; HB-11 needs more than 256 KB |
| MSX2 | HB-F1, HB-F1II, HB-F1XD, HB-F1XDmk2, HB-F5, HB-F500, HB-F500 v2, HB-F500P, HB-F700D/F/P/S, HB-F900, HB-F9P, HB-F9P Russian, HB-F9S, HB-G900AP, HB-G900D, HB-G900P, HB-T600 | V9938 | HB-F700x, HB-F900, HB-G900AP and HB-T600 have 128-512 KB mapper RAM (DDR2) |
| MSX2+ | HB-F1XDJ, HB-F1XV (Japan only) | V9958 | MSX-MUSIC, Kanji, MSX-JE (Halnote mapper, about 1 MB ROM) |

Sony features no source emulates: the HB-F1 speed controller, superimpose and S-Link (HB-701, HB-F900, HB-G900), the digitizer (HB-F900),
RS-232C (HB-G900), the modem (HB-T600), the tape deck (HB-501P), the RAM mirror of the HB-10P, the third slot of the HB-F500P, and the printer port.

### 1.4 What our board gives a core

- XC7A50T beside the host. In the GameBoy fork, host + example core measured 13,097 LUT and 26.5 of 75 block RAM tiles
  (`gameboy.md` section 1). That leaves about 19,000 LUT and 48 RAMB36 for the core.
- DDR2 behind a request/answer port with latency (GameBoy `rtl/gb_cartmem.v`).
- HDMI through the host's scaler.
- C64 keyboard, USB keyboard, USB pad, the two C64 joystick ports.
- Files on SD and USB through the app.

The arithmetic for MSX1 (from the sizes above, not measured): VRAM 16 KB = 4 RAMB36, RAM 64 KB = 16, BIOS and firmware 48 KB = 12.
- MSX1 fits in BRAM.
- MSX2/2+: the VRAM alone is 32 RAMB36, so main RAM, ROMs and cartridges must go to DDR2 (`BRAM_WIDTH = 0`).
- No Vivado number exists for MSX_MiSTer. P3 measures it first.

## 2. Parts

- **P1 Source and provenance.** MSX_MiSTer vendored pristine at a named commit, with checksums. Every module and its licence goes into
  `PROVENANCE.md`, `LICENSING.md` and a `NOTICE`, the ESE terms quoted. No ROM in the tree: the VY-0010 and other ROM files of the sources
  stay out.
- **P2 The machine runs.** Z80, slots and subslots, memory mapper, PPI, PSG, VDP (TMS99xx and V9938/V9958), RTC, the MSX-Engine (S1985),
  interrupts, PAL and NTSC.
- **P3 Fit.** LUT, block RAM, DSP and timing on the XC7A50T beside the host, from Vivado's reports. Measured first, with the devices the
  machine set of Q2 needs.
- **P4 Memory in DDR2.** Main RAM above BRAM, ROMs and cartridges in the DDR2. The core waits on a late answer: `ext_wait` or a clock-enable
  pacer (section 1.1, ohrz). A bench shows that the machine's result does not change with the latency.
- **P5 Machines and ROMs.**
  - The app builds a machine from MSX_MiSTer's XML definitions and the user's ROM files. ROMs are found in the core folder's `roms/` under
    openMSX's file names (as the Commodore cores take VICE's names, MultiCore T289) and by SHA1.
  - A machine whose ROMs are missing says which file is missing.
  - C-BIOS runs without any user file (Q3).
- **P6 Cartridges.** `.ROM` files in two slots, mapper from the CRC database or chosen in the menu; cartridge SRAM saved to the core folder's
  `saves/`; the firmware cartridges (FM-PAC with its SRAM, Game Master 2).
- **P7 Disk.** `.DSK` (720K, 360K) on the machine's FDC (WD2793 in Sony wiring, TC8566AF where the machine has it), read and write, written
  back to the file.
- **P8 Cassette.** `.CAS` playback (MSX_MiSTer has no recording).
- **P9 Picture.** 256 x 192 (TMS), up to 512 x 212/424 (V99x8), the border, PAL/NTSC, through the host's scaler.
- **P10 Sound.** PSG, SCC, OPLL (MSX-MUSIC) mixed to `audio_l`/`audio_r`.
- **P11 Input.**
  - The C64 keyboard and the USB keyboard drive the MSX matrix through the machine's keyboard table. Japanese machines need kana (Q5).
  - The C64 joystick ports and the USB pad give MSX joysticks with two buttons. A USB mouse gives the MSX mouse.
- **P12 Clock and battery.** The RP5C01 and S1985 backup RAM are saved to `saves/`. The clock reads the wall time (SDK `api->sys->wall_time`).
- **P13 Menu and media.**
  - The icon "MSX" in MultiCore's style.
  - Machine choice in F5, mount slots "Cartridge 1", "Cartridge 2", "Disk A" and "Tape", with "Persist medium mounts" and loading
    progress as in the GameBoy fork.
  - Reset and power cycle of the machine.
- **P14 Savestates.** As the last step, as in the GameBoy fork.

## 3. Decisions and the questions for Alex

The proposals below are the coordinator's (2026-12-17). Each becomes a decision only with Alex's answer, quoted here.

| # | Proposal |
|---|---|
| D1 | One core `msx`, from MSX_MiSTer. The machine is chosen at run time, as MiSTer does. opengateware is the same code at an older state, so it is not used. |
| D2 | A large core on core-example (MultiCore ADR-0065), one `.cor`. A second build variant only if P3 shows that MSX1 and MSX2+ do not fit one bitstream. |
| D3 | Accept openMSX's ROM file names beside the SHA1 lookup (the rule of MultiCore T289, transferred). |
| D4 | Provenance as in MultiCore: every source and licence named. If an author objects, their code goes. |

Questions, in this order:
- **Q1 Licence.** The V9938/V9958 of MSX_MiSTer, its SCC and its RTC are under the ESE terms: no sale and no commercial use without written
  permission. MultiCore ships such terms already (atari800, defender). Take them with a `NOTICE`? The alternative for MSX2 is uiterlix's
  V9938 (GPL-2.0-or-later, two days old, no V9958).
- **Q2 Machine set.** Which machines first?
  - Proposal: all Sony models (MSX1, MSX2, MSX2+), the C-BIOS machines, and every other MSX1/2/2+ definition that runs on the same devices.
  - turbo R (R800, needs a cache) and the 1chipMSX come later.
  - The Sony features of section 1.3 that no source has stay out.
- **Q3 C-BIOS in the core.** C-BIOS (BSD-2) built in, so the core starts without any ROM file (as the GameBoy fork built in SameBoy's boot
  ROM, its D7)?
- **Q4 Repository.** `Jondalar/TRX64U-MC-MSX`, public, as the GameBoy fork? The build session creates it with `tools/new_core.py msx --repo ...`.
- **Q5 Japanese keyboards.** Kana on a USB keyboard only, or a C64 key layout too?
- **Q6 The cartridge database.** `vampier.db` is built from romdb.vampier.net. May its data go into the core, or does the user put it into
  the core folder?

## 4. Scenarios

Test programs are ours, C-BIOS, or ones whose licence allows it (named per program, licence file beside it). Commercial software and
Sony ROMs are hand steps with Alex's files.

| # | Part | Scenario | Test |
|---|---|---|---|
| S1 | P1 | The vendored tree equals the upstream commit (checksums). `NOTICE`, `PROVENANCE.md` and `LICENSING.md` name every module and licence. No ROM file is in the tree | lint (a check script); one changed vendored byte turns it red |
| S2 | P2 | C-BIOS MSX1 and MSX2 reach their start screen on an ideal memory. A Z80 test program of ours runs to its pass signature | `cores/msx/sim/` bench, frame hash |
| S3 | P3 | The core's bitstream routes with WNS >= 0. LUT, block RAM and DSP are read from `utilization.rpt` | the builder's report; red when a number is over |
| S4 | P4 | With RAM and ROM in the DDR2 model and its latency, the C-BIOS boot and the test program give the same memory dumps and frame hashes as the ideal memory. The held share of clocks is reported | bench |
| S5 | P5 | A machine built from its XML and a set of test ROM files places every block in its slot, page and subslot, as the XML says. A missing file is named in the message | app host test |
| S6 | P6 | A generated cartridge with its bank number in each bank reads back right for each mapper. The SRAM of an ASCII8-SRAM cartridge is written to `saves/` after a change, and only then | bench and app test |
| S7 | P7 | A `.DSK` made by our tool: C-BIOS boots MSX-DOS 1 from it on the WD2793 (Sony wiring), reads a file and writes one. The file on SD changes only after a write | bench and app test |
| S8 | P8 | A `.CAS` of ours loads with C-BIOS's cassette loader | bench |
| S9 | P9 | TMS screen 2 and V9938 screens 5, 7 and 8 test pictures (ours) give their reference hashes, PAL and NTSC | bench |
| S10 | P10 | PSG, SCC and OPLL each show their tone at the audio port; muted is silent | bench |
| S11 | P11 | Every key of the C64 keyboard and the USB keyboard sets its row and column in the matrix of the international table. The joystick and mouse bits arrive at the PSG ports | bench and app test |
| S12 | P12 | The RTC keeps its registers across a restart of the core, and its time advances by the time it was off | app test, board |
| S13 | P13 | On the board: the machine choice, both cartridge slots, the disk and the tape mount, "Persist medium mounts" and Reset work as in the GameBoy fork | board, with a photo |
| S14 | P14 | A savestate taken and restored gives the same RAM, VRAM and register dump | bench |
| S15 | all | On the board, with Alex's files: an HB-75P with its Personal Data Bank, an HB-F700P booting a disk, an HB-F1XV with MSX-MUSIC, a MegaROM game with SCC; picture, sound, keys, joystick, a save across a restart | hand step, with a photo |

## 5. Order

1. **Fork path.** As GameBoy's step 0: `new_core.py msx`, the GitHub repository (Q4), the pipeline green, a pre-release `.cor`, the example
   picture on the board.
2. **P3 first.** Vendor P1, trim the devices to Q2's set, run Vivado on the builder and read the numbers. The numbers decide D2.
3. P2 and P4 (benches S2 and S4), then P5 to P13, then P14. The board steps go to Alex in one session (MultiCore practice: board sessions
   bundled).

## 6. Later, and out

Out until decided otherwise:
- turbo R and the 1chipMSX (Q2);
- muhanpong's V9968, V9990 and MSX-AUDIO;
- the Sony features no source emulates (section 1.3);
- MIDI, OPL4/MoonSound, OPM;
- tape recording.

Each line moves into scope only by a decision with Alex.
