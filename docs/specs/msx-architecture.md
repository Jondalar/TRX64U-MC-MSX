# MSX core: architecture and work breakdown (`cores/msx/`)

**Status:** PROPOSED by the Architect, 2026-12-17, revised the same day after the review `docs/specs/msx-architecture-review.md`
(dispositions in section 10). Input to `docs/specs/msx.md` (D1-D4, Q1-Q6). Revised 2026-12-18 with the first measurement: fit in 6.1 and 6.5,
decision order in 8, packages in 9; again the same day with the measured lever run (`bit-msx-a52f6a4a052852f6`): 6.1, 6.5.1-6.5.4, 7, 8, 9;
and after the fit review `docs/reviews/fit-review.md` (dispositions in section 10): N1 in a fixed form, both routing lines, the rewrites'
ranges, option G, the two-step path.
**Evidence:** file:line of code read. Upstream paths are MSX_MiSTer `0aac8a51d36db9fb8ea3cf8cafa68131946982bb` (`rtl/...`, `tools/...`,
`MSX.sv` at its root), host paths this fork's (`blocks/host/...`, `tools/...`, `ci/...`), SDK paths the pinned 0.6.5 (`.sdk/trx64-sdk-0.6.5/...`).
The step-1 Vivado entry `bit-msx-47b268e228b57685` (`reports.tar.gz`) was read for the measured baseline. Comments are not evidence;
section 11 lists those found wrong.

## 0. The five choices that shape everything

1. **The boundary is `msx_system`** (`rtl/msx_system.sv:21`), held by a SystemVerilog shell `rtl/msx_top.sv` under `layer2_msx.v`.
   Upstream files are vendored unchanged; the few changes we need are patched copies with a `.diff` each (14 changed copies, 1.3;
   each carries its modification notice, 1.4), the trim is our copy of `package.sv` plus stub modules.
2. **One clock, 21.477273 MHz exact, from the free fifth MMCM**, and the machine on a **BUFGCE-gated copy** of it. A cache miss stops the
   whole machine; it never sees a latency (3.3). Two overrides open the gate while the menu freezes: a load (machine in reset) and the
   SRAM save window (4.5).
3. **VRAM in block RAM, all other system memory in DDR2** (`BRAM_WIDTH = 0`) behind a 16 KiB 2-way write-through cache on `c_*`, with
   write-combining. The staging port is upstream's `ddram.sv`, unchanged, on the machine clock, behind an Avalon adapter (3.5).
4. **The app is MiSTer's ARM side**: it builds the machine and firmware packs in DDR2 staging and downloads them as `ioctl_download`
   does; it speaks Main_MiSTer's NV protocol on `hps_ext_*` and serves every block device (FDD, SRAM) from the SD card (4.5).
5. **Measured: no variant fits as upstream wrote it, not even MSX1** (6.1, 6.5). The levers that lose nothing (measured; N1 in its fixed
   form, estimated) leave MSX1 1.3k and MSX2/2+ 4.2k-6.1k LUT over the best routed total at the middle of the range; every MSX2/2+ option
   needs our own, smaller implementations of upstream parts (6.5.3) and lands above the 80 % line. The option is Alex's (6.5.4).

---

## 1. P1: source and provenance

### 1.1 Two trees: RTL inside the bitstream key, everything else outside

The key covers all of `cores/msx/` except `app/**`, `sim/**`, `logo/**`, `core.toml` (`ci/keys.py:38-41`). So:

- **`cores/msx/vendor/msx_mister/`** (in the key): only the RTL that is compiled, at its upstream relative path.
- **`cores/msx/app/data/msx_mister/`** (outside): machine XMLs, `createComp.py`, `createDev.py`, `tools.py`, `*.json`, `Extension/CART_FW_{EN,JP}.xml`,
  `tools/CreateCRC/{vampier.db,createDB.py,romtypes.json,mappersOverride.txt}`, the 19 C-BIOS 0.34 ROMs, the upstream `LICENSE`.
- **`cores/msx/app/data/`**: `NOTICE`, `ESE-NOTICE`, `CBIOS-LICENSE` (C-BIOS's BSD-2 text from the C-BIOS project, not in MSX_MiSTer),
  `MANIFEST.sha256` (sha256 + size of every vendored file of both trees, the commit on line 1). Our tools: `cores/msx/app/tools/`.
- A DB refresh, an XML fix or a notice edit then moves no bitstream key.

| Group (`vendor/msx_mister/rtl/...`) | Files | Licence (headers read) |
|---|---|---|
| Machine | `msx_system.sv` (vendored pristine, compiled as patched copy, 1.3), `msx.sv`, `msx_cpu.sv`, `system_memory.sv`, `memory_upload.sv`, `msx_config.sv`, `nvram.sv`, `nvram_hps.sv`, `blockDevMux.sv`, `cfg_report.sv` (inside `ifdef MSX_CFG_REPORT`, `msx_system.sv:302`, not built), `clock.sv`, `lib/crc32.sv`, `lib/reset_sync.sv`, `package.sv` (pristine; compiled as our copy) | Molekula GPL-3.0-or-later; `crc32.sv` no header |
| Slots, mappers | `msx/msx_slots.sv`, `msx/msx_slots/{subslot,mappers}.sv`, `msx/msx_slots/mappers/*.sv` except the stubbed (1.3) | GPL-3.0-or-later; `megaram.sv` ESE |
| Devices | `msx/devices.sv`, `msx/sound_mix.sv`, `msx/devices/*.sv` except the stubbed | GPL-3.0-or-later |
| CPU | `peripheral/CPU/tv80.sv`, `tv80a.sv`, `tv80_alu.sv`, `tv80_mcode.sv`, `tv80_reg.sv` (the core is `TV80a`, `msx_cpu.sv:274`); **not** `tv80n.sv` | **Daniel Wallner's T80 licence** (BSD-style; "Redistributions in synthesized form must reproduce the above copyright notice", `tv80a.sv` header) |
| VDP | `peripheral/VIDEO/VDP/*.sv`, `peripheral/VIDEO/VDP18/*.sv` | VDP: ESE (14 files); `vdp_ram.sv` no header; `vdp_access_slots.sv` no header, "after openMSX" (`:1-4`): licence asked of upstream (1.4); VDP18 BSD-style (Arnim Laeuger) |
| Sound | `peripheral/SOUND/scc_wave.sv`, `.../jt49/hdl/**` + `LICENSE`, `.../ikaopll/src/**` (without `IKAOPLL_tb.sv`) + `LICENSE` | `scc_wave.sv` ESE; jt49 GPL-3.0; IKAOPLL BSD-2 (its `LICENSE`, modules without header) |
| Disk | `peripheral/FDC/package.sv`, `.../FDC/WD279x/*.sv`, `.../FDC/TC8566AF/*.sv`, `.../FDC/modem/*.sv`, `.../FDD/*.sv` | WD279x, FDD GPL-3.0-or-later; TC8566AF, modem **GPL-3.0-only** |
| Peripheral | `peripheral/{jt8255.v,keyboard.sv,ps2mouse.sv,rtc.sv,tape.sv,flash.sv,ddram.sv}`, `peripheral/UART/uart_rx.sv`, `peripheral/{kbd.mif,kbd_pc.mif}` | `jt8255.v` **MIT**; `tape.sv` **GPL-2.0-or-later**; `rtc.sv` ESE; `ddram.sv` GPL-3.0-or-later (Sorgelig); `uart_rx.sv` GPL-3.0-or-later; `ps2mouse.sv` no header, "after MSX-old_MiSTer ps2mouse.v" (`:1-2`): that file's licence is read in WP1; others GPL-3.0 |

`uart_rx` is vendored because `msx_system.sv:247` instantiates it; its input is tied idle.

### 1.2 Left out (never copied)

- MiSTer framework: `sys/`, `MSX.sv`, `MSX.qsf/qpf/sdc/srf`, `rtl/pll*`, `rtl/peripheral/sdram.sv`, `rtl/peripheral/bram.vhd` (Altera
  `altsyncram`), `rtl/led_overlay*`, `rtl/midi_port.sv`, `rtl/spi_divmmc.sv`, every `*.qip`.
- Out of scope (Q2): `peripheral/SOUND/{jt51,opl4}/**`, `msx/devices/{opm,ym2148,msx_midi,ocm,s1990,turbor_pcm,turbor_pause,systimer}.sv`,
  `peripheral/UART/` except `uart_rx.sv`, `msx_slots/mappers/{mfrsd,yamanooto,ocm_ipl,turbor_fdc,dram,eseRam}.sv`. `eseRam.sv` is the OCM's
  MegaSD (`mappers.sv:308-316`, enabled only by `ocm_megaSD_enable`); `ocm.sv` (ESE) is not in the tree.
- `tv80n.sv` (not instantiated; it names a `tv80_core` that does not exist), every test bench (`rtl/**/tb/`), every ROM-like file except
  the C-BIOS set (`tools/*/*.rom`, `ROM/ocm/`, `CreateKeyMap/*.bin`, `releases/*.rbf`). S1 refuses `*.rom|bin|dsk|cas|mx1|mx2|rbf`
  outside the C-BIOS list.

### 1.3 Changed copies, stubs, generated files

- **14 changed copies**, each with its `.diff`, each with a first line "Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): ...; see <name>.diff" (the diff carries it;
  `make_notice.py` writes the list of NOTICE from these lines). The two `tv80` copies are under Wallner's licence, not the GPL: their line is a plain modification notice without
  "GPL-3.0 section 5(a)" (WP2 fix check F2; `rtl/patched/tv80.sv` and `tv80_mcode.sv` still carry the GPL wording and are corrected with their diffs). The reasons are four: our parameters, three Vivado refusals, the shell's ports, a one-line fix.
  - `cores/msx/rtl/msx_package.sv`: `package.sv` with the parameters of 2.2, and the enum types in `package MSX_TYPES` (a package must not name `$unit`: Synth 8-10854).
    `N_OPLL` and `N_TC8566AF` follow `MSX_V_OPLL1` / `MSX_V_NO_TC` for the measurement variants (6.2). Both declare `package MSX`; only ours is in `rtl`.
  - `rtl/patched/fdc_package.sv` and its five users `receive.sv`, `transmit.sv`, `tc8566af.sv`, `wd279x_demodulator.sv`, `wd279x_modulator.sv`: `package FDC` becomes
    `FDC_PKG` (Xilinx has the primitive `FDC`: Synth 8-11475).
  - `rtl/patched/dev_latch_port.sv`, `dev_msx2_ram.sv`, `memory_upload.sv`, `tv80.sv`, `tv80_mcode.sv`: a bare `output` driven in an `always` block is declared `output logic`
    (Vivado refuses it; semantics unchanged). `memory_upload.sv` also: `mem_limit` counts no byte of block RAM when `BRAM_WIDTH` is 0 (`(1 << 0)` was 1 byte, so a byte at exactly 32 MiB passed `no_room`).
- `cores/msx/rtl/patched/msx_system.sv` (+ `.diff`), three changes:
  1. `:558` `.block_device(block_device_FDD[2*fi:2*fi+1])` becomes `.block_device(block_device_FDD)` (the slice of an interface array is
     the construct Vivado is most likely to refuse; with one FDC it is the whole array, `:44`). Guard: a generate-if that instantiates
     the missing module `msx_requires_n_fdc_1` when `N_FDC != 1`, which both Verilator and Vivado refuse (no reliance on `$error`).
  2. Three outputs: `nv_busy = nv_hold || nv_pause` (`:132`, `:449-450`), `upload_busy` (`:146`) and `nv_dirty` (from the patched
     `nvram.sv` below): the save window (4.5) and the load sequence (4.2) need them, and nothing else outside shows them.
  3. Only if a variant without the V99 is chosen (section 6): a VRAM parameter that builds `vram_lo` with 14 address bits and no `vram_hi`
     (`:385-400`; the TMS writes `we_lo` and reads `q_lo` only, `tms.sv:54-55,79`): 4 RAMB36.
- `cores/msx/rtl/patched/nvram.sv` (+ `.diff`): one output `nv_dirty = |flush` (`nvram.sv:221`, dirty owners that can be saved), so the app
  knows "something to save" without opening the gate (4.5).
- `cores/msx/rtl/stub/*.sv`: same module name and ports, idle outputs: `dev_YM2148`, `dev_msx_midi`, `dev_ocm`, `dev_s1990`,
  `dev_turbor_pcm`, `dev_turbor_pause`, `dev_systimer`, `dev_opm`, `dev_opl4` (`devices.sv:136,150,164,178,248,414,422,429,494`),
  `mapper_mfrsd`, `mapper_yamanooto`, `mapper_ocm_ipl`, `mapper_turbor_fdc`, `mapper_dram`, `mapper_eseRam` (`mappers.sv:111,173,276,294,308,329`).
- `cores/msx/rtl/msx_ram.sv`: `spram`, `dpram` with `bram.vhd`'s names and generics, inferred, one write port each (`dpram` as two processes: the one-process form is
  dissolved to registers by Vivado). `dpram_dif` is not built: no vendored file instantiates it. `cores/msx/app/tools/mif2mem.py` makes `rtl/gen/kbd.mem`, `kbd_pc.mem`; committed, regenerated and compared by S1.
- `cores/msx/measure/`: `variants.tcl` and `stub/*.sv`, idle versions of vendored devices for the OOC variants only (6.2); in no `rtl` list, so `sim/lint.sh` step 5 does not ask for them.
- P14 later adds patched copies the same way. The vendored tree itself never changes.

### 1.4 NOTICE, PROVENANCE, LICENSING

- `NOTICE`: upstream, commit, the groups of 1.1 with each licence, what was left out, every patched copy with its diff, the header-less
  files and how each is read. **Reproduced in full** (their binary clauses): the ESE terms (`ESE-NOTICE`, the Japanese text and the
  reference translation, `vdp.sv:5-56`), Wallner's T80 notice, IKAOPLL's BSD-2, Laeuger's VDP18 notice, jt8255's MIT, C-BIOS's BSD-2.
  These files go into the core folder through `.cor` record 8 and are linked from the release text.
- Each changed copy (1.3) starts with a dated modification notice (GPL-3.0 section 5(a)); the `.diff` carries it, so the check of 1.5 keeps the notice true. `NOTICE` lists the copies, generated from those lines (`make_notice.py --check` is in S1.5).
- Root `PROVENANCE.md`: one row per group; vampier.db: no data licence found, the source dump is not in the repository because it holds
  personal data (`tools/CreateCRC/README.md:139-140`), removed if the author objects (D4).
- Root `LICENSING.md`: licence per group (TC8566AF and modem are GPL-3.0-only); ESE parts no sale and no commercial use without
  written permission; BSD/MIT parts keep their notices; `tape.sv` is GPL-2.0-or-later. The ESE terms against GPL-3.0 §10/§12 in one
  bitstream: **decided 2026-12-18 (Alex, option a)**: distributed as MiSTer does, free and non-commercial, with the conflict stated
  openly in `NOTICE` (as MultiCore does with its CERN-licensed parts; section 8).
- **Open, before the release text is final:** `vdp_access_slots.sv` (no header; Molekula's file, slot tables generated from openMSX's measured cycle
  lists, logic his own; openMSX is GPL-2.0-only) is asked of MSX_MiSTer upstream; until answered it is read as GPL-3.0-or-later. Asking is an outward step: the orchestrator does it with Alex's OK.

### 1.5 S1

`ci/lint.sh core:msx` runs the app's host tests on GitHub too; `ci/` is upstream's. So S1 is `cores/msx/app/tests/test_vendor.cc`: the
manifest over both trees, no unlisted file in `vendor/` or `app/data/msx_mister/`, the ROM-name rule, the `.mem` regeneration, every
`.diff` applied to the vendored file equals our copy (compared by applying, not by diff text: the test applies the unified diff itself, fuzz 0 and offset 0, no `patch` needed;
every copy has a diff and every diff its copy). Controls: a copy with one byte flipped, a diff with one line changed, a copy without its diff, a diff without its copy, a diff naming no vendored
file, a hunk at another line: each fails. `sim/lint.sh` step 1 is the same check with `patch -F0`, run locally.

---

## 2. P2/P3: the machine, its trim, clocks, fit

### 2.1 What replaces MiSTer around `msx_system`

`msx_system`'s ports are interfaces, interface arrays and package structs (`msx_system.sv:22,44-45,64-67`); `tools/build_core.tcl:82`
reads a `.v` without `-sv` and `:84` reads `layer2` as plain Verilog. So `rtl/msx_top.sv` (SV) holds the interface instances, the patched
`msx_system`, `blockDevMux`, `clock.sv`, `ddram.sv`, and exposes flat ports; `layer2_msx.v` (Verilog) instantiates `msx_top` and our `.v` blocks.
The `rtl` list of `core.toml` names packages first (`FDC/package.sv`, `msx_package.sv`, `vdp_package.sv`, `vdp18` packages), each file
is read separately in list order (`build_core.tcl:81-83`).

| `msx_system` port (`msx_system.sv:22-80`) | MiSTer source | Ours |
|---|---|---|
| `clock_bus` | `pll` + `clock.sv` | `clock.sv` vendored unchanged on the gated clock (its power-up phases `:25-26` stay as upstream's benches see them); `clk_mem` = the same clock (`flash.sv:27` never uses it) |
| `rst_core_async`, `status[0]` | `RESET`, OSD | MMCM lock; CTRL reset hold (the app's `init`) drives `status[0]` |
| `status[127:0]`, `osd_status`, `status_menumask`, `info_req`/`info` | hps_io OSD | 16 bytes the app writes; `status[27]` held 0 (upstream's "Pause when OSD open", `msx_config.sv:103-104` -> `devices.sv:441`; our halt replaces it, and `osd_status` also feeds it); `status_menumask` (`:150-159`) and `info` readable; `info_req` latched in STATUS until read (`nv_saved`, `:162`); `osd_status` and `status[38]` driven by the save window (4.5) |
| `ps2_key`, `ps2_mouse`, `joy[2]` | hps_io | `rtl/msx_input.v` (P11) |
| `ioctl_download/index/addr`, `sdram_sz` | hps_io | registers (3.5); `sdram_sz` = 32 MiB, value 1 (`memory_upload.sv:164-167`; with `BRAM_WIDTH = 0` the limit is 32 MiB + 1 byte, harmless) |
| `rtc[64:0]` | hps_io RTC | registers from `wall_time` (P12) |
| `hps_ext_*` (`:481-496` to `nvram_hps`) | Main_MiSTer `support/msx` on EXT_BUS | **EXT port** in `msx_regs`: 16-bit `io_din`, strobe, enable, `io_dout`/`dout_en` readback, machine side on `msx_clk`, CDC by toggles; the app plays the protocol (4.5) |
| `block_device_FDD[2]`, `block_device_NV[3]`, `img_*` | hps_io SD sector protocol | `blockDevMux.sv` vendored; its hps side to `rtl/msx_hps.v`, a sector service through a DDR2 sector buffer (4.5, P7) |
| `video_bus` | video mixer | `rtl/msx_fbw.v`, RGB565 on `e_*`; publishes no frame while halted |
| `audio_L/R` | audio out | `rtl/msx_audio.v`; silent while halted |
| `memory_bus_sdram_ch1..3`, `wave_bus_sdram_ch4`, `cpu_*` hints | `sdram.sv` | `rtl/msx_mem.v` + `rtl/msx_ddr.v` (3.4); ch4 idle |
| `ddram` byte port | `ddram.sv` on the core clock (`MSX.sv:602`) | `ddram.sv` unchanged on `msx_clk` + `rtl/msx_avl.sv` (3.5) |
| `uart_*`, `tape_adc`, `ext_SD_card_bus`, `led*`, `pause` (output) | MIDI, ADC, SD | idle / into STATUS |

### 2.2 The trimmed device set

`msx_package.sv` (our copy of `package.sv:615-637`), the full-scope set that P3 measures first:

| Parameter | Upstream | Ours | Why |
|---|---|---|---|
| `BRAM_WIDTH` | 18 | **0** | 3.1 (`system_memory.sv:42-43`: `in_bram` false, `:214` no BRAM) |
| `N_OPLL` | 2 | 2 | machine MSX-MUSIC (15 MSX2+) + FM-PAC; 1 is a lever (6) |
| `N_OPM`, `N_OPL4` | 1, 1 | 0, 0 | Q2 |
| `N_SCC` | 2 | 2 | SCC cartridges in both slots; 1 is a lever |
| `N_PSG`, `N_MEM_MAPPER` | 2, 2 | 1, 1 | second copies only for Yamanooto / MFRSD (`CART_FW_EN.xml:94,287`) |
| `N_DAC`, `N_LATCH_PORT`, `N_RESET_STATUS`, `N_FDC`, `N_TC8566AF` | 2, 3, 1, 1, 1 | same | |

`dev_ciel_turbo` stays (shares `matsushita.sv`); the pack never enables CIEL_TURBO, OPM or YM2148 (4.1). R800 logic in `tv80a`/`msx_cpu`
stays until a lever removes it (6).

**Census of the 252 in-scope definitions** (`python3 -I` over the XMLs; the reviewer's count agrees): MSX1 131 (TMS99xx, PSG, PPI, WD2793 7,
KANJI 3, LATCH_PORT 2); MSX2 102 (V9938, RTC 90, MEM_MAPPER 65, WD2793 59, S1985 35, KANJI 22, RENSHA 3, MATSUSHITA 2, KANJI12 2, TC8566AF 2);
MSX2+ 19 (V9958, OPLL 15, RESET_STATUS 17, WD2793 7, TC8566AF 6, MATSUSHITA 6, RENSHA 7, KANJI 9, S1985 2, CIEL_TURBO 1). No MSX2 has OPLL.
TC8566AF: FS-A1F, FS-A1FM, FS-A1FX, FS-A1WX, FS-A1WSX, PHC-70FD, PHC-70FD2, AX370. Every CPU Z80, `cpu_frequency` 0.

### 2.3 Clocks

| Clock | Source | Frequency | Holds |
|---|---|---|---|
| `msx_free` | fifth MMCM (host: `top.v:180,208,234`, `hdmi_out.v:107`; step-1 `utilization.rpt:167` MMCME2_ADV 4/5) from `cpu_clk`, DIVCLK 5, MULT_F 47.25, CLKOUT0_DIVIDE_F 44 (PFD 20, VCO 945 MHz), BUFG | 21.477273 MHz (0 ppm to 6 x 315/88) | cache lookup, miss handling, the gate logic, save window FSM |
| `msx_clk` | BUFGCE of the same output, CE = `run` (3.3) | same, gated | all of `msx_top`, the capture sides of writer/audio/input/sector service/EXT port, `ddram.sv` + the adapter's machine side |
| `ui_clk` | host, 75 MHz (`ddr2_lean.v:75-77`) | | `msx_ddr`, the adapter's and writer's DDR2 sides |
| `cpu_clk` | host, 100 MHz | | register window, JTAG read |
| `mclk` | host, 12.2887 MHz, `audio_sample_en` 48.003 kHz | | audio output |

MMCM per core-guide: `RST = cpu_rst`, domain in reset until `LOCKED`, a status bit. `msx_free`/`msx_clk` are one clock for timing; the MMCM
output is its own asynchronous group in `cores/msx/msx.xdc` (as `gameboy.xdc`). BUFGCTRL 16/32 used (`utilization.rpt:165`), we add 2.

### 2.4 Fit: the estimate (replaced by P3)

Measured baseline, step-1 entry (read): **host + example 13,236 LUT** (`utilization.rpt:35`), 17,212 FF, 26.5 tiles = 19 RAMB36 + 15 RAMB18,
of which the example holds 2 RAMB36 (`vivado.log` final mapping: `l2/pixw/lb_reg` 128 x 128), so **the host holds 17 RAMB36 + 15 RAMB18**;
35 DSP (`:121`); WNS +0.084 ns. The highest total that ever routed here: 87.27 % = 28,450 LUT (C128, T142); above ~80-85 % routing is luck.

| Block | LUT | Basis |
|---|---|---|
| host + example | 13,236 | measured |
| our glue, net of the example's it replaces (registers, writer, hub, cache, adapter, sector service, EXT port, input, audio) | +1,500 .. 2,500 | NES glue 1,569 (T142), ZX glue 2,667 (T116) |
| `TV80a` + `msx_cpu` | 2,700 .. 3,300 | reviewer's yosys: TV80a 2,639 LUT, 1 DSP |
| ESE V9938/V9958 | 2,000 .. 3,000 | bounded by OCM's whole `emsx_top` 6,374 (ohrz) |
| `vdp18` | 600 .. 1,000 | |
| IKAOPLL x2 | 2,200 .. 2,400 | reviewer's yosys: ~990 LUT + 137 SRL16, 3 DSP each |
| jt49, SCC x2, DAC x2, `sound_mix` | 1,100 .. 1,700 | jt49 yosys 301 |
| WD2793 + FDD + modem | 1,500 .. 2,500 | |
| TC8566AF | 1,500 .. 3,000 | 4,520 lines |
| `memory_upload` + CRC | 1,500 .. 2,500 | tables with one write each (`memory_upload.sv:220-226`; their `ramstyle = "MLAB"` is Altera's and Vivado ignores it) |
| slots + 30 mappers, other devices, keyboard, mouse, nvram, nvram_hps, blockDevMux, tape | 4,800 .. 7,600 | |
| **total** | **32,600 .. 42,700** (100-131 %) | core side 19,400 .. 29,500 against 15,214 of headroom to the best routed total |

15,214 = 28,450 - 13,236 is headroom to the best routed total, not what has routed beside a host: the C128 put ~17.0k beside an 11.4k
host (T142). The total is the ceiling. My first version (35-51k) counted the example's glue twice and IKAOPLL high. The conclusion holds and is stronger: even the low end is
~4,200 LUT above anything that has routed. DSP: 35 + ~10 of 120, no limit.

**Block RAM** (tile = 1 RAMB36 or 2 RAMB18):
- Host 17 RAMB36 + 15 RAMB18. If every host RAMB18 sits alone in a tile, **43 whole tiles** remain for RAMB36 and 15 halves for RAMB18;
  if they pair up, 50 whole tiles. So 50.5 tile-equivalents are left, of which only **43 whole tiles are certain**.
- **Measured, WP2 (OOC `msx_top`, `d8ef0b8`): 36 RAMB36 + 17 RAMB18**, not 42 + 4-9. The RAMB36: VRAM 32, track buffer 2, `pc_rom` 2. The 17 RAMB18: IKAOPLL `logsinrom` and
  `exprom` (2 + 2 per OPLL = 8 with `N_OPLL = 2`), `jt49_exp` (1), and `matsushita`, `rtc` `ram_v`, `kbd_ram`, `chr_ram`, the V99 FIFO and two sprite line buffers, nvram's buffer.
  Plus the shell (not built yet): cache data 4 + writer line buffer 2 RAMB36, tags 1 RAMB18. With the host's 17 RAMB36 + 15 RAMB18:
  **59 RAMB36 + 33 RAMB18 = at least 76 tiles of 75, even if every RAMB18 pairs with another (the flat core pairs across host and core). The full set is over by one tile**;
  the earlier "fits with one whole tile spare" was wrong (it missed 8 RAMB18). With `N_OPLL = 1`: 29 RAMB18, 73.5 tiles at best; whole tiles for RAMB36 are 43 of the 75 only if the host's RAMB18 sit alone.
- Lever N3, measured (6.5.2): `rom_style` distributed on the IKAOPLL ROMs and `jt49_exp`. As an XDC property it matched no cell; as an
  attribute in patched copies of `IKAOPLL_op.v` and `jt49_exp.v` it gives -5 RAMB18 for +82 LUT with one OPLL, -9 RAMB18 with two (`full_nl`).
- Levers: a direct-mapped 8 KiB cache (512 x 128 = 2 RAMB36, saves 2); an 8 KiB 2-way cache saves nothing (256 bits wide = 4 RAMB36 at any
  depth); 16 KiB needs at least 4 RAMB36 by capacity (131,072 bits > 2 x 36,864). Keyboard character mode (`pc_rom`) saves 2. An MSX1
  variant needs 16 KiB VRAM (4 RAMB36), saving 28.

### 2.5 P3: how the per-block numbers are produced and published

A green builder run publishes `timing.rpt`, `utilization.rpt`, `route_status.rpt`, `wns.txt` (`ci/bits.py:36`) and `vivado.log`
(`reports.tar.gz` of the step-1 entry); `build_core.sh:87` copies no hierarchical report, and `utilization_hier_synth.rpt`
(`build_core.tcl:94`) stays on the builder. A failed run publishes what it left as `bitlog-*` (`docs/upstream/pipeline.md:100`).

**Chosen: our own `cores/msx/build.tcl`** (fork-owned path; `build_core.sh:76-77` takes it before `tools/build_core.tcl`):
1. **Measurement variants first, out of context.** For each entry of `cores/msx/measure/variants.tcl` (a name, a file list delta and
   defines: `full`, `msx1`, `msx2`, `msx2_wd`, `msx2_tc`, `full_opll1`, `msx2_wd_opll1`, `no_r800`, ...): `create_project -in_memory`, read
   the list, `synth_design -mode out_of_context -top msx_top`, `report_utilization -hierarchical -hierarchical_depth 10`, `close_project`.
   Each table is `puts` into `vivado.log` **before** the flat flow starts. Five to eight variants of ~20k LUT add an estimated 40-80 min to
   the 180-min limit (`trx64.toml` `[vivado] timeout_minutes`); the list is cut if the first run shows otherwise.
2. **Then upstream's flow unchanged,** sourced at global level (`source ../tools/build_core.tcl` at the top of `build.tcl`, a top-level
   `catch` around it; not inside a proc: `build_core.tcl:18-20` sets `bdir`, `stop` as globals and `impl_pass` reads `$::stop`, `:106`).
   It ends without `exit` and `return`s at `TRX_STOP synth` (`:96`).
3. **After it:** the flat design's `report_utilization -hierarchical` (which also gives the host's own blocks: JTAG debug master,
   network) and the OOC tables are appended to `$bdir/utilization.rpt`; on an error the error is raised again so the run stays red.

**The variant the flat flow builds moves the key.** Only `blocks`, `features`, `defs`, `rtl`, `layer2_extra` of `core.toml` are key fields
(`ci/keys.py:35`); any other field, or `build.tcl` reading the staged `core.toml`, moves no key, and `ci/builder_bits.sh:21` answers "in
the cache already". So a variant is named by `defs` (`MSX_V_<name>`, reaching Vivado as `TRX_DEFS`, `build_core.sh:83`) plus its `rtl`
delta (stubs in the list); `build.tcl` takes the variant from `$::env(TRX_DEFS)`; `measure/variants.tcl` lies under `cores/msx/` (keyed).

**Where the numbers arrive.** The flat flow builds the variant most likely to route, but at the middle of 6.2 even `msx1` is ~2,200 LUT
over, so a red run is planned for:
- green: the entry `bit-msx-<key>` (`bits.py:129-135`: `utilization.rpt` with the appended tables, `vivado.log.gz`), read with
  `gh release download bit-msx-<key> -R Jondalar/TRX64U-MC-MSX`;
- red (place, route or WNS < 0: `build_core.sh:90-94`; `builder_bits.sh:23` then stops before `bits.py stage`): the builder's pre-release
  `bitlog-msx-<key>-<n>` in this repository with `vivado.log.gz` and the reports (`docs/upstream/pipeline.md:99-104`); the status
  `builder/bits-msx` links it. The OOC tables are in that log because they are written before the flat flow. This channel has never been
  used in this fork: if a red run leaves no bitlog, the fallback is a run whose flat flow builds the example's picture path (a define
  `MSX_V_MEASURE` in `layer2_msx.v` that leaves `msx_top` out), which routes as step 1 did, with every MSX number from OOC.

**First Vivado contact in WP2, not WP4.** `build.tcl` starts in WP2 with one OOC entry (`full` against `msx_top`) and the unchanged flow on
the example's layer2 still in place, so the run stays green (step 1 took 5 min 13 s, synthesis 2 min 46 s) and Vivado's verdict on the
shell, the interface-array ports (`msx_system.sv:44-45`) and the packages comes before WP3 builds on them.

**The OOC half of WP4, built (2026-12-18, pulled ahead of WP3 by the orchestrator).** `build.tcl` measures `full` first (as in WP2), then every `variant <name> {defines} {rtl entries left out} {files added}` of
`cores/msx/measure/variants.tcl`: `msx1`, `msx2_wd`, `msx2_tc` (each `N_OPLL = 1`). A define is `MSX_V_OPLL1` (`N_OPLL = 1`) or `MSX_V_NO_TC` (`N_TC8566AF = 0`), read by `rtl/msx_package.sv` (its `.diff` carries the `ifdef`s) and given to
`synth_design -verilog_define`; a device that a variant removes is replaced by an idle module of the same name and ports in `measure/stub/` (the not-enabled output values of the original). Each variant prints
`=== VARIANT <name>: LUT .. FF .. RAMB36 .. RAMB18 .. DSP .. BRAMtiles ..`, its summary and its hierarchical table into `vivado.log` and `utilization.rpt` (and `utilization_ooc_<name>.rpt`), and a
`=== VARIANT TABLE` of all of them. A variant that does not synthesize makes the run red after the flat flow. Everything under `cores/msx/measure/` is keyed, so the builder runs it. The flat flow is untouched.
`sim/lint.sh` step 6 elaborates each variant with Verilator, with a control (the same without its stubs fails) and checks that the defines reach the package. **The lever run, built (2026-12-18).** `variants.tcl` has the optional fifth field (XDC files, `read_xdc` before `synth_design`); 14 lever variants more (17 in all); `MSX_V_SCC1` in `msx_package.sv`;
`measure/lever/` holds `tv80_reg.sv` (N1), `msx_cpu.sv` (N2), `fdc.sv` (N4 WD), `tc8566af.sv` (N4 TC + N5) as copies of the vendored (or patched) file with a `.diff` to the vendored original and the dated first line,
and `rom_style.xdc` (N3); `measure/stub/` gains `tape`, `flash`, `keyboard`, `fdd`. `app/tests/test_vendor.cc` S1.7 checks the lever copies like `rtl/patched/` (with controls); `sim/lint.sh` step 6 elaborates all 17 variants, each with a
control, checks the lever copies' first line, the XDC names and that nothing of `measure/` is in the `rtl` list. Where the build differs from the plan of 6.5.2:
- The host switches are **not** a `core.toml` change. After the flat flow `build.tcl` sources `tools/build_core.tcl` three more times (`TRX_STOP=synth`, own `TRX_BUILD`): no JTAG debug master, `NO_NET`, both. The published bitstream and its key
  are the flat flow's; no second push. The flat flow's post-route hierarchy (depth 4) and the synthesis hierarchies (depth 8) of all four go into `utilization.rpt`. A failed pass does not turn the run red.
- `features = ""` would **not** have switched the JTAG master off: an empty `features` means the default `jtag` (`build_core.tcl:36-37`). Any non-empty list without `jtag` does (the passes use `none`). For N6 in a release build the field must be set to such a value.
- The TC lever forces `MF` (the command's MFM bit) to 1 in every command; it does not add the "FM command answers no data" reply, a few LUT. N5 ties units 2 and 3 off inside `tc8566af.sv` (busy 0, seek error, no step), not through `readyv`.
- N3: the first lever run (50231085861, entry `bit-msx-eec52120e5577abf`) did not measure it: Vivado 2024.1 takes no `foreach`/`puts` in an XDC file (Designutils 20-1307), so `rom_style.xdc` did nothing (`msx2_wd_rom` = `msx2_wd` -21 LUT, RAMB18 still 13). The XDC is now three plain `set_property ROM_STYLE` lines (`msx2_wd_rom`), and `msx2_wd_rom_rtl` plus the four `*_nl` variants carry the attribute in patched copies of `IKAOPLL_op.v` and `jt49_exp.v` (`measure/lever/`, with diffs).


Rejected: a failing-on-purpose build as the plan (only one configuration per run); a pull request first (it would block P3 on upstream). Requested of core-example all the same, so every fork gets it: `tools/build_core.sh:87` copy and `ci/bits.py:36` `REPORTS`
gain `utilization_hier_synth.rpt` (section 12). Local checks before every push: Verilator `--lint-only` of the exact list
(`cores/msx/sim/lint.sh`), `tools/build_core.sh msx --stage-only`, `ci/lint.sh core:msx`, `cores/msx/sim/l2/l2.sh`. Vivado only on the builder.

---

## 3. P4: memory

### 3.1 BRAM or DDR2

VRAM in block RAM: both VDPs share it (`devices.sv:108-116`) and read it in fixed slots; through a cache a bitmap screen (SCREEN 8 reads
54 KB a frame) would stall the machine ~10 %. System memory (RAM, ROMs, cartridge images, SRAM, Kanji ROMs) in DDR2, `BRAM_WIDTH = 0`.
The small RAMs stay where upstream puts them (2.4).

### 3.2 The DDR2 map (byte addresses)

The app reaches `0x01000000 + off` up to `0x03FFFFFF` (`api.md` 4.15.7); above `0x04000000` only the core's gateware.

| Range | Size | Use |
|---|---|---|
| `0x00000000-0x00FFFFFF` | 16 MiB | the base: app, heap, stacks, and its fixed drive/cartridge areas `0x00EA8000-0x00EFFFFF` (`api.md` 4.15.11) |
| `0x01000000-0x01AFFFFF` | 11 MiB | not used by this core |
| `0x01B00000-0x01B00FFF` | 4 KiB | reserved: `DDR3_INFO` of `cfg_report`, built only with `MSX_CFG_REPORT` (`msx_system.sv:302-321`); our `defs` is empty |
| `0x01B10000-0x01B1FFFF` | 64 KiB | sector buffer of `msx_hps` |
| `0x01B20000-0x01BFFFFF` | 896 KiB | reserved for P14 (CPU and device state) |
| `0x01C00000-0x01FFFFFF` | 4 MiB | four frame buffers of 1 MiB (576 x 576 x 2 = 648 KiB used each) |
| `0x02000000-0x023FFFFF` | 4 MiB | staging: machine pack (index 1) |
| `0x02400000-0x025FFFFF` | 2 MiB | staging: firmware pack (index 2); holds without MoonSound's 2 MiB `yrw801.rom` and MFRSD, both out |
| `0x02600000-0x026FFFFF` | 1 MiB | staging: `vampier.db` (index 6, 65,208 bytes) |
| `0x02700000-0x027FFFFF` | 1 MiB | staging: cassette (index 5, `msx_system.sv:500,512`) |
| `0x02800000-0x02FFFFFF` | 8 MiB | staging: cartridge A (index 3) |
| `0x03000000-0x037FFFFF` | 8 MiB | staging: cartridge B (index 4) |
| `0x03800000-0x03FFFFFF` | 8 MiB | P14 transfer window (3.4: chunked copy) |
| `0x04000000-0x05FFFFFF` | 32 MiB | system memory, core only |
| `0x06000000-0x07FFFFFF` | 32 MiB | not used |

Limits: a cartridge image up to 8 MiB a slot (upstream 16 MiB, `package.sv:612`; larger is refused with a message), a cassette up to
1 MiB. System memory worst case: machine ~2.2 MiB + 2 x 8 MiB cartridges + firmware RAM < 21 MiB of 32. The core writes only at or above
`0x01B00000`, so no write toggles the RISC-V cache flush (`ddr2_port.v:212`: below 16-bit word `0x0750000` = byte `0x00EA0000`), and the app reads
the core's buffers coherently (`blocks/host/rv_dcache.vhd:33,198`: addresses from `0x00EA0000` are not cached).

### 3.3 The pacer: stop the whole machine on a miss

Upstream's CPU takes `memory_bus.q` without a ready (`msx.sv:227-230`); with BRAM the byte is there one clock after the address
(`system_memory.sv:69,214`); `sdram.sv:177-183` starts ch1 on a rising `ram_cs`.
- **`ext_wait` rejected:** it is `/WAIT` and hold of the CPU (`msx.sv:187` -> `msx_cpu.sv:269,281`): wait states move the CPU against VDP,
  PSG and interrupts, so the result would depend on the DDR2 latency.
- **Clock-enable pacer rejected:** every flip-flop would need our enable (`clock.sv:61-70` and the VDP make their own enables).
- **Clock pacer chosen:** `msx_clk` is a BUFGCE copy (the host's own pattern, `top.v:195-202`). Edge k: address and `ram_cs` out. Edge k+1
  (`msx_free`): tag and data RAMs take the address; compare after it. Hit: `q` before edge k+2, the earliest sample. Miss: `run` falls
  before k+2, the line comes, `run` rises, edge k+2 sees the right `q`. CE path: tag RAM clock-to-out + compare + route, 46.6 ns.

**The gate:** `run = locked && !(lookup && miss) && !wq_full && !(halt && !hold_reset && !nv_win)`, combinational from the compare.
STATUS shows `gate_open = !(halt && !hold_reset && !nv_win)` (without the miss term): the app uses the EXT port only while it is set (4.5).
- `halt = c64_halt_req | mc_halt_s[1] | machine_ctl[1] | ctrl[1]` (never `app_pause`).
- `hold_reset` (the app's reset hold, a load): the machine is in reset, the loader works, so the gate stays open under the menu freeze.
- `nv_win` (the save window, 4.5): the gate stays open while `nvram` saves, the CPU held by `nv_pause`.
- Everything on `msx_free` that takes a signal from `msx_clk` acts only on clocks where `run` was 1 (no double count during a stall).
- While `halt`: the writer publishes no frame, the audio is silent.
- Audio is made in machine time, taken one sample per `audio_sample_en` (zero-order hold when empty); pitch and the RTC slow by the
  held share (expected < 1 %; SNES 1.08 %, T142).

### 3.4 Cache and DDR2 hub

- **Cache** (`msx_mem.v`, `msx_free`): 16 KiB, 2-way, 16-byte lines (one `c_*` word), 512 sets, LRU bit; data 512 x 256 (4 RAMB36), tags
  0.5 tile. Write-through, no allocate on a write miss, update on a hit.
- **Channels through the one cache:** ch1 machine and loader (`memory_bus_upload`, `sdram_ready` = queue has room, `memory_upload.sv:926`),
  ch2 the flash programmer (`flash.sv`: **busy** for flash cartridges, `ascii16x.sv:52-59`, `kuc.sv:84-87`, FW IDs 57 and 24), ch3 the
  nvram backup; ch2/ch3 with the req/ready/done handshake of `sdram.sv:186-200`, served in clocks without a ch1 lookup. Every writer of
  system memory goes through `system_memory` (`msx_system.sv:361`, the flash programmer `:332` included), so the channels stay coherent.
- **Write queue, in order, with combining:** 16 entries, gray FIFO to `ui_clk`. A write to the line of the youngest queued write merges
  into it (byte mask); it is closed by a write to another line, a fill (so a fill after a write sees it), 64 clocks of age, or a flush. A
  loader stream of 8 MiB becomes ~0.5 M line writes instead of 8 M.
- **Hub on `c_*`** (`msx_ddr.v`, `ui_clk`): clients cache, adapter (3.5), sector service, P14 copy engine, fixed priority. `c_*` beats video
  and the RISC-V whenever `c_en` is up (`ddr2_port.v:148`, others only with `!c_en`, `:150-153`), so the hub drops `c_en` for one `ui_clk`
  after every command: the video client gets its turn during a long load.
- **P14 copy engine:** system memory <-> the 8 MiB transfer window in chunks (the app writes each chunk to the SD and asks for the next),
  so a savestate is not limited by the window: two 8 MiB flash cartridges are copied in four chunks. It bypasses the cache, so the write
  queue is drained before a save and the cache invalidated after a restore (WP19).
- Address: `c_addr = (0x04000000 + sysaddr) >> 1`, low 3 bits 0. Statistics: fills, writes, held clocks, queue high water.
- **Frame writer on `e_*`:** before video unless urgent (`ddr2_port.v:151`); 576 x 480 x 2 x 60 = 33 MB/s.

### 3.5 Staging: `ddram.sv` unchanged on `msx_clk`, an Avalon adapter behind it

`ddram.sv`'s contract is single-clock: `rd_rq = ~old_rd && rd` (`ddram.sv:69`); a hit updates `ram_q` on that edge, a miss sets `rd_pend`;
`ready = state == IDLE && ~rd_pend && ~wr_pend` (`:65`). `memory_upload.sv:368-371` takes `ready && rd` one clock after its request as
accepted and `:380` steps on `ready && ~rd`; the tape uses the same `ready` (`msx_system.sv:522`). Upstream runs it on the core clock
(`MSX.sv:602`). Any crossing between `rd` and `ready` would let the loader take a stale byte.
- So `ddram.sv` is vendored unchanged and runs on `msx_clk` (its 8-byte line is the read buffer).
- `rtl/msx_avl.sv` (machine side on `msx_clk`) answers its Avalon side: `DDRAM_BUSY` while a request is open, `DDRAM_RD/WE`, 29-bit word
  address `{4'b0011, ram_address[27:3]}`, `DDRAM_BE`, 64-bit `DIN/DOUT`, one-clock `DOUT_READY`. Requests and answers cross to `ui_clk` by
  toggles (a stopped `msx_clk` loses nothing). It remaps the regions of `package.sv:605-611` onto 3.2 and picks the 64-bit half of a 128-bit
  word; an address outside them reads `FF` and sets a sticky error bit.
- **Download emulation:** the app writes the file into its region, then INDEX and SIZE, then a strobe: `ioctl_download` high with
  `ioctl_addr = SIZE` for a few clocks, then low, the event `memory_upload.sv:84-100` takes (index 1-4 start an upload, 5 is the cassette,
  6 only records the size).

### 3.6 Benches

- `cores/msx/sim/ddr/` (WP3b): adapter + `ddram.sv` + hub against the latency model; control: `ready` of the adapter path delayed one clock
  makes a sequential read return a stale byte and must fail.
- **S4** `cores/msx/sim/mem/` (WP7): the machine with cache, hub, adapter against an ideal model and the DDR2 model (293-693 ns random;
  T142/GameBoy, not a board figure). C-BIOS MSX1 and MSX2 to their logo, our Z80 test program. Compared at equal machine frame numbers:
  system memory, VRAM, frame hashes, CPU registers. Pass: identical; held share reported. Controls that must fail: a dropped write-through;
  a writer strobe on `msx_free` without the advance rule; `ext_wait` instead of the pacer; a merge across two lines in the write queue.

---

## 4. P5/P6, the machine chosen at run time, saves

### 4.1 Machine table at build time, packs at run time

- A pack holds the ROM bytes, and its records depend on each file's size (`createComp.py:300-308`: size rounded to 16 KiB, mirror test,
  `rom_blocks = len(data) // 16384`; `:335`, `:345`, `:361` for other record kinds). So the size-dependent part runs in the app.
- `cores/msx/app/tools/mkmachines.py` (`python3 -I`, app build and lint) imports the vendored `createComp.py` through a runner that puts
  its folder on `sys.path` explicitly (`runpy`): `-I` drops the script's folder and `createComp.py:8` imports `tools`. It writes
  `app/lib/machines.inc`: per machine name, vendor, generation, region, VDP, the ROM-independent records as bytes, each ROM reference
  (SHA1, openMSX name, skip, size attribute, mirror flag, position), the keyboard tables deduplicated (2 layouts, 29 character tables,
  ~23 KB). About 98 KB of constants plus about 8 KB of code in the app image (limit of a large core's app: 4 MiB, `cor_pack.py` `LARGE_APP_MAX`; the 1 MiB of `U2A3_IMAGE_MAX` is the limit of a `.u2a` library image, not of this app). Not linked yet: WP9 measures the real image end. CIEL_TURBO, OPM and YM2148 records are left out.
- `app/lib/msxpack.cc` reproduces the ROM-dependent steps and streams the pack into staging in steps (`slot_steps`, SDK base 4.2).
- **Firmware pack:** not made by `createComp.py` (it skips `fwConfig` files) but by `tools/CreateMSXpack/createDev.py` (vendored by the WP1 fix): 16 byte
  header, a 256-entry directory by fixed IDs (`memory_upload.sv:1044`, `:1070-1071`: `DDR3_BASE_FW_ADDR + 0x10 + FW_ID*4`; IDs from `vampier.db` byte 4, fixed by
  `cart_device.json`; an ID without a configuration points at the empty one), the configurations (6 byte records), the ROM address table, the ROMs, a name table.
  It holds every ROM-mapper configuration, not only firmware ROMs. A firmware ROM that is missing is not marked: `createDev.py` leaves that ROM record out and the
  writer does the same and names the file. The cartridge does **not** then have no ROM: in `memory_upload.sv` the blocks of the cartridge were cleared to RAM entry 0, no ROM
  record sets their address, and the mapper record (`BLOCK_MAPPER` -> `STATE_SET_LAYOUT`) maps that entry, which is the first memory of the machine pack (normally its BIOS ROM); no
  error is raised. What the app does with the list of missing files is open (msx.md section 5, with decision 1). Which configurations are in is `msxscope.FIRMWARE_OUT` (decision 1, open).
- Table as built (WP8): 252 machines, 97,619 bytes (ops 32,373; ROM references 20,448; strings 15,312; keyboard 23,404; firmware 1,754; names 1,304; machine records 3,024).
  `app/tools/msxscope.py` holds what is out (machines by device, devices, firmware).
- **S5:** `app/tools/s5_oracle.py` runs the vendored `createComp.py` / `createDev.py` in process (`msxoracle.py`, `runpy`; the pack folder on `sys.path`) and
  `app/tests/test_pack.cc` compares the writer with its output byte for byte in six variants: the 24 C-BIOS machines with the real files, and all 252 machines with generated stand-in ROMs of
  usual sizes, odd sizes and empty files, with every third ROM not offered, and with ROMs shorter than their definition's skip + size; both firmware packs (EN, JP)
  with all, one, none of the firmware ROMs. The oracle gets the definition with the out devices and firmware configurations removed and each stand-in's SHA1 written
  in. A missing file is named (and only files that are not offered); a pack the oracle does not write is not written. A ROM file shorter than skip + size is a
  `PACK_ERROR` that names the file and both sizes (the oracle writes a pack from it that is whole when the file is a byte short and has a ROM record that promises more
  than follows when it is a block short); a ROM that goes away while the pack streams, or whose size change changes the pack's size (grown, or a block shorter), is an error, and a stream ends at exactly the
  measured size or fails; a size change inside the ROM's last 16 KiB block gives the pack of the file as it now is. Scope (S5.6): the oracle also writes every pack from the definition as vendored; the records the strip of Q2's devices took out are pinned (9 machines:
  8 Yamahas, CIEL Expert-Turbo) and so are the 4 firmware configurations that are out. Controls go through the writer or the table: a changed byte of the writer's
  output, two of its records swapped, one byte short, an Io that flips a ROM byte (shows at that offset), an Io that cuts a file, machine i against the pack of machine j,
  a stale table, a strip of more than Q2 (the PPI; the SFG block's ROM and mapper), a firmware directory entry changed.

### 4.2 Load sequence (the app)

1. `init`: CTRL reset hold (`status[0]`); the gate stays open (3.3). EXT hello `0x72` once per core start, before the first file.
2. `vampier.db` (index 6, no upload), firmware pack (index 2: it starts an upload of its own, `memory_upload.sv:90`, whose error is ignored),
   **machine pack last** (index 1). Cartridges: index 3/4 after it.
3. Wait for `!upload_busy && !nv_busy` (patched outputs). `load_sram` rises in `STATE_RESET` (`memory_upload.sv:479`) while `upload_busy`
   is still high (`:73`), and `nvram` then waits for the ack (`nvram.sv:303-304`); so waiting for `upload_busy` alone would release with the
   ack still open. In every step of the wait `nv_service()` runs (4.5), the gate open by `hold_reset`: the ack comes within the 2 s, then
   `nvram` loads the images. An 8 MiB flash image takes ~35 s at the base's ~240 KB/s SD read (GameBoy fork's figure): progress is shown.
4. Read `info_req`/`info` (`msx_system.sv:162-163`): an `error_t` code becomes a message (`ERR_NO_CRC_FOUND`, `ERR_DEVICE_MISSING`, ...).
5. `release`.

The mapper comes from the CRC32 search in `vampier.db`; a menu override sets the cartridge type through the status bits as MiSTer's OSD does.

### 4.3 What the `.cor` carries

The app with table and pack writer; **record 8** (installed into the core folder, `FILES_MAX` 256 KiB a file, `cor_pack.py:93`): the 19 C-BIOS
ROMs into `roms/`, `vampier.db`, `NOTICE`, `ESE-NOTICE`, `CBIOS-LICENSE`. The base writes such a file only when it is missing
(`cor_pack.py:53`), so a changed C-BIOS or DB ships with `--files-old` (WP9). C-BIOS machines are listed first and need no user file (Q3).

### 4.4 ROM lookup

By openMSX file name in `roms/` first (D3; a differing SHA1 is used and marked "SHA1 differs"), then by SHA1 from `roms/.sha1index`, written by
the task "Scan ROM folder". A missing file is named with its openMSX name and SHA1. No fall-back to C-BIOS (Q3). Package WP9, with an app test.

### 4.5 SRAM, RTC and S1985 RAM: the NV protocol and the save window

**What upstream needs (B1).** `nvram` loads and saves only after Main_MiSTer has spoken on EXT_BUS: `hps_ok = main_seen` (`nvram.sv:189`),
set by hello or an ack (`:264`); after an upload it waits for the ack of the new generation for `T_ACK` = 2 s of machine time (`:82-83`,
`:316-324`), the machine held in reset (`hold`, `:253`; `reset` `msx_system.sv:185`); `can_save` needs `valid`, set only after that load
(`:220`, `:329`). The words are `nvram_hps.sv:63-86`: `0x72` hello; `0x70` read: `'NV'`, `{gen, 3}`, per owner `{vd, kind}`, sectors,
CRC32 low, high, 16 words of the ID; `0x71` write: the mounted generation. Owners: 0 machine (`kind` 1, ID = machine ID, RTC/S1985/
Matsushita/SRAM), 1 and 2 slots A/B (`kind` 2 ROM with key = ROM CRC32, `kind` 3 firmware cartridge with ID = cart type;
`msx_system.sv:423-430`). A flash cartridge's image is 8 MiB + 1 sector (`nvram.sv:98`, `:105-106`).

**The app's `nv_service()`** (one function, its own mutex; called from a 1 ms poll with `when_frozen`, from the load wait of 4.2 and from
`media_flush`; it never waits for the others). `nvram_hps` acts only on `msx_clk` edges (`msx_system.sv:483`, `nvram_hps.sv:69-90`), so
`nv_service()` uses EXT only while STATUS `gate_open` is set; `gen` moves only on `load_rise`, which needs a running clock, so nothing is
missed meanwhile. The EXT port runs each command as `io_enable` high, its words, `io_enable` low, also when the app abandons it, so
`byte_cnt` is cleared before the next command (`nvram_hps.sv:72-77`).
1. Read `0x70`; when `gen` differs from the last acked one: for each owner with `kind != 0` derive the file in `saves/`:
   `<machine ID>.nv`; ROM: `<ROM file stem>-<CRC32>.sav`; firmware cartridge: `<cart ID>.sav` (`-B` added when both slots hold the same type).
2. Mount it in `msx_hps` at its `vd` with its size (0 when missing: nothing is loaded, `nvram.sv:322`; the file is created at the first
   write, `sectors` long), read-only when the medium is.
3. Write `0x71` with `gen`. Typical cost: one EXT read of ~62 words and three file opens, well under the 2 s.
4. Serve sector requests of `block_device_NV` (and FDD) through the sector buffer.
A late answer gives "not loaded" (`valid` stays 0, nothing saved) and a notice; S6 has it as a control.

**The save window (B2).** Every SRAM byte leaves through `nvram` -> backup channel -> `block_device_NV` -> `msx_hps`, all on `msx_clk`; the app
cannot read system memory (above `0x03FFFFFF`). Upstream saves when the OSD opens (`msx_system.sv:453` `save_dirty(!status[28] && osd_q[1])`)
or on `status[38]` (`save_all`, `:452`) — under our menu freeze `msx_clk` would stand still. So:
- The app writes SAVE with a kind (DIRTY or ALL) and a mode (AUTO or EXIT). On `msx_free` the window FSM sets `nv_win`: the gate opens
  under halt (3.3); it drives `osd_status` (DIRTY, `status[28]` held 0) or `status[38]` (ALL) for 3 advanced clocks (both latched on
  their edge, `nvram.sv:260-261`); "started" = `nv_busy` **high** at any advanced clock of the start limit (it may already be high,
  `:253`); then it waits for `nv_busy` low, closes (`nv_win` = 0) and toggles STATUS with the outcome (done / not started / cut).
- **AUTO** (autosave on menu open): start limit 64 clocks, whole window at most 5 s; cut or not started, the request stays latched in
  `nvram` and finishes when the machine runs again. The FDC being busy (`disk_ok = !disk_busy || disk_t == 0`, `nvram.sv:197,307-310`) is
  the usual "not started"; the CPU then runs those 64 clocks (~10 T states) under the frozen menu. Harmless.
- **EXIT** (`media_flush`): the machine is about to be let go, so the start limit is `T_DISK` (1 s of machine clocks, `nvram.sv:84`,
  counted only while the clock runs, `:282-283`) plus 64 clocks, and the window stays open until `nv_busy` falls; the app bounds the
  whole by `T_DISK` + the dirty images at the SD write rate, then answers the reason. Without this a machine frozen mid-disk-access keeps
  `fdc_busy` high (`msx_system.sv:454`), every short window advances `disk_t` by 64 of 21.5 M, and the base refuses the reset, reload,
  return or power-off (`engines.cc:55`; callers `boot.cc:501`, `engines.cc:185`, `power.cc:29`, `mediamounts.cc:1143`). Under EXIT the CPU
  may run until the disk access ends (at most `T_DISK`).
- The CPU is held by `nv_pause` (`nvram.sv:254` -> `cpu_held`, `msx_system.sv:373`) from the clock after the save starts. The VDP and sound
  run on during a window; the writer publishes nothing and the audio is silent while halted.
- **When:** the poll sees `CTX_MENU_OPEN` rise and sends DIRTY/AUTO when "Autosave SRAM" is on and STATUS `nv_dirty` is set (upstream's
  autosave on OSD open); the task "Save SRAM" sends ALL/AUTO; `media_flush` sends DIRTY/EXIT when `nv_dirty` is set and serves sectors until
  the toggle. `media_pending` answers `nv_dirty` (exact, so the 90 machines with an RTC show "Saving media..." only when something changed).
- Rejected: running `nvram`, `nvram_hps`, `blockDevMux` on `msx_free`. `nvram` reads device RAMs (`dev_q`, `nvram.sv:78-79`) and the backup
  channel through `system_memory`, which answer on `msx_clk`; moving it means patching devices too.
- Rejected: the base's sector-server media kind (`.sdk/.../menusim/coreapp/src/sectors.h:1-8`): at most 3 units mounted from menu slots;
  MSX needs 2 FDD + 3 NV devices named by the core's protocol.

**Proof:** `cores/msx/sim/nv/` (WP10): `nvram` + `nvram_hps` + `blockDevMux` + `msx_hps` + EXT port + window FSM with a scripted app: load
after the ack, release only after `!nv_busy`; a save ALL under halt writes the image and `msx_clk` stops again after it; EXIT with the FDC
busy at the freeze completes; no EXT word is issued while `gate_open` is low; controls: window forced off (the save never ends under halt),
an ack after 2 s (nothing loaded) and EXIT with the AUTO limits (the FDC-busy save fails) must fail their checks. App host test: the EXT sequence, the names, `media_flush`.

---

## 5. P7-P14: what they demand of P1-P4

- **P6 cartridges:** cartridge types offered per slot by `msx_config.sv:49-79` (ROM, FDC, SCC, SCC+, FM-PAC, MegaSCC 1/2, MFRSD, GM2,
  MoonSound, MSX-MIDI, MegaRAM ASCII-8/16); in/out is decision 1 (8). Flash cartridges (`ASCII16X`, `KUC`) are ROM types from `vampier.db`:
  ch2 programs them and their save image is 8 MiB + 1 sector; the sector service and `saves/` must take that.
- **P7 disk:** FDD sectors through `msx_hps`; `.DSK` 720/360 KB; the app writes back after a write. A `.DSK` builder tool is part of WP12.
  WD2793 is tested with C-BIOS's disk ROM; TC8566AF by our Z80 program driving its registers (read ID, read and write a sector) in the
  machine bench, and with a Panasonic ROM on the board (S15).
- **P8 tape:** `tape.sv` reads the CAS region through `ddram.sv` at run time.
- **P9 picture:** frame buffer 576 x 576 (PAL's 288 visible lines doubled; NTSC uses 480 of it); V99 pixel every 2 clocks (`v99.sv:50`),
  TMS every 4 (`tms.sv:48`), so TMS pixels are doubled; interlace weaves its fields.
- **P10 sound:** `sound_mix` mixes; ours decimates and hands over (3.3).
- **P11 input:** events into `keyboard.sv`; C64 keys (`c64_keys`, the base's USB keyboard merged as C64 positions, `app_input.v`) through a
  table; raw USB HID only if the SDK gives it (`keys_read` returns the C64 matrix only, `api.md` 4.15.15): risk 6. KANA on USB only (Q5).
- **P12:** `rtc[64:0]` from `wall_time`; RTC RAM through NV (4.5).
- **P13:** machine choice in F5; slots Cartridge 1/2, Disk A/B, Tape; "Persist medium mounts"; Reset; power cycle = a new index-1 download.
- **P14 savestates:** no upstream support; every stateful module needs a state path (patched copies with `.diff`), a VRAM port, the chunked
  copy engine (3.4). Largest package, last.

---

## 6. Fit strategy

### 6.1 Verdict (2026-12-18, measured: the variants and the lever run; the estimate of 2.4 is history)

Low / middle / high = OOC-to-flat factor 0.92 / 0.96 / 1.00 with the shell +1.6k / 2.6k / 3.5k (6.5.1). Two lines: **87 %** = 15,214 LUT
beside our host, the largest flat design that ever routed on this part (a ceiling, not a target); **80 %** = 12,844, below which routing
is expected (6.5, 6.5.4 "What fits means"). "Over" is against the 87 % line; the 80 % line is 2.4k lower still.
- **Nothing fits as upstream wrote it** (6.5.1): `msx1` is 1.7k / 3.3k / 4.9k over, `msx2_wd` 4.4k / 6.2k / 7.9k, `msx2_tc` 6.6k / 8.4k /
  10.2k, `full` 8.8k / 10.8k / 12.7k. D2's condition is met by measurement.
- **The levers that lose nothing** (6.5.2): N1-N5 measured 1,168-1,776 OOC LUT, but N1 as measured breaks the flags of the block I/O
  instructions; its fixed form saves ~0.12k instead of 0.225k (estimate), so N1-N5 are ~1.06k-1.67k OOC. With N6 (JTAG debug master off
  in release builds, 1.0k flat and 4 RAMB18) that is 2.0k-2.6k flat: the low end of the 2.0k-3.1k estimated, like for like. After them
  `msx1` is 0.3k under / 1.3k over / 2.9k over, `msx2_wd` 2.5k / 4.2k / 5.9k over, `msx2_tc` 4.3k / 6.1k / 7.9k, `full` 6.3k / 8.2k / 10.0k.
- **Lossy levers** (6.5.2): `msx1` closes at the middle with L5 alone (flash cartridges, 0.1k), L1 + L3 + L4 (0.1k) or L7 alone (its disk,
  0.8k); at the high end with L1 + L3 + L4 + L5 (even) or L5 + L7 (0.8k). Every such set leaves MSX1 at 85-87 % of the part, 1.6k-2.3k
  above the 80 % line. No MSX2/2+ variant closes with them (`msx2_wd` at the middle with disk, flash and Ethernet out is even).
- **Block RAM:** with N3 MSX2/2+ and `full` need 47 whole tiles. N6 raises the certain figure beside the host from 43 to 47 (no tile
  spare), N6 + L3 to 51.
- **Every MSX2/2+ option needs step 4** (6.5.3). With R1-R4 at the middle of their estimates (no code), MSX2/2+ with both FDCs in one
  bitstream is 2.2k / 0.7k under and 0.9k over the 87 % line; at the middle point the rewrites' own range moves it from 1.6k under to
  0.3k over. So B fits at the middle if R1-R4 reach the middle of their estimates; at their low end it is 0.3k over. All 252 in one are 1.3k
  under / 0.3k over / 1.8k over. Every MSX2/2+ bitstream lies above the 80 % line at the middle. Splitting by machines does not replace
  step 4: the parts that make MSX2/2+ large (CPU, V99, loader, NV) are in every MSX2 machine.
- The options are 6.5.4: none dominates. R1 + R3 are shared by every option except A with lossy levers, so the choice can be taken in
  two steps with R1 and R3 measured first (6.5.4). Decision 3 is due.

### 6.2 Estimated core-side LUT per variant (P3 measures each, 2.5)

Budget: 15,214 (87.3 %, best ever routed) / 14,474 (85 %). Columns: low .. high of 2.4.

| Variant | Machines | Drops (against full) | Core side |
|---|---|---|---|
| `full` | 252 | | 19,400 .. 29,500 |
| `msx1` | 131 | V99, TC8566AF, one OPLL, RTC/S1985/Matsushita/Kanji12/rensha/reset status/mapper RAM; VRAM 16 KiB | 14,000 .. 20,800 |
| `msx2` | 121 | `vdp18` | 18,800 .. 28,500 |
| `msx2_wd` (+ no FDC) | 113 | `vdp18`, TC8566AF | 17,300 .. 25,500 |
| `msx2_wd_opll1` | 113 | + one OPLL | 16,200 .. 24,300 |
| `msx2_tc_opll1` | 8 | `vdp18`, WD279x controller, one OPLL | 17,000 .. 26,100 |
| `msx2_noopll` (MSX2 only) | 102 | `vdp18`, both OPLL (FM-PAC lost) | 16,600 .. 26,100 |

**Measured (OOC, release `bit-msx-54704fa4305b95bd`, commit `34ea086`, run 50223863251, `msx_top` alone, no WP3 shell, no `opt_design`; Vivado's combined LUT count).** Variants of `measure/variants.tcl`, each `N_OPLL = 1` except `full`:

| Variant | LUT | FF | RAMB36 | RAMB18 | DSP | Over the 15,214 (OOC only) |
|---|---|---|---|---|---|---|
| `full` (`N_OPLL = 2`, as built) | 24,381 | 14,840 | 36 | 17 | 9 | 9,167 |
| `msx1` (TMS, WD2793; no V99, TC8566AF, RTC, S1985, Matsushita/CIEL, Kanji12, rensha, MSX2 mapper RAM) | 16,630 | 9,988 | 20 | 8 | 9 | 1,416 |
| `msx2_wd` (V99, WD2793; no TMS, TC8566AF) | 19,613 | 12,132 | 36 | 13 | 9 | 4,399 |
| `msx2_tc` (V99, TC8566AF; no TMS, WD2793) | 21,918 | 12,746 | 36 | 13 | 9 | 6,704 |

Top blocks (LUT; the same block differs by a few LUT between variants): TV80a 2,835-3,084 (`msx_cpu` 2,845-3,093); `memory_upload` 3,928-4,152; TC8566AF 3,709-3,721; WD2793 1,515-1,532; `fdd` drive model 1,247-1,293; V99 2,139 (full) or 2,591 (TMS stubbed);
OPLL 913 (one) / 1,842 (two); `dev_scc` 919-928 (both SCC copies, ~460 each; `N_SCC = 2` in every variant); `nvram` 1,577-1,613.
The `full` run adds 3 LUT to the WP2 run (24,378): the patched copies changed no logic.

Block RAM tiles, counted with the host (17 RAMB36 + 15 RAMB18) and the shell (cache data 4 + writer 2 RAMB36, tags 1 RAMB18), RAMB36 + RAMB18 / 2 (a tile is one RAMB36 or two RAMB18): `full` 76, `msx1` 55, `msx2_wd` 74, `msx2_tc` 74 of 75, **if every RAMB18 pairs, also across host and core**.
Usable whole tiles beside the host: 75 - 17 = 58 minus the RAMB18 tiles: 43 if the host's 15 RAMB18 sit alone (certain), 50 if they pair. Without any pairing between host and core (core and shell RAMB18 only pair among themselves) `msx2_wd`/`msx2_tc` need 59 + 15 + 7 = 81.
The fit drawn from these numbers (shell, OOC-to-flat range, levers) is 6.5.

**Against the estimates above:** all three measured variants lie inside their low .. high ranges, near the middle of `msx2_wd_opll1` (16,200 .. 24,300 core side: 19,613 before the shell) and in the lower half of `msx2_tc_opll1`'s. What did not match:
- `msx1` has 20 RAMB36, not the 16 KiB-VRAM case of 1.3 item 3: without the patched VRAM depth the unused `vram_hi` is swept, so VRAM is 16 RAMB36 (`vram_lo`, 64 K x 8).
  Against the full set's 32, the depth patch (not built) brings VRAM to 4 RAMB36, a saving of 28 (6.4): 16 of them the measured `msx1` already shows, the patch adds 12.
  With host and shell: 55 tiles measured, 43 with the patch.
- Stubbing the TMS makes the V99 larger by 452 LUT (2,139 -> 2,591), all of it in `VDP_i`'s own logic (5 -> 462; its sub-blocks within 15 LUT). The TMS row is 584 LUT; removing it saves ~130-150 net.

### 6.3 The ladder

Order: measure, then cuts that lose nothing, then cuts that lose a feature, then splits; each step re-measured; each feature cut and each
split one question to Alex with the numbers.
0. **Measure** (WP4): the variants of 6.2 are measured (2026-12-18); the lever run of 6.5.2 is measured (2026-12-18, 6.5.2 "Measured").
1. **No loss (my decisions, patched copies):** N1-N5 and N7 of 6.5.2 (N1 in its fixed form with the M1 copy, N3 as the rtl attribute,
   N4 TC with the FM reply: 6.5.2 "Adoption"); `eseRam` stubbed (done in 1.3).
2. **Levers for Alex, one at a time:** N6 (JTAG debug master off in release builds: nothing lost for the user, but no JTAG debugging of
   the release build, 6.5.4) and L1-L7 of 6.5.2 (`N_SCC = 1`,
   `N_OPLL = 1`, `NO_NET`, cassette, flash cartridges, keyboard character mode, disk).
3. **Splits (Alex):** by generation (MSX1 | MSX2/2+), by FDC type inside MSX2/2+; measured, they do not reach MSX2/2+ without step 4 (6.1).
4. **Our own implementations of upstream parts** (6.5.3), or machines left out. Alex's (6.5.4).

The "smallest set covering all 252" of the first version (three bitstreams at the low end of the estimates) is superseded by 6.5.

### 6.4 What a split costs

- `tools/build_core.sh` stages only `cores/<id>/` (`:58`), one `core.toml` per id: a second bitstream is a second core id with its own
  copy of the vendored tree, or an upstream feature (section 12). Fallback inside the fork: `cores/msx/app/tools/make_variant.py` generates
  `cores/msx1/` etc. from `cores/msx/`, committed, and S1 checks the copies equal.
- The user sees one core per bitstream in the host menu (MSX1, MSX2 ...), each listing its machines, unless MultiCore adds a switch from
  one core's app to another core's bitstream (section 12). The app is the same code with a variant filter.
- An MSX1 variant uses the patched VRAM depth (1.3): 28 RAMB36 fewer than the full set, 12 fewer than the measured `msx1` (6.2).

### 6.5 Fit after the first measurement (2026-12-18)

**Inputs.** The OOC tables of 6.2, read from the per-hierarchy tables in `utilization.rpt` of `bit-msx-54704fa4305b95bd` (run 50223863251).
The budget is the headroom to the best routed total: 15,214 LUT = 28,450 - 13,236. The 28,450 is MultiCore's C128 flat build (T113 task 5,
`b_r6`): 28,451 LUT = 87.27 %, 73 of 75 tiles, WNS +0.039, host overlay stubbed. Its core and glue put 17,034 LUT beside an 11,417 host
(T142 §1). It is one build: WNS +0.039 ns on the first pass, the overlay stubbed to free block RAM, never run on the board. Our host +
example is 13,236 (step 1), with the menu overlay. Above ~80 % (26,080, i.e. 12,844 beside our host) routing depends on the build
(c64u-gateware §2; fpga-gateware skill: the host pblock routed at 81.5 % once and not after a 10-line change); that is a pblock, so for a flat design
the line is an analogy, not a measurement. So 15,214 is a ceiling, not a target, and both lines are given (6.5.4 "What fits means").

#### 6.5.1 The gap per variant

Core side = OOC x f + shell.

**f (OOC to flat): 0.92-1.00.**
- Down: the flat flow runs `opt_design`, which removed 969 cells of host + example (Retarget 309, Sweep 660, `vivado.log`). It absorbs
  part of `msx_top`'s 1,655 LUT1, and it sweeps the outputs layer2 leaves open (`cpu_acc_start`, `cpu_mem_free`, LEDs).
- Up: in the flat design `msx_top`'s inputs come from registers, not constants, so little more propagates. Placement replicates drivers.
  The OOC figure is already Vivado's combined count (28,841 LUT primitives counted as 24,381).
- The review's 0.92-0.98 lies inside this range. I keep 1.00 as the upper end because nothing measured excludes it.

**Shell, net of the example's layer2 it replaces: +1.6k-3.5k (middle 2.6k).** Design 2.4 had 1.5k-2.5k, the review 2.0k-3.5k; the first
version of this table +1.4k-3.6k with the layer2 unmeasured.

| Part (WP) | Holds | LUT | Basis |
|---|---|---|---|
| clock, gate, registers, JTAG read (3a) | MMCM, BUFGCE, `run`; STATUS, download, EXT port with framing and readback FIFO, save window FSM, `info` latch, statistics counters | 650-1,000 | `nes_regs` 613 (MultiCore T95 §5.17); `msx_regs.v` 193 + `msx_jrd.v` 98 lines today |
| DDR2 (3b, 7) | hub with 4 clients and the `c_en` gap 200-350; 16 KiB 2-way cache with ch1-ch3 300-550; write queue with combining and gray FIFO 250-450; staging adapter 150-300 | 900-1,650 | `nes_mem` 392 (a simpler cache, T95) |
| writer (3c) | 576 x 576 RGB565, TMS doubling, interlace | 250-450 | `nes_pixw` 235; `msx_pixw.v` 215 lines |
| audio (3c) | hold, silence under halt | 50-150 | `nes_audio` 57 |
| input (3c) | events into `keyboard.sv`, joysticks, mouse | 150-400 | |
| sector service (3c) | `blockDevMux`'s hps side, 2 FDD + 3 NV, sector buffer as a hub client | 250-500 | |
| the example's layer2 it replaces | regs, pixw, dots, video, jrd, clk_load (681 lines) | -631 | measured after routing (lever run, 6.5.2): `msx_jrd` 226, `msx_pixw` 169 (+2 RAMB36, 2 DSP), `msx_video` 140 (`msx_dots` 128), own 47, `msx_regs` 47, clock loads 3 |
| **net** | gross 2,250..4,150 | **+1,619..3,519** | |

Block RAM of the shell: cache data 4 RAMB36 and writer 2 RAMB36, tags 1 RAMB18.

**LUT.** Low = f 0.92 with shell 1,619; middle = 0.96 with 2,569; high = 1.00 with 3,519. The bases as upstream wrote them (the levers: 6.5.2):

| Variant | OOC | Core side low / middle / high | Over 15,214: low / middle / high |
|---|---|---|---|
| `full` | 24,381 | 24,050 / 25,975 / 27,900 | 8,836 / 10,761 / 12,686 |
| `msx1` | 16,630 | 16,919 / 18,534 / 20,149 | 1,705 / 3,320 / 4,935 |
| `msx2_wd` | 19,613 | 19,663 / 21,397 / 23,132 | 4,449 / 6,183 / 7,918 |
| `msx2_tc` | 21,918 | 21,784 / 23,610 / 25,437 | 6,570 / 8,396 / 10,223 |

Against the 80 % line, add 2,370 to each "over". A host switch (N6, L3) moves both lines by the same amount, so the 2,370 holds.

**Block RAM, whole tiles beside the host.** 75 - 17 RAMB36 = 58 tiles. The host's 15 RAMB18 take 15 of them if each sits alone, leaving
**43 (certain)**, or 8 if they pair, leaving **50**. Two core RAMB18 share one tile (if the placer does not pair them, our own XDC can,
by LOC; the host's RAMB18 move with every build, so a pair across host and core is not certain). As upstream wrote them (after N3 and
the host switches: 6.5.2 "After the measured levers"):

| Variant | RAMB36 (core + shell) | RAMB18 (core + tags) -> tiles | Tiles | Against 43 / 50 |
|---|---|---|---|---|
| `full` | 36 + 6 = 42 | 18 -> 9 | 51 | 8 over / 1 over |
| `msx1` | 20 + 6 = 26 | 9 -> 5 | 31 | 12 spare / 19 spare |
| `msx2_wd`, `msx2_tc` | 42 | 14 -> 7 | 49 | 6 over / 1 spare |

#### 6.5.2 The levers

Savings are LUT per variant (`-` = less). Estimates name their basis; the lever run below measures each one.

**No loss for the user:**

| # | Lever (how) | `msx1` | `msx2_wd` | `msx2_tc` | `full` | Cost |
|---|---|---|---|---|---|---|
| N1 | `TV80_Reg` as a RAM: patched `tv80_reg.sv` without `DIRSet`/`DIR`/`DOR`, one write port and three reads, 8 RAM32M. What keeps the 128 FF today is the all-pairs read `DOR` (`tv80_reg.sv:101-102`), not the all-pairs load: that is `DIRSet` = `swap` (`msx_cpu.sv:226,307`), which never fires with the S1990 stub's `r800 = 0` (`rtl/stub/dev_s1990.sv:14`). `DOR` is live: TV80 copies BC, HL and IX/IY out of it at every M1 (`rtl/patched/tv80.sv:839-841`) for the flags of INI/IND/OUTI/OUTD and their repeats (`:796-813`, into F at `:711-712`) and for MEMPTR (`:743,767-786`). **Fixed form:** a second set of 8 RAM32M (32 LUTRAM) on the same write port whose three read ports give BC, HL and IX/IY (addresses by `Alternate`, `XY_State`) for that copy | as measured -225, **with function lost** (`DOR = '0`: after every INI/OUTI Z = 0, S = 1; an OUTI / JR NZ loop never ends). Fixed form ~-120 (estimate: -225 + 76 + 32, below) | same | same | same | none for the user in the fixed form. P14 reads the registers through the RAMs' read ports while the CPU is stopped |
| N2 | R800 out: patched `msx_cpu.sv` with `TV80a #(.R800_MULU(0))` and `.R800_mode(1'b0)` (`msx_cpu.sv:274-276`). This removes the MULUB/MULUW decode (`tv80_mcode.sv:2046,2066`), the 16 x 4 multiply-add (`tv80.sv:863-889`) and the R800 branches (`tv80.sv:555,566,805,831`) | -100..300 (estimate) | same | same | same | none: every in-scope CPU is a Z80 (2.2) |
| N3 | `rom_style = "distributed"` as an attribute in patched copies of `IKAOPLL_op.v` and `jt49_exp.v` (an XDC property matched no cell in the lever run): `IKAOPLL_logsinrom`/`IKAOPLL_exprom` (`IKAOPLL_op.v:277,325`: case ROMs of 32 x 46 and 32 x 48, 2 RAMB18 each today) and `jt49_exp` (128 x 8) | +60..120, -5 RAMB18 | same | same | +110..220, -9 RAMB18 | none |
| N4 | MFM only in the disk chain. WD: `fdc.sv:56` `.density(...)` tied to MFM (patched copy, one line). No in-scope definition sets `density` (`deviceParams.json`: default 0 = MFM; none of the XMLs names it), so the WD's `fmdem` (348) and the drive's `dem_fm` (355) and `mod_fm` (32) are dead logic Vivado cannot see. TC: the patched `tc8566af.sv` answers an FM command (MF = 0) with "no data", as a real drive does on an MFM disk; then its `FMD` (477) and the drive's FM path go | -650..800 | -650..800 | -750..950 | -1,100..1,300 | none: a `.DSK` holds sectors, no density (`fdd.sv:62-68`). The drive model makes FM sectors from it only because it is asked (`receive.sv:65-69`); a real MFM disk would not answer |
| N5 | TC with two head-seek units: `hds2`, `hds3` (`tc8566af.sv:4279,4300`, 195 + 205 LUT) out. As built (`measure/lever/tc8566af.sv.diff`), `readyv` stays as upstream has it (`{4{READYn}}`, `msx/devices/tc8566af.sv:131`) and a seek on unit 2 or 3 ends with a seek error (`seek_errv = 1`) | | | -350..400 | -350..400 | none: one drive model serves two drives (`fdd.sv` `sel = FDD_bus.USEL`); S15 shows that the Panasonic disk ROM never addresses US 2/3 |
| N6 | JTAG debug master off in release builds: `core.toml` `features` non-empty without `jtag`, e.g. `"none"` (an empty `features` means the default `jtag`, `build_core.tcl:36-37`; `top.v:1229-1244`) | -690..734 | same | same | same | none for the user. Board debugging (trxdbg console, statistics, `msx_jrd`) only in dev builds. MultiCore measured `jtag_dbg` 692-696 + `rv_dbg` 38 (T140, T164). Probably also -4 RAMB18: `con_ring` has no other reader (`top.v:1172,1240,1249`) |
| N7 | VRAM 16 KiB (1.3 item 3) | 0, -12 RAMB36 | | | | none; not needed (block RAM is not MSX1's limit) |
| N8 | 8 KiB direct-mapped cache (2.4) | -2 RAMB36 | same | same | same | more misses (held share); no function lost |

Estimated before the run: N1-N6 together, net of N3, `msx1` and `msx2_wd` -2.0k..2.6k, `msx2_tc` -2.4k..3.1k, `full` -2.7k..3.5k.
Measured: N1-N5 -1,168 (`msx2_wd`) .. -1,776 (`full`) OOC with N1 as built; with N1 fixed ~-1,060 .. -1,668. N6 ~-1.0k flat (below).

**With a loss (Alex, one at a time):**

| # | Lever | Saving | What is lost |
|---|---|---|---|
| L1 | `N_SCC = 1` (define `MSX_V_SCC1`; `N_SCC` 0..2, `msx_package.sv:638`, `scc.sv:56`) | -440..470 (one `scc_wave` 454-465) | two SCC-class cartridges (SCC, SCC+, MegaSCC) sounding at once in slots A and B |
| L2 | `N_OPLL = 1` (already in the three variants and in every split MSX2/2+ bitstream of 6.5.4) | `full` -~920; -4 RAMB18 only without N3 (with N3 the OPLL ROMs are LUTs) | FM-PAC together with a built-in MSX-MUSIC (the 15 MSX2+ with OPLL) |
| L3 | `NO_NET`: `core.toml` `defs` (`top.v:126-134,780-825,1260-1268`; `ultimate_sys.vhd:637`) | -~730 (T164), -4 RAMB18 (`g_eth` FIFOs and table, `pkh`: flat `vivado.log` block RAM map) | wired Ethernet, and what the base serves over it, while the MSX core runs |
| L4 | cassette out | -250..400 (`tape` 195, `ddram` 60, the adapter's tape part) | P8 |
| L5 | flash cartridges out | -~600 (`flash` 596) | ASCII16X/KUC flash types (changes decision 1) |
| L6 | keyboard character mode out | -~400, -2 RAMB36 | typing by character; without that loss as R3 (6.5.3) |
| L7 | disk out (MSX2/2+) | `msx2_wd` -~2.8k (`dev_FDC` + `fdd`) | the disk drive, the main medium of European MSX2 software |

The savings in the two tables above are the estimates before the run; the measured figures and what follows from them are below
("Measured", "After the measured levers").

**The lever run (built and measured 2026-12-18; the plan as written before the run).**
- `measure/variants.tcl` gains an optional fifth field: XDC files that `build.tcl` reads with `read_xdc` before `synth_design`.
- `rtl/msx_package.sv` gains `MSX_V_SCC1` (its `.diff` grows; `sim/lint.sh` checks that the define reaches the package).
- New `measure/lever/`: `tv80_reg.sv` (N1), `msx_cpu.sv` (N2), `rom_style.xdc` (N3), `fdc.sv` (N4 WD), `tc8566af.sv` (N4 TC + N5).
  Each is the vendored or patched file with only the lever's change.
- New `measure/stub/`: idle `tape`, `flash`, `keyboard` (all keys up), `fdd`.
- In the table below, `+tms` means `tms.sv` is left out and `measure/stub/dev_tms.sv` is added, as `msx2_wd` already does. Defines
  `MSX_V_OPLL1 MSX_V_NO_TC` unless named.

| Variant | Left out -> added | Measures |
|---|---|---|
| `msx2_wd_reg` | `+tms`; `peripheral/CPU/tv80_reg.sv` -> `lever/tv80_reg.sv` | N1 |
| `msx2_wd_r800` | `+tms`; `msx_cpu.sv` -> `lever/msx_cpu.sv` | N2 |
| `msx2_wd_rom` | `+tms`; XDC `lever/rom_style.xdc` | N3 (RAMB18 13 -> 8) |
| `msx2_wd_mfm` | `+tms`; `msx/devices/fdc.sv` -> `lever/fdc.sv` | N4 WD |
| `msx2_tc_tc2` | (`MSX_V_OPLL1`) `+tms`, `wd2793.sv` -> `stub/dev_WD2793.sv`; `rtl/patched/tc8566af.sv` -> `lever/tc8566af.sv` | N4 TC + N5 |
| `msx1_nl`, `msx2_wd_nl`, `msx2_tc_nl`, `full_nl` | each base with every no-loss lever that applies (N1-N5) | the bases after the no-loss levers, with their interactions |
| `msx2_wd_scc1` | `+tms`; define `MSX_V_SCC1` | L1 |
| `msx2_wd_notape`, `msx2_wd_noflash` | `+tms`; `tape.sv` / `flash.sv` -> stub | L4, L5 |
| `msx2_wd_kbd` | `+tms`; `keyboard.sv` -> stub | L6, and the upper bound of R3 |
| `msx2_wd_nodisk` | `+tms`; `wd2793.sv`, `fdd.sv` -> stubs | L7 |

- 14 variants of about 2 min each: about 30 min more.
- In the same run, `core.toml` `features = ""` and `defs = "NO_NET"`. These are key fields, so the flat total against 13,236 gives
  N6 + L3 together; MultiCore's figures give the split. The setting is reverted in the next push. That run's pre-release `.cor` has no
  JTAG and no Ethernet; `core_round` must stay green. (Built otherwise: three extra synthesis passes, 2.5; `features = ""` would not
  have switched JTAG off.)
- `build.tcl` also appends the flat design's `report_utilization -hierarchical -hierarchical_depth 4` to `utilization.rpt`. That gives the
  host's own blocks and the example's layer2, which the shell estimate above nets out.
- `memory_upload`, `nvram` and the disk rewrite (6.5.3) cannot be measured by a stub: constant tables or idle device ports would collapse
  logic downstream and overstate the saving. Their figures come from their own rows.

**Measured (OOC, release `bit-msx-a52f6a4a052852f6`, 2026-12-18; run 50237961125, commit `6c9b889`).** `msx_top` alone, no shell, Vivado's combined LUT count. Run 50231085861 (`bit-msx-eec52120e5577abf`) gave the same figures except N3.

| Variant | what | LUT | FF | RAMB36 | RAMB18 | DSP | base | dLUT | dRAMB36 | dRAMB18 |
|---|---|---|---|---|---|---|---|---|---|---|
| `full` | base | 24,381 | 14,840 | 36 | 17 | 9 | | | | |
| `msx1` | base | 16,630 | 9,988 | 20 | 8 | 9 | | | | |
| `msx2_wd` | base | 19,613 | 12,132 | 36 | 13 | 9 | | | | |
| `msx2_tc` | base | 21,918 | 12,746 | 36 | 13 | 9 | | | | |
| `msx2_wd_reg` | N1 TV80_Reg as RAM | 19,388 | 11,960 | 36 | 13 | 9 | `msx2_wd` | -225 | +0 | +0 |
| `msx2_wd_r800` | N2 R800 out | 19,494 | 12,077 | 36 | 13 | 9 | `msx2_wd` | -119 | +0 | +0 |
| `msx2_wd_rom` | N3 XDC (matched no cell: no effect) | 19,592 | 12,132 | 36 | 13 | 9 | `msx2_wd` | -21 | +0 | +0 |
| `msx2_wd_rom_rtl` | N3 rom_style attribute in rtl | 19,695 | 12,230 | 36 | 8 | 9 | `msx2_wd` | +82 | +0 | -5 |
| `msx2_wd_mfm` | N4 WD, MFM only | 18,802 | 11,702 | 36 | 13 | 9 | `msx2_wd` | -811 | +0 | +0 |
| `msx2_tc_tc2` | N4 TC + N5 (MF = 1, hds2/3 out) | 20,838 | 12,244 | 36 | 13 | 9 | `msx2_tc` | -1,080 | +0 | +0 |
| `msx1_nl` | N1-N4 + N3(rtl) | 15,457 | 9,422 | 20 | 3 | 9 | `msx1` | -1,173 | +0 | -5 |
| `msx2_wd_nl` | N1-N4 + N3(rtl) | 18,445 | 11,567 | 36 | 8 | 9 | `msx2_wd` | -1,168 | +0 | -5 |
| `msx2_tc_nl` | N1-N5 + N3(rtl) | 20,479 | 12,109 | 36 | 8 | 9 | `msx2_tc` | -1,439 | +0 | -5 |
| `full_nl` | N1-N5 + N3(rtl) | 22,605 | 14,086 | 36 | 8 | 9 | `full` | -1,776 | +0 | -9 |
| `msx2_wd_scc1` | L1 N_SCC = 1 | 19,060 | 11,689 | 36 | 13 | 9 | `msx2_wd` | -553 | +0 | +0 |
| `msx2_wd_notape` | L4 no cassette | 19,404 | 11,958 | 36 | 13 | 9 | `msx2_wd` | -209 | +0 | +0 |
| `msx2_wd_noflash` | L5 no flash | 18,046 | 11,792 | 36 | 13 | 9 | `msx2_wd` | -1,567 | +0 | +0 |
| `msx2_wd_kbd` | L6 keyboard stubbed | 18,977 | 11,656 | 34 | 11 | 9 | `msx2_wd` | -636 | -2 | -2 |
| `msx2_wd_nodisk` | L7 no disk (WD2793 + fdd stubbed) | 16,663 | 10,418 | 34 | 13 | 9 | `msx2_wd` | -2,950 | -2 | +0 |

- N3 by XDC measured nothing: `get_cells` found no cell (Common 17-55, after Designutils 20-1307 in the first run); the attribute in `IKAOPLL_op.v`/`jt49_exp.v` gives RAMB18 -5, LUT +82.
- N1 is -225, not -700..780, and as measured it removes function (the N1 row). In `msx2_wd_reg` against `msx2_wd`: `TV80_Reg` 809 LUT
  and 128 FF -> 680 LUT (648 + 32 LUTRAM) and 0 FF; TV80's own logic 2,233 -> 2,157 LUT and 466 -> 422 FF: the M1 copy of BC/HL/IX/IY
  and what it feeds (block I/O flags, MEMPTR) folded away, 76 LUT and 44 FF of the 225. With N2 as well (`_nl`) `TV80_Reg` is 423-431
  (391-399 + 32 LUTRAM). The fixed form brings the 76 back and adds 32 LUTRAM: ~-117, so every `_nl` base below is +108 OOC (estimate;
  in the combined runs N1 and N2 interact, the CPU is -406 against -284 for the two single levers, so N1's share there is not exactly
  -225; WP5 measures the fixed form). N4 WD -811 (est. 650-800), TC with N5 -1,080 (est. 1,100-1,350). The sums of the single levers on `msx2_wd` (-225 -119 +82 -811 = -1,073) and the combined `msx2_wd_nl` (-1,168) differ by 95.
- L5 -1,567 (est. ~600): the stub holds `flash_bus.data_valid` at 0 and `sdram_req` at 0, so what they feed collapses too. L1 -553 (est. 440-470), L4 -209 (est. 250-400), L6 -636 and -2 RAMB36, -2 RAMB18, L7 -2,950 and -2 RAMB36. What the stubs stand for is under "Lossy levers, realistic" below.
- The `_nl` runs leave the bases at `msx1_nl` 15,457, `msx2_wd_nl` 18,445, `msx2_tc_nl` 20,479, `full_nl` 22,605 OOC LUT, and 8 RAMB18
  (`msx1_nl` 3). With N1 in its fixed form (+108): **15,565, 18,553, 20,587, 22,713** (used from here on).

| Host top (flat design, synthesis only, before `opt_design`; example layer2 as the MSX picture path) | LUT | FF | RAMB36 | RAMB18 | DSP | tiles | dLUT | dRAMB18 |
|---|---|---|---|---|---|---|---|---|
| as published (`features = "jtag"`) | 14,051 | 17,829 | 19 | 15 | 35 | 26.5 | | |
| no JTAG debug master (N6; `features = "none"`) | 12,990 | 16,624 | 19 | 11 | 35 | 24.5 | -1,061 | -4 |
| `NO_NET` (L3) | 13,364 | 16,842 | 19 | 11 | 34 | 24.5 | -687 | -4 |
| both | 12,287 | 15,684 | 19 | 7 | 34 | 22.5 | -1,764 | -8 |

The published flat design after `opt_design` and routing is 13,236 LUT (`report_utilization`, depth 4; the 14,051 above is the synthesis count of the same design: `opt_design` takes ~800 off). In it: `ultimate_sys` 4,750, `hdmi_out` 4,485, `ddr2_ctrl` 776, `jtag_dbg` 665, **`layer2` (the example's, which the shell replaces) 631**, `c64u_keyboard` 293, `mig_arb` 257, `trx_tone` 222, `rmii_transceiver` 137, `con_ring` 121 (+4 RAMB18). In synthesis without JTAG, `con_ring` is 18 LUT (121 with it) and `layer2` 561 (641; its JTAG read sees constants).
- N6 measured -1,061 LUT (est. 690-734) and -4 RAMB18; L3 -687 (est. ~730) and -4 RAMB18, as estimated. Together -1,764 and -8 RAMB18. `features = ""` would not have switched JTAG off: empty means the default `jtag` (`tools/build_core.tcl:36-37`).
- The example's `layer2` is 631 LUT after routing, inside the -500..-900 the shell estimate nets out; 6.5.1 now nets out 631.

**Host switches at the flat count.** The switch figures are synthesis counts (14,051 before `opt_design`), the budget is the routed count
(13,236): `opt_design` takes 815, 5.8 %. Proportionally N6 is -1.0k and L3 -0.65k. The blocks they remove lose less than that in
`opt_design` (`jtag_dbg` 674 -> 665, `con_ring` 121 -> 121, `rmii_transceiver` 138 -> 137; `pktport_host` 42 -> 23; the loss sits in
the top glue 319 -> 41, `ultimate_sys` and `hdmi_out`), so the flat savings are N6 -1.0k..-1.06k and L3 -0.65k..-0.69k. Used below:
-1.0k and -0.65k, at every point of the range. 80 of N6's 1,061 is the example layer2's JTAG read (641 -> 561); our shell's `msx_jrd`
sees the same constants, so the figure carries over.

**Adoption (what WP5 builds from the lever copies).**
- N2, N4 WD, N5: as measured. N4 WD ties a pin no in-scope definition sets (`fdc.sv:56`), so it changes no behaviour.
- **N1 is not adoptable as measured** (the N1 row): its fixed form keeps the M1 copy of BC/HL/IX/IY through a second RAM32M set. The CPU
  bench gets two checks: an OUTI / JR NZ loop that ends, and the flags of INI/IND/OUTI/OUTD and their repeats against openMSX
  (`CPUCore` BLOCK_IN/BLOCK_OUT); a control with the copy tied to 0 must fail them.
- N3: the attribute in patched copies of `IKAOPLL_op.v` and `jt49_exp.v` (with `.diff`); the XDC is dropped. -5 RAMB18 for +82 LUT
  (`msx2_wd`), -9 RAMB18 in `full`.
- **N4 TC is not adoptable as measured.** The lever forces `MF` to 1 in every command (`measure/lever/tc8566af.sv.diff`), so an FM
  command reads the image as MFM and returns the data. Upstream returns the data too, FM-modulated
  (`peripheral/FDC/TC8566AF/tc8566af.sv:4518` `mfm = MF`, `msx/devices/tc8566af.sv:104` `FDD_bus.MFM`, `receive.sv:65-69`). A real drive
  with an MFM disk ends the command after two index holes with IC = 01 and MA. N4 counts as "no loss" only because it does what the real
  drive does; the lever does what neither the drive nor upstream does. For reads that succeed it is no regression against upstream: the
  bytes are the same. It is still a gap, and it has to be closed before adoption.
  Fix: latch the command's MF bit in a register of its own that only blocks the ID-mark match (`es_IAM0`,
  `rtl/patched/tc8566af.sv:1301` and the same state of the other commands). The internal MF stays 1, so every FM branch still folds, and
  the existing two-index-hole timeout (`:1236-1256`, `sIC <= 2'b01`, `sMA`) answers. A few LUT; WP5 measures it, and until then
  `msx2_tc_nl` and `full_nl` are low by that much. FORMAT A TRACK with MF = 0 then writes MFM: a `.DSK` holds no density. So an FM
  read of a track the program has just formatted in FM is refused, where a real drive reads it: rare, a known difference recorded in the
  TC bench.
- N6: `features` non-empty without `jtag` in release builds (`"none"`); Alex's, with the option (decision 3).

**Lossy levers, realistic.** What each measured figure stands for, in OOC LUT on `msx2_wd`; in the flat design x f, except L3.

| # | Measured | What the figure stands for | Used below | After R1-R3 |
|---|---|---|---|---|
| L1 | -553 (the define) | exact: one `scc` (928 -> 445) and the CPU's share | -553 | same |
| L3 | -687 synthesis, -4 RAMB18 (host) | flat -0.65k..-0.69k (above) | -650 flat | same |
| L4 | -209 (`cass` 195) | the core part; the shell's tape part is not in it | -209 | same |
| L5 | -1,567 | **the saving, not only a bound**: every block that shrank is flash-only. `flash` 596; `memory_upload` -499 and `nvram` -504 are the flash write addressing, not tables: `memory_upload` keeps its 2,092 FF and 216 LUTRAM (`ram_flash` stays), `nvram` loses only 26 FF. What goes: `fl_we_q`/`fl_addr_q` (28 FF) and the four `fl_off`/`fl_chip`/`fl_hit`/`fl_blk` paths (`nvram.sv:111-127`), the `fl_map` set decode (`:278-281`); Vivado books part of it under `memory_upload`, whose `flash_area` registers the comparators read. All of it is fed only by the flash engine's write (`fl_we`/`fl_addr` = `flash_req`/`flash_addr`, `msx_system.sv:463-465`). `fl_map` stays, as it is also loaded from the saved image (`nvram.sv:447`). CPU and slots -50. A build without flash types removes more (the ascii16x/kuc mappers, `fl_map`, the NV flash image), so ~1.5k is not optimistic | -1,500 | ~-600: R1 and R2 replace the loader's and the NV side's flash parts anyway |
| L6 | -636, -2 RAMB36, -2 RAMB18 (whole keyboard stubbed) | an upper bound. Character mode alone is `pc_rom` (2 RAMB36), `chr_ram` (1 RAMB18) and the search and typing states of `msx_key`'s 346 own LUT; the positional path (`kbd_ram`, the event FIFO, `row_pos`: `keyboard.sv:40,73,109,216,394`) stays | ~-400, -2 RAMB36, -1 RAMB18 (estimate from the rows) | 0: R3 removes the same blocks and loses nothing, so L6 is never the better choice |
| L7 | -2,950, -2 RAMB36 (on the base) | after N4 less: N4's -811 lies inside the WD chain (`msx2_wd_nl`: WD2793 1,055 + `fdd` 882) | -2,139 (WD); the TC chain is 3,925 (`msx2_tc_nl`) | -2.0k (R1 takes the loader's 160) |

**After the measured levers** (N1 fixed, N2-N5 OOC; N6 -1.0k flat; f and shell of 6.5.1; over (+) or under (-) the 87 % line).

| Variant | OOC `_nl` measured -> with N1 fixed | Core side low / middle / high | Over 15,214 with N6: low / middle / high | Over the 80 % line |
|---|---|---|---|---|
| `msx1` | 15,457 -> 15,565 | 15,939 / 17,511 / 19,084 | -275 / 1,297 / 2,870 | 2,095 / 3,667 / 5,240 |
| `msx2_wd` | 18,445 -> 18,553 | 18,688 / 20,380 / 22,072 | 2,474 / 4,166 / 5,858 | 4,844 / 6,536 / 8,228 |
| `msx2_tc` | 20,479 -> 20,587 | 20,559 / 22,333 / 24,106 | 4,345 / 6,119 / 7,892 | 6,715 / 8,489 / 10,262 |
| `full` | 22,605 -> 22,713 | 22,515 / 24,373 / 26,232 | 6,301 / 8,159 / 10,018 | 8,671 / 10,529 / 12,388 |

Arithmetic: core side = OOC x f + shell (e.g. `msx1` low 15,565 x 0.92 + 1,619 = 15,939); over = core side - 15,214 - 1,000 (N6);
the 80 % line is 2,370 lower. Without N6 add 1,000 to every "over".

**Minimal lossy sets** (fewest levers that reach the 87 % line; L1-L7 as "Used below"; in brackets what is left under it):

| Variant | Middle | High |
|---|---|---|
| `msx1` | L7 alone (0.76k; the disk), L5 alone (0.14k), or L1 + L3 + L4 (0.08k) | L5 + L7 (0.77k), or L1 + L3 + L4 + L5 (0.04k: even); L3 + L7 is 0.08k over |
| `msx2_wd` | L7 + L5 + L3 (0.02k over: even) | none: L1 and L3-L7 together leave 0.4k over |
| `msx2_tc` | none: the small levers leave 2.9k; without its disk it is the disk-less MSX2/2+ of `msx2_wd` + L7 | none |
| `full` | none short of both disk controllers and every small lever | none |

**Block RAM, whole tiles** (tile = one RAMB36 or two RAMB18; core and shell RAMB18 pair among themselves, host RAMB18 alone for
"certain").
- Beside the host: 75 - 17 RAMB36 = 58. Host RAMB18 15 as published: 58 - 15 = **43 certain** (58 - 8 = 50 if they pair). With N6
  11: **47** (52). With N6 + L3 7: **51** (54).
- Core + shell, MSX2/2+ and `full`: RAMB36 36 + 6 = 42; RAMB18 13 + 1 = 14 -> 7 tiles, **49**. With N3: 8 + 1 = 9 -> 5 tiles (the ninth
  takes a tile alone), **47**: N3 saves 2 whole tiles here and 4 in `full` (18 -> 9 RAMB18) for +82 LUT.
- `msx1`: 26 + (3 + 1 -> 2) = **28** with N3.
- So N6 turns the certain 43 into 47: MSX2/2+ with N3 fits with no tile spare; with L3 as well, 4 spare. Without N6, 4 over.
- R3 takes `pc_rom` (2 RAMB36), `chr_ram` and `kbd_ram` (2 RAMB18): 40 + (7 -> 4) = 44. R2-R4 (6.5.3): 42. L7: 45.


#### 6.5.3 Step 4: our own implementations of upstream parts

| # | Part (row in `full`) | Today (code) | Ours | Saving | Effort | Risk |
|---|---|---|---|---|---|---|
| R1 | `memory_upload` 4,120 LUT, 2,185 FF, 216 LUTRAM (17 %) | Parses the machine pack, the firmware pack and `vampier.db` in DDR2 at load time. Fills `io_device[32][3]`, the slot expanders, the block/RAM lookups by `layout_id`, `lookup_SRAM`, `flash_area`, `msx_config` (`memory_upload.sv:19-56`), and copies the ROMs into system memory | The app computes the same tables (it writes the packs byte for byte already, WP8) and writes them into a register file and the two lookup RAMs. The app writes the ROM bytes itself into system memory in the app's window (3.2: 0x01000000-0x03FFFFFF, 32 MiB of it freed when staging goes), which needs WP3b's new DDR2 map; R2 needs that window anyway. (The other way, the copy engine of 3.4, is P14's shell logic and not in the shell table of 6.5.1: it would add its LUT to R1.) | -2.9k..3.5k (0.6k-1.2k left; with the app's window, nothing more in the shell) | L | M: every loader behaviour must be reproduced (firmware switch, reload, eject, cartridge configuration, flash areas, error codes). Proof: an equivalence bench, the vendored `memory_upload` in Verilator on each pack against the app's table writes, all 252 machines and the cartridge cases of S5/S6 |
| R2 | `nvram` 1,613 + `nvram_hps` 201, the NV side of `blockDevMux`; in the shell the EXT port, the save window FSM and the NV sector path | Main_MiSTer's NV protocol and a save window under halt (4.5) | Needs R1 with system memory in the app's window. The app reads and writes SRAM and flash images directly. The RTC, S1985 and Matsushita RAMs go through a small device-RAM port while the gate is shut. The app finds dirty images by comparing with the last saved copy | -1.5k..1.7k core, -0.2k..0.5k shell | L | M. Removes risk 3 rather than proving it; WP10 shrinks |
| R3 | `keyboard.sv` 521, `kbd_ram`, `chr_ram`, `pc_rom` | PS/2 events translated by position and by character in RTL (`keyboard.sv:73,82,92`) | The app translates (it already holds the 2 layouts and 29 character tables, 4.1). The core keeps a 16 x 8 matrix written through `ps2_key` | -420..470, -2 RAMB36, -2 RAMB18 | M | L |
| R4 | WD2793 1,523, TC8566AF 3,721, `fdd` 1,250 (6,497) | The drive model MFM-modulates each sector of the `.DSK` and the controller demodulates it, and back on a write. The medium is a plain sector image (`fdd.sv:62-68`: 720/640/360/320 KB only), so nothing the bit level adds reaches the software | A WD279x face and a µPD765/TC8566AF face (registers, commands, status, DRQ and INT timing in machine clocks) on a shared sector buffer that talks to the sector service | Both FDCs in one bitstream: 4,964 (`full_nl`) -> 1.9k-2.8k, saving 2.2k-3.1k. Each face alone carries the shared sector buffer and its link to the sector service (~0.2k-0.3k, estimate), which both faces share once; consistent with "both": WD with drive 1,937 after N4 (measured, `msx2_wd_nl`) -> 0.85k-1.25k, saving 0.7k-1.1k; TC 3,925 after N4/N5 (`msx2_tc_nl`) -> 1.25k-1.85k, saving 2.1k-2.7k. (The first version had 0.7k-1.0k and 1.0k-1.5k, whose sum was below "both"; if those hold, "both" is 1.4k-2.3k and B and C gain ~0.5k.) | WD L, TC L-XL (the TC face serves the 8 TC machines) | M: disk-ROM polling and status behaviour. WD proven with C-BIOS's disk ROM (S7), TC with our Z80 program and a Panasonic ROM on the board (S15) |

- An alternative form of R4: the app serves the FDC commands while the gate holds the machine (3.3), so machine time does not move. The
  core keeps only the register faces and a buffer (~0.3k-0.6k for both). That saves ~1k more, but the mechanism is new. XL, risk M-H.
- Not candidates: TV80a beyond N1/N2, the V99 (2.1k-2.6k), IKAOPLL, slots and mappers (829). No smaller equivalent is known; the mapper set
  follows decision 1.

**What step 4 reaches** (the bases after N1 fixed, N2-N5 and N6 of 6.5.2; R1-R4 at the middle of their estimates, which have no code:
R1-R3 5,245 OOC (4,820-5,670) + 350 shell (200-500), R4 as in its row; f and shell of 6.5.1; over (+) or under (-) the 87 % line at
low / middle / high; in brackets the middle point with R1-R4 at the two ends of their own ranges):

| Variant | R1-R3 | R1-R4 |
|---|---|---|
| `msx1` | -5.5k / -4.1k [-4.6k..-3.5k] / -2.7k | |
| `msx2_wd` | -2.7k / -1.2k [-1.8k..-0.7k] / +0.3k | -3.5k / -2.1k [-2.8k..-1.3k] / -0.6k |
| `msx2_tc` | -0.8k / +0.7k [+0.2k..+1.3k] / +2.3k | -3.0k / -1.5k [-2.4k..-0.7k] / -0.1k |
| MSX2/2+ with both FDCs, `N_OPLL = 1`, no TMS (OOC 21,756 after N1 fixed-N5: `msx2_tc_nl` 20,479 + the WD2793 1,049 + ~120 CPU and decode + 108; or `full_nl` - the TMS 584 - the second OPLL ~970 + the V99's growth without the TMS 452 + 108 = 21,611) | +0.2k / +1.9k / +3.5k | **-2.2k / -0.7k [-1.6k..+0.3k] / +0.9k** (OOC 13,897; 13,022-14,772) |
| all 252 (`full`, two OPLL) | +1.1k / +2.8k / +4.4k | -1.3k / +0.3k [-0.7k..+1.3k] / +1.8k (OOC 14,854) |

- Arithmetic, MSX2/2+ with both FDCs at the middle: 21,756 - 5,245 - 2,614 = 13,897 OOC; x 0.96 + 2,569 - 350 = 15,422; - 16,214 =
  -792. With the rewrites at their low end: 21,756 - 4,820 - 2,164 = 14,772; x 0.96 + 2,569 - 200 - 16,214 = +336.
- R1 alone: `msx1` -3.2k / -1.8k [-2.1k..-1.5k] / -0.3k, so MSX1 fits the 87 % line everywhere without a lossy lever.
- Against the 80 % line add 2.4k: at the middle only MSX1 with R1-R3 lies below it (-1.7k); MSX2/2+ with both FDCs is 1.7k above it,
  all 252 2.6k.
- Lossy levers after R1-R3 save less: L5 only its `flash` module (~0.6k), L6 nothing, L7 ~2.0k.
- Tiles: VRAM 32 + shell 6 RAMB36 (`pc_rom` out by R3, the track buffer by R4); RAMB18 5 core (`chr_ram`, `kbd_ram` out by R3, `nvram`'s
  buffer by R2) + a sector buffer + tags = 7 -> 4 tiles; **42**, against 47 certain with N6 (5 spare), 43 without (1 spare). The same for
  all 252 in one.

**The "vendored pristine" rule.** A replaced module stays vendored unchanged in `vendor/` and is no longer compiled. Our file lives in
`cores/msx/rtl/own/` with its own header: GPL-3.0-or-later where written from the interface, GPL-3.0-only where derived from the
TC8566AF code. NOTICE lists it as "replaced by". S1 still proves the vendored tree. Upstream fixes to these modules then no longer flow in
by themselves; the pack format is pinned with `createComp.py` at `0aac8a5`. D1's "vendored unchanged" then holds for the tree, not for
what is compiled. That is part of decision 3.

#### 6.5.4 Options for Alex (decision 3)

**What fits means.** Two lines, in k LUT under (-) or over (+):
- **87 %** (15,214 beside our host): no bigger than the largest flat design that ever routed on this part (MultiCore's C128 `b_r6`, WNS
  +0.039 ns, overlay stubbed, never run on the board). A ceiling; above it there is no precedent.
- **80 %** (12,844): below it routing is expected (6.5).
- Between the two a build may route, and any later change can flip it. The first to fail is the host's 100 MHz domain, +0.084 ns today
  at 40.6 % (risk 13); its remedy is a floorplan or host changes, not LUT levers.
- Every figure includes WP5's no-loss levers (N1 fixed) and N6; without N6 add 1.0k, and the certain tiles drop from 47 to 43. R1-R4 at
  the middle of their estimates (no code); in brackets the middle point with the rewrites at the ends of their own ranges. Single
  estimates of this design missed by a factor of 2-3 either way (N1, L5, N6). The 80 % column is the same build as the first figure of
  each 87 % cell; "share" is host + core side of the part's 32,600 LUT at the middle.

| | On the board | Costs: rewrites, lossy levers, bitstreams | 87 %: low / middle [range] / high | 80 %: low / middle / high | Share |
|---|---|---|---|---|---|
| A, lossy | MSX1 only: 131 machines (HitBit MSX1, Philips, C-BIOS MSX1, ...), cartridges, disk (WD2793), cassette. No MSX2/2+ (HB-F700P, HB-F1XD, FS-A1F, ...) | No rewrite. Middle L5 (flash cartridges; changes decision 1) or L7 (the disk); high L1 + L3 + L4 + L5. One bitstream, 28 tiles | -0.3 (no lever) / -0.1 (L5) / 0.0 (L1 + L3 + L4 + L5) | +2.1 / +2.2 / +2.3 | 87 % |
| A, R1 | as A | R1 (L) instead of every lossy lever; R3 (M) adds 0.45k. One bitstream, 28 tiles | -3.2 / -1.8 [-2.1..-1.5] / -0.3 | -0.8 / +0.6 / +2.0 | 82 % |
| B | All 252 as two bitstreams: MSX1 (131) and MSX2/2+ (121) with both FDCs | R1 (L), R2 (L), R3 (M), R4: WD face (L) and TC face (L-XL, for the 8 TC machines). At the high end L3 + L1. Second core id; 42 tiles | MSX2/2+: -2.2 / -0.7 [-1.6..+0.3] / +0.9 (L3 + L1: -0.4) | +0.2 / +1.7 / +3.2 | 85 % |
| C | All 252 in one bitstream (two OPLL) | B's work; at the middle L3, at the high end L1 + L3 + L4 + L5. One bitstream, 42 tiles | -1.3 / +0.3 [-0.7..+1.3] (L3: -0.4) / +1.8 (L1 + L3 + L4 + L5: -0.2) | +1.1 / +2.6 / +4.2 | 88 % |
| D | All 252 as three bitstreams: MSX1, MSX2/2+ with WD2793 or no disk (113), MSX2/2+ with TC8566AF (8) | R1-R3, no R4. TC bitstream: L3 + L1 at the middle; at the high end no lossy set closes it. Third core id; 44 tiles | WD: as G. TC: -0.8 / +0.7 [+0.2..+1.3] (L3 + L1: -0.4) / +2.3 (every small lever: +0.3) | TC: +1.5 / +3.1 / +4.7 | TC 90 % (86 % with L3 + L1) |
| E | All 252 as two bitstreams; MSX2/2+ (121) without a disk drive | R1 (L) and L7 (the disk; most European MSX2 software comes on disk); at the high end L3 + R3. Second core id; 45 tiles | MSX2/2+: -2.3 / -0.8 [-1.1..-0.5] / +0.7 (L3 + R3: -0.4) | +0.1 / +1.6 / +3.0 | 85 % |
| G | 244 as two bitstreams: MSX1 and MSX2/2+ with WD2793 or no disk (113). Left out: the 8 TC machines, Panasonic FS-A1F, FS-A1FM (MSX2), FS-A1FX, FS-A1WX, FS-A1WSX, Sanyo PHC-70FD, PHC-70FD2, Al Alamiah AX370 (MSX2+) | R1 (L), R2 (L), R3 (M), no R4; at the high end L3 (or R4's WD face). Second core id; 44 tiles | MSX2/2+: -2.7 / -1.2 [-1.8..-0.7] / +0.3 (L3: -0.4) | -0.3 / +1.2 / +2.6 | 84 % |

- Every MSX2/2+ bitstream of B, D, E, G has one OPLL (L2: no FM-PAC beside a built-in MSX-MUSIC, the 15 MSX2+ with OPLL); only C
  keeps two.
- In B, D, G the MSX1 bitstream carries R1-R3: -5.5 / -4.1 / -2.7, 75 %, the only bitstream under the 80 % line at the middle (-1.7).
  In E it carries R1: as "A, R1".
- **F, beside any option:** ask MultiCore for a smaller host. A `NO_C64VIDEO` switch: in our flat design `vic_scaler` is 93 LUT + 1
  RAMB36 and `c64_text` 205 LUT (T164 had ~360 LUT + 4 RAMB36; not measured as a switch). It helps every option by ~0.3k and 1 tile and
  decides none. A partial-reconfiguration path is closed (ADR-0065, Alex 2026-12-04).

**The two-step path** (a choice of its own, beside A-G: section 8, decision 3).
1. Now: WP5's no-loss half (N1 fixed), WP-R1 and WP-R3, WP3a's clock, gate and registers; WP8 beside. Each rewrite measured by its own
   OOC variant.
2. With R1 and R3 measured: A (R1), B, C, D, E or G, before WP3a's EXT port and save window (A builds them, B-G replace them with R2) and
   before WP3b (R1's DDR2 map).
- No work is lost unless step 2 answers A with lossy levers; then R1 (L) and R3 (M) were not needed. "A, lossy" itself cannot wait for
  step 1: it builds WP3a's EXT port and WP3b as written.

**Dominance: none.**
- "A, lossy" is the cheapest and sits at the 87 % line at every point (86-87 %), 2.1k-2.3k above the 80 % line, for 131 machines.
  "A, R1" costs R1 and lies 5 points lower.
- G is the first part of B and of D. B = G + R4 (L and L-XL) and brings the 8 TC machines. D = G + a third bitstream that needs L3 + L1 at
  the middle and does not fit at the high end.
- B and C are one piece of work; the measured total decides one bitstream (C) or two (B). At the low end C is the better result (all 252
  in one bitstream, two OPLL, no lossy lever); at the middle it needs L3, at the high end four lossy levers, where B needs none beyond L2 at
  the middle and L3 + L1 at the high end.
- E saves R2 against G (and R3 at the middle) and loses the disk on every MSX2/2+ machine.
- So it is machines against rewrites, Alex's: 131 (A, none or R1), 244 (G, R1-R3), 252 (B/C, R1-R4).

**Debugging after N6.** N6 takes the JTAG debug master out of the release build: the trxdbg console, every debug register, the JTAG DDR2
port, `msx_jrd` (`top.v:1229-1244`). A release build keeps what the app reads through the register window (status, statistics) and shows.
A dev build with the master is 1.0k LUT and 4 RAMB18 larger (43 certain tiles):
- MSX1 with R1-R3: -4.5 / -3.1 / -1.7, full debug everywhere. "A, R1": -2.2 / -0.8 / +0.7. "A, lossy": +0.7 at the low end with no
  lever, so its dev builds need more lossy levers than its release.
- B's MSX2/2+: -1.2 / +0.3 / +1.9. Without Ethernet (L3) in the dev build: -1.8 / -0.3 / +1.2; at the high end the dev build also leaves
  out a part not under test (the TC face, ~1.3k).
- G's and D's WD bitstream: -1.7 / -0.2 / +1.3, but 44 tiles against 43; with L3 (47) -2.4 / -0.9 / +0.6. A C dev build is B's.
- For board bring-up this means: the bitstream that ships is never the one debugged over JTAG. S15 and the statistics of risk 7 run on
  dev builds. A fault only the release build shows (placement, the host's timing at 85 % and more) is visible only through the app.

---

## 7. Risks and unknowns, ranked

| # | Risk | Resolved by |
|---|---|---|
| 1 | **Fit (measured, 6.5):** no variant fits as upstream wrote it; after the no-loss levers (N1 fixed) and N6, MSX1 is 1.3k and MSX2/2+ 4.2k-6.1k LUT over the 87 % line at the middle; every MSX2/2+ option needs step 4, whose sizes are estimates without code (their own range moves B's middle from 1.6k under to 0.3k over), and lands above the 80 % line | decision 3 (6.5.4), possibly in two steps (R1 + R3 measured first); each rewrite measured by its own OOC variant before the next is started |
| 2 | Vivado 2024.1 refuses MSX_MiSTer's SystemVerilog (interface arrays, struct-array ports `memory_upload.sv:43`, `'{default:...}` `:76`, casts `msx_system.sv:163`, block-local `logic` in `always_ff` `memory_upload.sv:85`) | `:558` patched up front (1.3); Verilator lint in WP2; the OOC entry of `build.tcl` pushed with WP2 is the first Vivado elaboration, before WP3 builds on the shell (2.5); a refused construct becomes a patched copy. **Found by Vivado in WP2:** `package FDC` collides with the unisim primitive (Synth 8-11475), a package may not name `$unit` (Synth 8-10854), a bare `output` driven in an `always` block is refused (five copies). **Open, not closed by synthesis:** 47 Synth 8-7137 warnings ("set and reset with same priority") in vendored files: `VDP/` (vdp_register 7, vdp_sprite 7, vdp_ssg 3, vdp_text12, vdp_command), `VDP18/vdp18_col_mux` 3, the FDC (seekcont 4, fmdem/mfmdem 2 each, ...), jt49 (3). Example `vdp_register.sv:463` loads `FF_SPVDPS0RESETREQ <= ~SPVDPS0RESETACK` in the asynchronous reset branch (not a constant: a flip-flop with PRE and CLR driven by logic); it can differ from Quartus only while reset is active, and the Verilator bench runs the source, not the netlist. A board fault in the VDP sprite collision, the FDC seek or the PSG envelope looks here first |
| 3 | NV protocol and save window: the 2 s deadline, EXT only with the gate open, the window under halt, the FDC busy at an exit | `sim/nv/` with three controls, app host test, S6/S12/S15 on the board |
| 4 | Block RAM: measured 59 RAMB36 + 33 RAMB18 with host and shell = at least 76 tiles of 75 (2.4); MSX2/2+ 49 tiles against 43 certain (6.5.1); with N3 47, against 47 certain with N6 (no tile spare) | `N_OPLL = 1` (in the variants), N3 as the rtl attribute, N6, L3, R3, R4 (6.5.2, 6.5.3) |
| 5 | Pacer exactness: a `msx_free` consumer that ignores the advance rule, the CE path timing | S4 with four controls; CE path in `timing.rpt` |
| 6 | No raw USB keyboard for a core (`keys_read` gives the C64 matrix, `api.md` 4.15.15): MSX keys without a C64 twin have no way in | request to MultiCore before WP16 (12) |
| 7 | Board DDR2 latency differs from the model; held share too high | statistics registers read over JTAG on the board |
| 8 | Several bitstreams: duplicated trees, several cores in the host menu | requests of section 12; fallback generator of 6.4 |
| 9 | Licences: header-less files, `vdp_access_slots.sv` after openMSX, binary notices | WP1; the upstream question (12) |
| 10 | Pack drift from `createComp.py` | S5 |
| 11 | P14 touches ~40 vendored modules | patched copies with diffs, one XL package last; N1 takes away the CPU registers' all-pairs read (P14 reads them through the RAMs' read ports while the CPU is stopped); R1/R2 with system memory in the app's window let the app read and write system memory directly (no copy engine) |
| 12 | Audio pitch and RTC drift under stalls | held share < 1 % expected; RTC set from the wall clock |
| 13 | **Host timing at a fuller part:** the published flat build (`timing.rpt` of `bit-msx-a52f6a4a052852f6`) has `cpu_mmcm` (100 MHz) at WNS +0.084 ns with 40.6 % LUT, `pix_mmcm` +0.532 ns. Every option's largest bitstream ends at 82-90 % of the part at the middle (6.5.4); the only precedent at 87 % closed with +0.039 ns. The MSX clock (21.477 MHz, 46.6 ns) is not the issue | the flat build of WP5 per bitstream (S3, WNS >= 0); if the 100 MHz domain fails, a floorplan for it or host changes asked of MultiCore (12), not LUT levers. With N6 the release build cannot be inspected over JTAG (6.5.4) |

---

## 8. Decisions for Alex, in the order the work needs them

1. **Before WP2 — cartridge types — DECIDED 2026-12-18 (Alex: "Ich sage mal ja", as proposed):** in: ROM (flash types included), FDC
   cartridges, SCC, SCC+, FM-PAC, Game Master 2, MegaSCC 1/2, MegaRAM ASCII-8/16; out: MegaFlashROM SCC+ SD, Yamanooto, MoonSound, MSX-MIDI.
2. **Before WP3a — notices with published bitstreams:** a `bit-msx-<key>` entry holds `msx.bit`, `key`, `wns.txt`, reports and log, no
   notice (`bits.py:129-137`), while Wallner's T80 licence and the ESE terms want the notice with a synthesized redistribution; WP3a's push
   is the first entry with TV80a and the VDP inside. I recommend the request to core-example (12) and, until it ships, entries whose release
   text names their commit (`bits.py:178`), whose tree carries `NOTICE`.
   **ESE terms against GPL-3.0 (§10/§12) in one bitstream — DECIDED 2026-12-18 (Alex, option a: "Ja, das machen wir mit den Cern
   Licence teile in MultiCore auch. Weiter. Wer was dagegen hat wird sich melden"):** distributed as MiSTer does, free and
   non-commercial, the conflict stated openly in `NOTICE` (1.4).
3. **Due now (the lever run is measured, 6.5.2), before WP3a's EXT port and save window and before WP3b, one question at a time:
   first whether to take it in two steps (R1 + R3 built and measured first, then the option; 6.5.4 "The two-step path"); then the fit
   option of 6.5.4 (A lossy or with R1, B, C, D, E, G; F is a request beside any of them); then N6, the JTAG debug master off in release
   builds (every figure of 6.5 assumes it: without it 1.0k LUT more and 4 certain tiles fewer; with it the release build has no JTAG
   debugging, and dev builds of the MSX2/2+ bitstream need L3 and at the high end one part fewer, 6.5.4 "Debugging after N6"); then,
   inside the option, the lossy levers it needs at the point of the range Alex accepts (6.5.2 "Minimal lossy sets", 6.5.4).** It moved
   forward from "before WP5": R1 and R2 change what WP3a and WP3b build (EXT port, save window, staging adapter, the DDR2 map of 3.2,
   P14's copy engine) and D1's "vendored unchanged" (6.5.3). The no-loss levers N1-N5, N7 are mine (6.3 step 1; N1 in its fixed form,
   N4 TC with the FM reply). "Fits" is given against both lines, 87 % and 80 % (6.5.4 "What fits means"). No recommendation: no option
   dominates; it is machines against rewrites (6.5.4 "Dominance").
4. **With decision 3, only if a split is chosen — how it reaches the user:** I recommend one core per bitstream in the host menu now and the
   core-to-core switch asked of MultiCore (12) for later.
5. **Before WP19 — savestates:** I recommend keeping P14 in scope as specified, with patched copies of ~40 vendored files, last.

Decided here (technical defaults): cartridge images up to 8 MiB a slot; a ROM found by name with a differing SHA1 is used and marked; cache
16 KiB 2-way; frame buffer 576 x 576; "Autosave SRAM" on by default; save names of 4.5; R800 paths and `eseRam` removed; the no-loss levers N1-N5, N7 of 6.5.2 (measured; N1 in its fixed form, N4 TC with the FM reply, 6.5.2 "Adoption"); benches local under
`nice -n 15` with timeouts.

---

## 9. Work breakdown

Step 1 (fork path, pipeline green) is done. S = one agent session, M = one to two, L = two to four, XL = more. Every package ends with
`ci/lint.sh core:msx` green, `msx.md` progress updated, own paths committed (context rule: past ~250k tokens finish, commit, hand over).

| # | Package | Inputs | Outputs (paths under `cores/msx/`) | Proven by | Size |
|---|---|---|---|---|---|
| WP1 | Vendor and provenance (P1) | upstream `0aac8a5`; 1.1-1.4 | `vendor/msx_mister/**`, `app/data/**`, `app/tools/vendor_msx_mister.py`, root `PROVENANCE.md`, `LICENSING.md`, `app/tests/test_vendor.cc` | S1 + byte-flip control | M |
| WP2 | Trim, RAMs, shell | WP1; 1.3, 2.1, 2.2 | `rtl/msx_package.sv`+`.diff`, `rtl/patched/msx_system.sv`+`.diff`, `rtl/stub/*.sv`, `rtl/msx_ram.sv`, `rtl/gen/*.mem`, `app/tools/mif2mem.py`, `rtl/patched/nvram.sv`+`.diff`, `rtl/msx_top.sv`, `sim/lint.sh`, `core.toml` `rtl`, `build.tcl` (one OOC entry, 2.5) | Verilator `--lint-only` clean; `--stage-only`; a green builder run whose log shows `msx_top` synthesized OOC | M |
| WP3a | Clock, gate, registers, layer2 (clock, gate, registers go ahead; EXT port and save window wait for decision 3: R2 removes them) | WP2; 2.3, 3.3, 4.5 | `layer2_msx.v`, `rtl/msx_clk.v`, `rtl/msx_regs.v` (status, download, EXT command port with enable framing and readback FIFO, STATUS `gate_open`/`nv_busy`/`upload_busy`/`nv_dirty`, save window FSM with kind and mode AUTO/EXIT, `info` latch, menumask, statistics), `rtl/msx_jrd.v`, `msx.xdc`, `app/gateware.toml` | `layer2_ports.py check msx`; `sim/l2/l2.sh` with its controls (halt rule, gate under halt with hold/window) | M |
| WP3b | DDR2 hub, uncached bridge, staging (waits for decision 3: with R1 the DDR2 map changes and the adapter serves the tape only) | WP3a, decision 3; 3.2, 3.4, 3.5 | `rtl/msx_ddr.v` (combining, `c_en` gap), `rtl/msx_mem.v` (uncached), `rtl/msx_avl.sv`, `sim/ddr/` | sim/ddr: order, combining, regions, download strobe; control `ready` one clock late fails | M |
| WP3c | Writer, audio, input, sector service skeletons | WP3a | `rtl/msx_fbw.v`, `rtl/msx_audio.v`, `rtl/msx_input.v`, `rtl/msx_hps.v` | `l2.sh` writer checks at 576 x 576 | M |
| WP4 | P3 measurement (**OOC half done 2026-12-18**, 6.2 "Measured"; **lever run done 2026-12-18**: 15 lever variants beside the 3 bases (18 entries of `variants.tcl`, 19 syntheses with `full`), host switches and the flat hierarchy, 6.5.2 "Measured"; **next: decision 3**) | WP2 | `build.tcl` with the variant loop, `measure/variants.tcl` (+ variant `defs`/`rtl` deltas), per-block per-variant table into `msx.md` | S3: the tables read from `bit-msx-<key>` (green) or `bitlog-msx-<key>-<n>` (red), the release named in `msx.md`; host switch shares (done: extra synthesis passes in `build.tcl`) | M (+ builder) |
| WP5 | Fit (the no-loss half can start now; the rest waits for decisions 3-4 and the chosen R packages) | WP4 | no-loss levers applied as patched copies with `.diff` (N1 in its fixed form with the M1 copy, N2, N4 WD, N5; N3 as the `rom_style` attribute in `IKAOPLL_op.v` and `jt49_exp.v`, no XDC; N4 TC with the FM reply of 6.5.2 "Adoption"; N7 for an MSX1 bitstream), each measured OOC; N6 (`features = "none"`) and the chosen lossy levers; variant ids or generator (6.4); green bitstream(s). Beside it: the check "no `measure/` file in the `rtl` list" moved into `app/tests/test_vendor.cc` (CI runs it; `sim/lint.sh:65-66` runs only locally); the stale comments `test_vendor.cc:421` ("18 copies": 20 copies, 40 files) and `measure/variants.tcl:8-9` (the `.v` copies of N3 missing) fixed; after decision 3 the OOC loop and the host passes (~40 of the run's 45 min) behind an environment switch, or kept on purpose | S3 per bitstream: LUT, tiles, WNS >= 0 (the 100 MHz domain, risk 13); the CPU bench: an OUTI / JR NZ loop ends, INI/IND/OUTI/OUTD flags and repeats against openMSX, control with the M1 copy tied to 0 fails; the TC FM reply in the TC bench (an FM READ DATA ends with IC = 01, MA) | M-L |
| WP6 | Machine bench (P2) | WP3 | `sim/machine/` (ideal memory), our Z80 test program and generator | S2: C-BIOS MSX1/MSX2/MSX2+ logo hashes, test program signature; control: one opcode wrong fails | L |
| WP7 | Cache (P4) | WP3b, WP6 | `rtl/msx_mem.v` cache, queue, ch2/ch3, flush, statistics; `sim/mem/` | S4, four controls; held share | L |
| WP8 | Machine table and pack writer (P5) | WP1; 4.1 | `app/tools/mkmachines.py`, `app/lib/machines.inc`, `app/lib/msxpack.cc`, `app/tests/test_pack.cc` | S5 incl. both firmware packs; control | L |
| WP9 | App core | WP7, WP8 | `app/lib/msx.cc` (hooks, F5 list, 4.2, errors), ROM lookup + "Scan ROM folder" (4.4), `app/desc.toml`, `app/sdk.toml`, record 8 list, `--files-old` | app host tests (load order, lookup); emulator round `ue2emu.toml` | L |
| WP10 | NV: SRAM, RTC RAM, S1985 RAM (as written without R2; with R2 it becomes the app's direct save and the device-RAM port, L) | WP3a, WP9 | `nv_service()`, `msx_hps` NV path, save window use, `media_flush`/`media_pending`, Autosave setting, `sim/nv/` | `sim/nv/` + three controls (4.5); app test of the EXT sequence, gate rule, names | L |
| WP11 | Cartridges (P6) | WP10, decision 1 | ROM A/B, mapper override, firmware cartridges, flash images of 8 MiB + 1 sector | S6: generated banked ROMs per mapper (bench); ASCII8-SRAM save only after a change; a flash case | L |
| WP12 | Disk (P7) | WP10 | `msx_hps` FDD path, app `.DSK` service, `app/tools/mkdsk.py` | S7: C-BIOS MSX-DOS 1 boot, read, write (WD2793); TC8566AF by the test program in `sim/machine/` | M-L |
| WP13 | Cassette (P8) | WP9 | CAS load, tape controls | S8: our `.CAS` with C-BIOS | S-M |
| WP14 | Picture (P9) | WP6 | geometry, TMS doubling, interlace, PAL/NTSC, `video_set_system` | S9: TMS screen 2, V9938 screens 5/7/8 hashes | M |
| WP15 | Sound (P10) | WP3c | decimator, silence under halt | S10: PSG, SCC, OPLL tones; silent when halted | S-M |
| WP16 | Input (P11) | WP9; MultiCore's answer (12) | C64 key table, USB keys, joysticks, pad, mouse | S11: every key's row/column; joystick and mouse bits | M |
| WP17 | Clock (P12) | WP10 | RTC vector from `wall_time` | S12: time after start; RTC RAM across a restart (board) | S |
| WP18 | Menu and media (P13) | WP9-WP17 | icon, slots, persist, progress, Reset, power cycle | S13 on the board | M |
| WP19 | Savestates (P14) | all; decision 5 | patched copies + diffs, chunked copy engine (queue drained before a save, cache invalidated after a restore), VRAM port, app save/load | S14: RAM, VRAM, registers equal after restore; control | XL |
| WP20 | Board session | WP18 | photos, notes into `msx.md` | S15 (with Alex's ROMs) | S (Alex) |

| WP-R1 | Loader tables by the app (6.5.3 R1), only if decision 3 chooses it | WP4 lever run, decision 3, WP8 | `rtl/own/` table register file and lookups, copy path or system memory in the app's window (3.2), app table writer, `sim/loader/` | equivalence with the vendored `memory_upload` over all 252 machines and S5/S6 cartridge cases; control: one table entry changed fails; its own OOC variant | L |
| WP-R2 | NV by the app (R2), only with R1 | WP-R1 | device-RAM port, app save/load of SRAM, flash and device RAMs | S6/S12 cases on the bench; control: a dirty image not saved fails | L |
| WP-R3 | Keys by the app (R3) | WP4 lever run, decision 3 | matrix module in `rtl/own/`, app translation from the tables of 4.1 | S11 for every key and character of the international table; control | M |
| WP-R4 | Disk at sector level (R4): WD279x face, TC8566AF face, shared sector buffer | WP-R1, decision 3 | `rtl/own/` faces, `sim/fdc/` | S7 (C-BIOS MSX-DOS boot, read, write); the TC test program; the vendored chain as the reference in the bench; control | L (WD), L-XL (TC) |

**22 packages** (WP3 counted as three), **plus WP-R1 to WP-R4 if decision 3 chooses them.** Parallel where inputs allow: WP8 beside WP3-WP7; WP15 beside WP14; WP-R3 beside WP-R1.

**Where each option of 6.5.4 starts** (after decision 3; in every option WP5's no-loss half and WP3a's clock, gate and registers go
first, and WP8 runs beside):
- **Two-step path:** WP-R1 and WP-R3 side by side, each measured OOC; then the option below, with WP3a's EXT port, save window and WP3b
  held until it is chosen.
- **A, lossy:** WP3a with the EXT port and save window, WP3b-c as written (NV protocol, staging), then the flat measurement and the lossy
  levers Alex accepts.
- **A, R1:** WP-R1 (WP-R3 beside it for the high end) before WP3b, because it changes the DDR2 map and staging; WP3a with the EXT port and
  save window (no R2).
- **B and C:** WP-R1 and WP-R3 side by side, then WP-R2 and WP-R4. WP3a without the EXT port and save window, WP3b on R1's DDR2 map.
  The measured total after R1-R4 decides one bitstream (C) or two (B, then decision 4 and 6.4).
- **G:** as B without WP-R4; two variant ids (6.4). B and D can follow from it.
- **D:** as G, plus the TC variant: three variant ids (6.4).
- **E:** WP-R1 (WP-R3 too, for the high end); L7 in the MSX2/2+ variant; two variant ids (6.4); WP12 only for MSX1.
- **F:** a request in 12, beside any option.

---

## 10. Review findings and their disposition

Review: `docs/specs/msx-architecture-review.md`. Every finding was checked against the code before it was taken or refused.

| Finding | Disposition | Where |
|---|---|---|
| B1 NV protocol on `hps_ext_*` missing | **Accepted.** Checked `nvram.sv:189,253-254,264,316-329`, `nvram_hps.sv:63-86`, `msx_system.sv:155,423-430,481-496`. EXT port + `nv_service()` | 2.1, 4.2, 4.5, WP3a, WP10 |
| B2 no save under the menu freeze | **Accepted.** Checked `msx_system.sv:452-453`, `nvram.sv:254`; also the base's exits (`engines.cc:35-58`). Save window in the gate; the `msx_free` alternative refused (4.5) | 3.3, 4.5 |
| B3 staging on `ui_clk` breaks `ddram.sv`'s contract | **Accepted.** Checked `ddram.sv:65,69`, `memory_upload.sv:368-371,380`, `MSX.sv:602`. `ddram.sv` unchanged on `msx_clk` + adapter | 3.5 |
| I1 LUT basis | **Accepted** (step-1 report read: 13,236 LUT). **Partly refused:** "MSX1 fits": at the middle of the estimates MSX1 is ~2,000 over; it fits only at the low end. FDC split taken as a lever | 2.4, 6 |
| I2 BRAM figure | **Accepted** (vivado.log mapping read: host 17 RAMB36 + 15 RAMB18). **Partly refused:** a direct-mapped 16 KiB cache at 128 bits needs 4 RAMB36, not 2 (131,072 bits > 2 x 36,864); only 8 KiB direct-mapped saves | 2.4 |
| I3 Verilog wrapper cannot hold `msx_system` | **Accepted** (`build_core.tcl:82,84`). `rtl/msx_top.sv` | 2.1 |
| I4 `uart_rx` | **Accepted** (`msx_system.sv:247`). Vendored, input idle | 1.1 |
| I5 no per-block numbers from a green run | **Accepted** (`build_core.sh:87`, `bits.py:36`). Own `build.tcl` with OOC variants; upstream request | 2.5, 12 |
| I6 data inside the key | **Accepted** (`keys.py:38-41`). Two trees | 1.1 |
| I7 flash cartridges | **Accepted** (`ascii16x.sv:52-59`, `kuc.sv:84-87`, `nvram.sv:98`) | 3.4, 5, WP11 |
| I8 licences | **Accepted** (headers read: Wallner, MIT, GPL-2.0-or-later, `vdp_access_slots.sv:1-4`, `ps2mouse.sv:1-2`; C-BIOS 508,768 bytes, no licence file) | 1.1, 1.4 |
| I9 interface-array slice `:558` | **Accepted**; patched with an `N_FDC == 1` guard that both tools refuse | 1.3, risk 2 |
| I10 firmware pack by fixed IDs | **Accepted** (`memory_upload.sv:1044,1070-1071`) | 4.1 |
| I11 cartridge types without a decision | **Accepted** (`msx_config.sv:49-79`) | decision 1 |
| I12 ROM lookup package, `.DSK` tool, TC test, menumask, `nv_saved` | **Accepted.** P14 8 MiB limit **refused by design:** the copy engine works in chunks through the window | WP9, WP12, 2.1, 3.4 |
| I13 write-combining on `c_*` | **Accepted** (`ddr2_port.v:148,150-153`); plus a `c_en` gap after each command | 3.4 |
| Minor: `python3 -I createComp.py` | Accepted (`createComp.py:8`): `runpy` runner | 4.1 |
| Minor: vendor `clock.sv` | Accepted (`clock.sv:25-26`) | 2.1 |
| Minor: cassette index 5; firmware download starts an upload | Accepted (`msx_system.sv:500`, `memory_upload.sv:90`) | 3.5, 4.2 |
| Minor: DSP; base areas in `0x00...`; PAL lines; `mem_limit`; `eseRam` | Accepted: 35 + ~10 DSP; `api.md` 4.15.11; 576 lines; noted; `eseRam` stubbed (OCM-only, `mappers.sv:308-316`) | 2.4, 3.2, 5, 2.1, 1.2 |

**Second pass** (no blocking findings; all checked against the code):

| Finding | Disposition | Where |
|---|---|---|
| S1 EXT traffic while the gate is shut; release with the ack open | **Accepted** (`msx_system.sv:483`, `nvram_hps.sv:72-77`, `memory_upload.sv:73,479`, `nvram.sv:303-304`): STATUS `gate_open`, EXT only then, enable framing; release after `!upload_busy && !nv_busy` | 3.3, 4.2, 4.5, WP3a |
| S2 FDC busy blocks reset, return, power-off | **Accepted** (`nvram.sv:84,197,282-283`, `msx_system.sv:454`, `engines.cc:55`): EXIT mode with `T_DISK`; `nv_dirty` from a patched `nvram.sv` | 1.3, 4.5, WP10 |
| S3 variant selection must move the key | **Accepted** (`keys.py:35`, `builder_bits.sh:21`): variants by `defs` + `rtl`; the `[[variant]]` request follows the same rule | 2.5, 12 |
| S4 a red run publishes only through the bitlog | **Accepted** (`build_core.sh:90-94`, `builder_bits.sh:23`, `pipeline.md:99-104`): both channels named, `MSX_V_MEASURE` fallback | 2.5, WP4 |
| S5 first Vivado elaboration too late | **Accepted**: one OOC entry with WP2's push | 2.5, WP2, risk 2 |
| M1 "rise" vs already high; M2 `osd_status` feeds `osd_pause`; M3 no upper bound for the autosave; M4 CPU runs 64 clocks | **Accepted** (`nvram.sv:253`, `msx_config.sv:103-104`): "high within", `status[27]` held 0, AUTO 5 s, text corrected | 2.1, 4.5 |
| M5 source at global level; M6 the guard must stop Vivado | **Accepted** (`build_core.tcl:18-20,106`): global `source`; missing-module guard | 2.5, 1.3 |
| M7 wording of 15,214; M8 6.1/6.2 optimistic | **Accepted**: "headroom to the best routed total"; MSX1 ~2,200 over at the middle; host-switch savings named as unmeasured | 2.4, 6 |
| M9 copy engine bypasses the cache | **Accepted** | 3.4, WP19 |
| M10 bitstream entries carry no notice | **Accepted** (`bits.py:129-137`): decision 2 and a request | 8, 12 |
| VRAM parameter must drop `vram_hi` | **Accepted** (`tms.sv:54-55,79`) | 1.3 |

**Fit review** (`docs/reviews/fit-review.md`, 2026-12-18; release `bit-msx-a52f6a4a052852f6` downloaded again, SHA256SUMS checked,
`utilization.rpt` and `timing.rpt` read):

| Finding | Disposition | Where |
|---|---|---|
| B1 N1 as measured breaks the block I/O flags and MEMPTR | **Accepted** (`rtl/patched/tv80.sv:711-712,743,767-786,796-813,839-841`, `msx_cpu.sv:226,307`, `rtl/stub/dev_s1990.sv:14`; report: `TV80_Reg` 809 -> 680, TV80's own 2,233 -> 2,157 LUT, 466 -> 422 FF). Fixed form with a second RAM32M set, ~-117 (estimate); every `_nl` base +108; bench checks | 6.5.2, 6.5.3, 6.5.4, 6.1, 6.3, 8, WP5, risk 11 |
| I1 "fits" only against 87 % | **Accepted**: both lines and the share in every row, what each line means | 6.5, 6.5.4 |
| I2 rewrites held at their middle | **Accepted**: ranges carried (B's middle -1.6k..+0.3k with R2's shell part varied as well) | 6.1, 6.5.3, 6.5.4 |
| I3 the order of the choice | **Accepted**: the two-step path | 6.5.4, 8, 9 |
| I4 missing option, TC machines, "B best everywhere" | **Accepted** (the 10 XMLs naming TC8566AF minus FS-A1ST/GT; `machines.inc` generations): option G; "B and C are one piece of work" | 6.5.4 |
| I5 no debug build with N6 | **Accepted** (`top.v:1229-1244`): what dev builds fit, the consequence for bring-up | 6.5.4, 8 |
| I6 host timing | **Accepted** (`timing.rpt`: `cpu_mmcm` +0.084 ns, `pix_mmcm` +0.532 ns, 40.60 % LUT) | risk 13, 6.5.4 |
| M1, M2, M3, M4, M5, M6, M7, M8, M9, M10, M11 | **Accepted** (M3: report rows `memory_upload` 2,092 FF / 216 LUTRAM kept, `nvram` 632 -> 606 FF; M9: `measure/lever/tc8566af.sv.diff`; M11: 18 `variant` entries). M6 reconciled by keeping "both" and raising the single faces | 6.5.2, 6.5.3, 6.5.4, 6.1, WP4 |
| M12 stale comments, M13 measurement time, M14 guard only local | **Accepted**, in WP5 (files outside this document) | WP5 |

---

## 11. Code against comments: what was found

- `package.sv:604`, `:618` point to `doc/konfigurace.md`, `doc/pocty-zarizeni.md`; there is no `doc/` folder.
- `package.sv:637` "Every other device type is a single copy": true, but always built (`devices.sv` instantiates them); a trim needs stubs.
- `Computer/Sony/Sony_HB-F700P.xml:3` "Not in the core: S1985"; lines 8-9 declare the S1985 engine and device, and `dev_s1985` exists.
- `peripheral/flash.sv:27` declares `clk_sdram`; nothing uses it.
- `memory_upload.sv:220-226` mark tables `ramstyle = "MLAB"`: an Altera attribute, ignored by Vivado (not wrong, but no evidence of mapping here).
- `msx.md` Q2 "Fit (computed)": "logic is not the limit" rests on OCM's size; MSX_MiSTer is larger (2.4, 6). `msx.md` 1.1: the ESE `rtc.sv` is
  `rtl/peripheral/rtc.sv` (`rtl/msx/devices/rtc.sv` is Molekula's GPL wrapper); the CPU is TV80a under Wallner's T80 licence, there is no T80.

---

## 12. Requests outside this fork

The fork never edits `tools/`, `ci/`, `.github/` (`ci/upstream.toml`). What it needs there goes through the MultiCore coordinator:
- **core-example, report publication** (wanted, not blocking): `tools/build_core.sh:87` copies `utilization_hier_synth.rpt` too, and
  `ci/bits.py:36` `REPORTS` and the builder's `reports.tar.gz` publish it, so every core's entry carries per-block numbers.
- **core-example, variants** (needed if decision 3 splits): several bitstreams from one `cores/<id>/` folder: `core.toml` `[[variant]]`
  (`id`, `short`, `defs`, `rtl` additions and removals), each with its own key, `.cor` and release asset, `build_core.sh` staging the shared
  folder. The variant's fields must be key fields (`ci/keys.py:35` `CORE_KEYS`), or a variant switch is answered from the cache.
- **core-example, notices** (before WP3a, decision 2): a `core.toml` list `notices` whose files `bits.py stage` copies into every
  `bit-<id>-<key>` entry (beside `msx.bit`, `bits.py:129-137`) and names in the release text.
- **MultiCore base, core switch** (wanted if split): a call from a core's app that loads another installed core's bitstream with a
  start argument (the chosen machine), so one MSX menu can offer every machine across bitstreams.
- **MultiCore base, USB keyboard** (needed before WP16): raw USB HID key events (usage code, down/up) for a core's app.
- **MultiCore host, `NO_C64VIDEO`** (option F of 6.5.4; it exists in MultiCore's console builds, T164, not in core-example's `top.v`): leaves the C64 VIC scaler
  (`houti_8/scaler` `ring_reg` 32K x 4 = 4 RAMB36 in the step-1 mapping, ~100 LUT) and the C64 freeze text (~260 LUT) out of frame-buffer cores. A
  partial-reconfiguration path is not asked: ADR-0065 (Alex, 2026-12-04) closed it.
- **MSX_MiSTer upstream** (outward; with Alex's OK): the licence of `vdp_access_slots.sv`, `vdp_ram.sv`, `crc32.sv`, `ps2mouse.sv`.
