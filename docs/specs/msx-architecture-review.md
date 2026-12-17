# Review of `docs/specs/msx-architecture.md` (Architect, 2026-12-17)

**Reviewer:** Opus, 2026-12-17. **Status:** review of an uncommitted design; nothing was changed in it.

**Basis.** A fresh clone of MiSTer-devel/MSX_MiSTer at `0aac8a5` in the scratchpad (read only; nothing of it run). The host and the
example of this fork (`blocks/host/*.v`, `tools/build_core.*`, `ci/*.py`), the step-1 Vivado entry of this fork
(`bit-msx-47b268e228b57685`, `reports.tar.gz`: `utilization.rpt`, `vivado.log.gz`), the pinned SDK 0.6.5 (`api.md`, `base/src/coreapp/src/hw.cc`),
the GameBoy fork and MultiCore T116/T142. Own measurements: `yosys synth_xilinx -family xc7 -flatten` of the leaf blocks that yosys can
parse (IKAOPLL, TV80a, jt49); census of the 256 machine XMLs with a `python3 -I` script of my own. Upstream paths below are relative to
the clone (`rtl/...`, `tools/...`); `MSX.sv` is the repository root file.

**Verdict.** The skeleton of the design (boundary at `msx_system`, VRAM in BRAM, the rest in DDR2 behind one cache, a whole-machine
clock pacer, the app as MiSTer's ARM side, measure before cutting) holds against the code. Three things in it are wrong or missing in a
way that a coder who builds exactly what it says cannot recover from without redesign: the SRAM-save protocol (B1), the save path under
the menu freeze (B2), and the clock domain of the staging port (B3). Fix those three, take the important ones into the text, and it can
go to the coders.

---

## Blocking

### B1. The SRAM save needs MiSTer Main's EXT_BUS protocol; the design has no part for it

**Evidence.** `nvram.sv:189` `assign hps_ok = main_seen;`, `:264` `if (hello || ack_wr) main_seen <= 1'b1;`, `:304` the machine waits for the
ack only when `main_seen`, `:220` `can_save = present & img_ok & {3{valid}}` and `valid` is set only after the ack (`:316-329`). The words
come from `nvram_hps.sv:63-86`: command 0x72 (hello), 0x70 (read: `'NV'`, `{gen, 3}`, then per owner `{vd, kind}`, `sectors`, CRC32 low/high,
16 words of the 256-bit image ID), 0x71 (write the mounted generation). Wiring in `msx_system.sv:481-496` (`hps_ext_*`), menu bit
`msx_system.sv:155` (`!nv_hps_ok` hides "Save SRAM"). `nvram.sv:82-83`: the HPS has `T_ACK = 2 s` of machine time to mount, or nothing loads.

**Effect.** Without a part that plays Main_MiSTer's `support/msx` on `hps_ext_*`, `hps_ok` stays 0: no SRAM, RTC RAM, Matsushita SRAM or
S1985 RAM is ever loaded or saved. S6 (ASCII8-SRAM), S12 (RTC across a restart), S15 (a save across a restart) fail by construction.
Section 4.5 and WP9/WP15 describe only a sector service for `block_device_NV[]`, which never receives a request.

**Fix.** Add to 2.1/4.5 and to WP3a (registers) + WP9 (app): an EXT_BUS port in `msx_regs` (16-bit `io_din`, strobe, enable,
`io_dout`/`dout_en` readback, all on `msx_clk` side through the register CDC), and in the app the sequence hello -> after every
upload read the 0x70 block -> derive the image names from ID and CRC key (as `support/msx` does; the names go into the spec) -> mount
each owner's image in `msx_hps` with its sector count -> write 0x71 with `gen`, all within 2 s of machine time after the upload. The
`ack` deadline must be met while the app is busy loading (the load sequence 4.2 runs in the same task): say how.

### B2. Saves run on `msx_clk`, which the menu freeze stops; the app cannot reach the SRAM itself

**Evidence.** System memory lies at `0x04000000+` (design 3.2); the RISC-V reaches only up to `0x03FFFFFF` (core-guide "DDR2 room",
`api.md` 4.15.7.1). So every SRAM byte leaves the core only through `nvram` -> backup channel -> `block_device_NV` -> `msx_hps`, all on
`msx_clk`. The design stops `msx_clk` for Freeze (3.3: `halt` -> `run = 0`). The upstream autosave fires when the OSD opens
(`msx_system.sv:453` `save_dirty(!status[28] && osd_q[1])`), i.e. exactly when our machine is frozen; the GameBoy pattern ("Save Changed
Cartridge" from the base's write-back pass) reads DDR2 directly, which here is impossible.

**Effect.** A save requested from the menu (or the write-back pass, or the core's exit) deadlocks or never happens until the menu closes;
"Return to host menu" loses unsaved SRAM.

**Fix.** Decide and write down the save window, e.g.: before the base freezes (core hook on menu open / exit) the app sets `save_all`
(`status[38]`), keeps `run` up while `nvram` works (the CPU is held by `nv_pause`, `nvram.sv:254`, through `ext_wait`), waits for the
done/`saved` indication, then freezes. Alternative: run `nvram`, `nvram_hps`, `blockDevMux` and the backup channel on `msx_free`
(they are outside the CPU's timing) — that changes the pacer's domain list and must be argued in 3.3. Either way it is a design
decision, not a coding detail.

### B3. `msx_stage` must speak `ddram.sv`'s single-clock protocol on the machine clock, not on `ui_clk`

**Evidence.** Upstream runs the DDR3 port on the core clock (`MSX.sv:602` `assign DDRAM_CLK = clock_bus.clk;`). `ddram.sv:69`
`rd_rq = ~old_rd && rd`; a hit updates `ram_q` on that same edge, a miss sets `rd_pend` on it, and `ddram.sv:65`
`ready = state == IDLE && ~rd_pend && ~wr_pend`. `memory_upload.sv:368-371` treats `ddr3_ready && ddr3_rd` in the clock after the request
as "accepted" and drops `rd`; `:380` gates every state step on `ddr3_ready && ~ddr3_rd`. `tape.sv` uses the same `ready`
(`msx_system.sv:514-526`, `.buff_mem_ready(ddr3_ready)` at `:522`). The design's clock table (2.3) puts `msx_stage` in `ui_clk`.

**Effect.** Any crossing between the machine's `rd` and `ready` (two flops at least) lets `memory_upload` see `ready = 1` in the clock after
its read and take a stale `ddr3_dout`: wrong packs, wrong CRC32 lookups, intermittently, depending on the latency. Benches with an ideal
model may not see it.

**Fix.** The machine-facing half of `msx_stage` (edge detect, pend, `ready`, `dout`, the 16-byte line buffer) on `msx_clk`; only its DDR2
request/answer crosses to the hub. Simplest exact form: vendor `rtl/peripheral/ddram.sv` unchanged on `msx_clk` and put an
Avalon-to-hub adapter (`DDRAM_BUSY`, `DDRAM_RD/WE`, `DDRAM_DOUT_READY`, 64-bit) behind it. Its region remapping (3.5) goes into the adapter.
Add a bench control: `ready` delayed by one clock must fail S4/S5.

---

## Important

### I1. LUT budget: direction right, range too high, the base double-counted

**Evidence and my estimate** (Vivado-equivalent LUT; tool numbers are yosys `synth_xilinx`, which reads high rather than low):

| Block | Basis | LUT |
|---|---|---|
| host + example, routed | step-1 `utilization.rpt:35` (13,236; FF 17,212; DSP 35 `:121`; WNS +0.084) | 13,236 |
| our glue minus the example's own glue it replaces | NES glue 1,569 (T142), ZX glue 2,667 (T116); MSX adds cache, stage, sector service, EXT_BUS | +1,500 .. +2,500 |
| TV80a + `msx_cpu` | yosys TV80a: 2,639 LUT (LUT2-6 + INV), 1 DSP (R800 MULU) | 2,700 .. 3,300 |
| ESE V9938/V9958 | yosys cannot parse `VDP/vdp_package.sv:164`; bounded by OCM's whole `emsx_top` 6,374 | 2,000 .. 3,000 |
| `vdp18` | | 600 .. 1,000 |
| IKAOPLL x2 | yosys: 987 LUT + 137 SRL16E + 10 INV, 828 FF, **3 DSP** each (`USE_PIPELINED_MULTIPLIER(1)`, `msx/devices/opll.sv:98`) | 2,200 .. 2,400 |
| jt49 x1, SCC x2, DAC x2, `sound_mix` | yosys jt49: 301 | 1,100 .. 1,700 |
| WD2793 + FDD + modem | | 1,500 .. 2,500 |
| TC8566AF | 4,520 lines; yosys cannot parse `FDC/package.sv:29` | 1,500 .. 3,000 |
| `memory_upload` + CRC | tables are LUTRAM (`memory_upload.sv:220-226`, single write) | 1,500 .. 2,500 |
| slots + 30 mappers, other devices, keyboard, mouse, nvram, nvram_hps, blockDevMux, tape | | 4,800 .. 7,600 |
| **total** | | **~32,600 .. 42,700** (100-131 % of 32,600) |

The design's 35-51k counts the example's glue twice (13,100 already contains it, then adds 2-3k) and puts IKAOPLL at up to 4,000.
Its conclusion stands and is stronger than it says: even my low end is ~4,200 LUT above the highest routed figure (87.27 % = 28,450),
and the host+example alone routes with only +0.084 ns. For one bitstream the core plus glue must come down to ~15,200 LUT.

A generation split: an MSX1 bitstream drops the V99, TC8566AF, OPLL (machine), RTC, S1985, Matsushita, Kanji12, mapper RAM, rensha,
reset status (~6-9k) and fits; an MSX2/2+ bitstream drops only `vdp18` (~0.6-1k) and does **not** fit at my low end either. So the
real question for D2 is MSX2/2+, and its levers are an FDC split (WD2793 machines vs the 8 TC8566AF machines), `N_OPLL = 1`, `N_SCC = 1`,
R800 removal. **Fix:** replace the 2.4 table by this basis, state that MSX2/2+ alone likely needs a cut, and add "FDC group" (two
bitstreams by FDC type, not by generation) to the levers of 2.5 (c) for Alex.

### I2. Block RAM: 48.5 is neither the right number nor one pool

**Evidence.** Step-1 final mapping (`vivado.log`, "Block RAM: Final Mapping Report"): the example uses exactly 2 RAMB36 (`l2/pixw/lb_reg`
128x128); the host holds 17 RAMB36 + 15 RAMB18 = **24.5 tiles**. So **50.5 tile-equivalents** are left once our writer replaces the
example's, not 48.5 (the design counts the writer twice: in "26.5" and again as "1-2").
Not one pool: the 15 host RAMB18 may each sit alone in a tile; their other halves take only RAMB18s. Whole tiles for RAMB36 are
75 - 17 - (8..15) = **43..50**, the rest (up to 7.5 tile-equivalents) is RAMB18 halves.

**Need** (all width- or depth-bound): VRAM 32 RAMB36 (`msx_system.sv:385,393`, 2 x 64Kx8) + cache data 4 RAMB36 (512 x 256 SDP) + writer
2 RAMB36 (128-bit port) + track buffer 2 RAMB36 (`FDD/track_buffer.sv:143`, 8Kx8) + `pc_rom` 2 RAMB36 (`keyboard.sv:82`, 4Kx16) = **42 RAMB36**,
plus 4-9 RAMB18 (tags, `kbd_ram` `:73`, `chr_ram` `:92`, `nvram.sv:156`, the VDP's `vdp_ram.sv` and `scc_wave.sv:342` if not LUTRAM).
Worst case 42 of 43 whole tiles: it fits with one spare.

**Wrong lever.** "Smaller cache (8 KiB)" saves nothing as organised: both ways read in parallel = 256 bits = 4 RAMB36 at any depth up to 512.
A saving needs a narrower read (direct-mapped 16 KiB/8 KiB at 128 bits = 2 RAMB36, or ways read one after the other). **Fix:** state 50.5,
the 43-whole-tile worst case and what the rest is (RAMB18 halves), and correct the lever.

### I3. A Verilog wrapper cannot hold `msx_system`

**Evidence.** `msx_system`'s ports are interfaces and interface arrays (`rtl/msx_system.sv:22,44-45,64-67`) and package struct types
(`MSX::video_t`, `msx_config_t`). `tools/build_core.tcl:82` reads `.v` without `-sv`, `:84` reads `layer2` as plain Verilog. The design
lists the wrapper as `layer2_msx.v` and `rtl/msx_*.v` (0.1, WP3a-c).
**Fix.** Name an SV shell (`rtl/msx_top.sv`): the interface instances, `msx_system`, `blockDevMux`, the CE generator, flat ports to
`layer2_msx.v`; list it and the package order in the `core.toml` `rtl` list (packages first: each file is read separately, `:82`).

### I4. `uart_rx` is instantiated by `msx_system` but left out

**Evidence.** `msx_system.sv:247` `uart_rx #(.sysCLK(sysCLK)) uart_rx_i` (module in `rtl/peripheral/UART/uart_rx.sv`, GPL-3.0-or-later).
Design 1.2: "`rtl/peripheral/UART/**` (only the MIDI devices use it)". Elaboration fails. **Fix:** vendor `uart_rx.sv` (or stub it in 2.2).

### I5. WP4 cannot read per-block numbers from a green builder run

**Evidence.** `tools/build_core.sh:87` copies `vivado.log timing.rpt utilization.rpt utilization_synth.rpt route_status.rpt` only;
`ci/bits.py:36` publishes `timing.rpt utilization.rpt route_status.rpt wns.txt`. The step-1 entry's `reports.tar.gz` holds exactly
`route_status.rpt timing.rpt utilization.rpt vivado.log.gz`. `utilization_hier_synth.rpt` (`build_core.tcl:94`) reaches a release only in a
failed run's `bitlog-*` (pipeline.md step 5). 2.5 (3) relies on it for every run.
**Fix.** Before WP4: either a pull request upstream adding the hierarchical report to both lists, or a core `cores/msx/build.tcl` (allowed,
`build_core.sh:12`) that appends the hierarchical table to `utilization.rpt`. Prefer a synth-only measurement first (`--stop synth`) so the
numbers exist even when place fails.

### I6. Vendored data inside the bitstream key

**Evidence.** `ci/keys.py:40`: the key covers all of `cores/<id>/` except `app/**`, `sim/**`, `logo/**`, `core.toml`. The design puts the
XMLs, `createComp.py`, `*.json`, C-BIOS ROMs, `vampier.db`, `createDB.py`, `NOTICE`, `ESE-NOTICE`, `tools/*.py` under `cores/msx/` outside `app/`.
**Effect.** Every DB refresh, XML fix or NOTICE edit is a new Vivado run and a new bitstream entry.
**Fix.** RTL under `cores/msx/vendor/`; machine data, C-BIOS, DB, notices and build tools under `cores/msx/app/` (e.g. `app/data/msx_mister/`,
`app/tools/`). S1's manifest covers both trees.

### I7. Flash cartridges are in scope; ch2 is busy and their save images are 8 MiB

**Evidence.** `msx/msx_slots/mappers/ascii16x.sv:52-59` and `kuc.sv:84-87` drive `flash_bus.we` on CPU writes; FW IDs `ASCII16X` 57 and `KUC` 24
(`tools/CreateMSXpack/cart_device.json`); `peripheral/flash.sv` programs/erases through ch2. `nvram.sv:98` `FL_SECTORS = 1 + 16384`: a flash
cartridge's NV image is 8 MiB + 1 sector. Design 3.4: "none of the in-scope mappers writes flash".
**Fix.** Correct 3.4; size the sector service and the app's write-back for 16,385-sector images (time, `saves/` space); S6 gets a flash case.

### I8. Licensing errors and gaps

- **CPU:** `peripheral/CPU/tv80.sv`, `tv80a.sv`, `tv80_alu.sv`, `tv80_mcode.sv`, `tv80_reg.sv` carry Daniel Wallner's T80 licence
  ("Redistributions in synthesized form must reproduce the above copyright notice"), not Guy Hutchison's. The instantiated core is
  `TV80a` (`msx_cpu.sv:274`). Only the unused `tv80n.sv` is Hutchison/MIT (it instantiates a `tv80_core` that does not exist: do not compile it).
  NOTICE and `.cor` must reproduce Wallner's notice.
- **`jt8255.v`** is MIT (header lines 1-10), not GPL-3.0. **`tape.sv`** is GPL-2.0-or-later. **`vdp_access_slots.sv`** has no header and its own
  text says it is fitted after openMSX (`:1-4`); "treated as ESE, same folder" is a guess against the file. Ask upstream, and check the openMSX
  licence against the GPL-3.0-only TC8566AF/modem before the combined-licence sentence of 1.4 is written. **`ps2mouse.sv`** says it derives
  from MSX-old_MiSTer's `ps2mouse.v` (`:1-2`); that repository is ESE on most of `rtl/`: check that file.
- **C-BIOS:** upstream ships only the 19 `.rom` files (`tools/CreateMSXpack/ROM/cbios/`, no licence file; 496 KiB, not 432). The BSD-2
  text and copyright of C-BIOS 0.34 (version from the ROM strings) must come from cbios/cbios and go into record 8 and NOTICE.
- **vampier.db:** 65,208 bytes, tracked (`git ls-files`), no data licence; `tools/CreateCRC/README.md:139-140` says the source dump has
  personal data and is not committed. Fine as decided (Q6), say so in PROVENANCE.
- **Record 8:** `cor_pack.py:93` `FILES_MAX = 256 KiB` per file holds for all; the app writes a file only when missing (`:53`), so a changed
  C-BIOS or DB needs `--files-old` (name it in WP8).

### I9. The concrete Vivado SV risk

`msx_system.sv:558` passes a **slice of an interface array** to a port: `.block_device(block_device_FDD[2*fi:2*fi+1])`. This is the construct
most likely to be refused. With `N_FDC = 1` the slice is the whole array: a patched copy passing `block_device_FDD` removes the risk. The other
interface arrays are indexed by constants only (`nvram.sv:138-158`, `FDD/track_buffer.sv:58,123-135`, `blockDevMux.sv:74-81`); unpacked
struct-array ports (`io_device[32][3]`, `memory_upload.sv:43`), `'{default:...}` (`memory_upload.sv:76`), casts (`msx_system.sv:163`) and
block-local `logic` in `always_ff` (`memory_upload.sv:85`, `msx_system.sv:503`) are supported by Vivado 2024.1 to my knowledge but must
be proven by WP2/WP4. **Fix:** name `:558` in 2.5/risk 2 and plan its patched copy in WP2.

### I10. The firmware pack is indexed by fixed IDs

**Evidence.** `memory_upload.sv:1070-1071` (and `:1044`): `DDR3_BASE_FW_ADDR + 0x10 + FW_ID*4` is a directory entry; FW IDs come from
`vampier.db` byte 4 and are fixed by `cart_device.json`. The FW pack holds every ROM-mapper configuration (KONAMI, ASCII8, ...), not only
firmware ROMs.
**Fix.** 4.1: the writer keeps the directory with fixed IDs and marks a missing firmware as `createComp.py` does; S5 compares both FW packs
(EN, JP) byte for byte with all, none and some firmware ROMs present. The FW region (2 MiB) holds only if MoonSound's `yrw801.rom` (2 MiB)
and MFRSD stay out: say so.

### I11. Cartridge types without a decision

`rtl/msx_config.sv:49-79` offers per slot: ROM, FDC, SCC, SCC+, FM-PAC, MegaSCC 1/2, MFRSD, GM2, MoonSound, MSX-MIDI, MegaRAM ASCII-8/16.
P6 and decision 7.1 name only FM-PAC, GM2, VY-0010, MFRSD, Yamanooto, MoonSound, MSX-MIDI. SCC/SCC+ sound cartridges, MegaSCC and MegaRAM
(ESE `eseRam.sv`, `megaram.sv`, vendored) are neither in nor out. By Alex's rule each needs an explicit line in 7.1.

### I12. Smaller completeness gaps in WP1-WP18

- The ROM lookup of 4.4 (by name, SHA1 index, "Scan ROM folder", "SHA1 differs") has no package: add it to WP8 with an app test.
- S7's `.DSK` builder tool is not an output of WP10; TC8566AF disks are not tested anywhere (S7 is WD2793 only): name it as accepted or add.
- `status_menumask` (`msx_system.sv:150-159`) must be readable for the menu (drives, firmware switch, rensha, Save SRAM); `nv_saved`
  (`info_req`, `msx_system.sv:162`) must be latched in STATUS until read.
- P14: the 8 MiB savestate region (3.2) cannot hold the writable memory with two flash or MegaRAM cartridges (up to 2 x 8 MiB); the
  app can only reach `<= 0x03FFFFFF`. A limit for Alex, in 7.

### I13. Write-combining on `c_*`

`ddr2_port.v:148` `cart = ok && c_en` and `:150` `v_ok = ... && !c_en`: every `c_*` command beats video and RISC-V. `memory_upload` writes one
byte per `ram_ce` (`memory_upload.sv:926-928`); without merging, an 8 MiB cartridge is ~8 M masked line writes in a row. Merge consecutive
bytes of one 16-byte line in the hub (flush on line change, a fill, a timeout) and leave gaps for the video client.

---

## Minor

- `python3 -I createComp.py` fails: `createComp.py:8` `from tools import ...` and `-I` drops the script's folder from `sys.path`. S5 runs it
  through a runner that inserts the vendored folder explicitly (`runpy`), as `mkmachines.py` must for its import.
- Rewrite of `clock.sv` as `msx_ce.sv`: vendor `rtl/clock.sv` unchanged instead (it uses only `clock_bus.clk`; its power-up phases
  `clkdiv4 = 1`, `clkdiv6 = 5`, `:25-26`, are what upstream's benches see).
- 3.5 lists indices 1-4 and 6; the cassette is index 5 (`msx_system.sv:500,512`).
- 4.2: the FW download (index 2) itself starts an upload (`memory_upload.sv:90`, index 2 sets `load`) before any machine pack: expect and ignore its error,
  or send the machine pack index last only after DB and FW.
- DSP: host+example use 35 of 120 (`utilization.rpt:121`); the core adds ~10 (6 IKAOPLL, 1 MULU, `sound_mix`). Not a limit; state it.
- 3.2 row `0x00000000-0x00FFFFFF` is not all "the app": the base's fixed drive/cartridge areas are `0x00EA8000-0x00F00000` (`api.md` 4.15.11).
- P9: 480 lines cut part of the PAL border (313-line frames); say so in WP12.
- `sdram_sz = 32 MiB` with `BRAM_WIDTH = 0` gives `mem_limit = 1 + 32 MiB` (`memory_upload.sv:165-166`): harmless, note it.
- `eseRam.sv` (OCM MegaSD path, `mappers.sv:308`) is kept although only the OCM uses its SD side; decide with I11.

---

## What holds (checked against code)

- **Fifth MMCM free:** host MMCMs `top.v:180,208,234`, `hdmi_out.v:107`; PLLs `ddr2_lean.v:73`, `usb_phy.v:59`; step-1 `utilization.rpt:165-168`:
  MMCME2_ADV 4/5, PLLE2_ADV 2/5, BUFGCTRL 16/32. MMCM values legal: PFD 20 MHz, VCO 945 MHz, 945/44 = 21.477273 MHz (0 ppm to 6 x 315/88).
- **BUFGCE pacer:** the host's own pattern (`top.v:195-202`); BUFG + BUFGCE of one MMCM output are one clock for Vivado, so the GameBoy-style
  async group on `CLKOUT0` covers both. A BUFGCE blocks the rising edge when CE is low with setup before it, so "`run` falls before edge
  k+2" is the right condition; the CE path (tag RAM clock-to-out + compare + route) has the full 46.6 ns.
- **Exactness argument:** `system_memory.sv:69,103` (combinational `q`), BRAM read one clock after the address (`:214`), `msx.sv:227-230`
  (`d_to_cpu` combinational): the earliest correct sample is k+2. `sdram.sv:177-183` starts ch1 only on a rising `ram_cs`. `ext_wait`
  rejected rightly (`msx.sv:187` -> `msx_cpu.sv:281` `WAIT_n` changes T-states).
- **Trim:** `package.sv:622-636`, `dev_slots` `:647-663`; stubs needed for `devices.sv:164,178,248,414,422,429,494` and `mappers.sv:111,173,276,294,329`
  (all verified); `opm.sv:61-103` generate on COUNT; `opl4.sv:36` `none`. Second PSG and mapper RAM only in Yamanooto/MFRSD (`CART_FW_EN.xml:94,287`).
- **Census:** 252 in scope (MSX1 131, MSX2 102, MSX2+ 19), all `<cpu>Z80`, `cpu_frequency` 0; TC8566AF in exactly the 8 named machines; OPLL
  in 15, all MSX2+.
- **DDR2:** core regions inside `__reu_ram` as the GameBoy fork does (`gameboy.cc:402-404`); addresses `>= 0x00EA0000` are outside the RISC-V
  data cache (`rv_dcache.vhd:33,198`), so the app reads core-written buffers coherently; `ext_wr_tgl` threshold `ddr2_port.v:212`; `e_*` before
  video unless urgent (`:151`). One cache for ch1/ch2/ch3 is coherent: every system-memory writer goes through `system_memory`
  (`msx_system.sv:335-376`); the app never writes system memory.
- **SDK:** `ddr_write`/`ddr_read` on the window at `0x01000000`, write fenced and read back (`api.md` 4.15.7, `hw.cc:26,48-56`); polls with
  period >= 1 ms and `when_frozen` (6.10) serve a sector service; `wall_time` (4.1.11); `keys_read` gives only the C64 matrix (4.15.15), so
  risk 6 is real.
- **Download emulation:** `memory_upload.sv:80-100`: size taken while `ioctl_download` is high, load on its fall; 1-4 load, 6 only sizes.
- **Line claims sampled and correct (27):** `msx_system.sv:29-30,162-163,302-321,385,393`; `msx.sv:187,230`; `msx_cpu.sv:63,269,281`;
  `memory_upload.sv:84-100,164-167,926`; `package.sv:414-417,598,612,615,637`; `devices.sv:91,108-116`; `sdram.sv:177-183,186-200`;
  `flash.sv:27`; `nvram.sv:156`; `keyboard.sv:73,82,92`; `track_buffer.sv:143`; `v99.sv:50`; `createComp.py:300-308`; section 9 (all five).

---

## Second pass (2026-12-17)

Scope: the revised design (608 lines), points 1-5 of the brief only. Code read again: `nvram.sv`, `nvram_hps.sv`, `msx_system.sv`,
`msx_config.sv`, `memory_upload.sv`, `ddram.sv`, `devices.sv`, `tms.sv`; `tools/build_core.sh`, `tools/build_core.tcl`,
`ci/builder_bits.sh`, `ci/bits.py`, `ci/keys.py`, `tools/trx64cfg.py`; SDK 0.6.5 `engines.cc`, `boot.cc`, `mediamounts.cc`, `power.cc`,
`desc.h`; the step-1 `vivado.log`.

### Blocking

None. B1, B2 and B3 hold against the code (last subsection). What is left can be fixed in the text of WP3a, WP4 and WP10.

### Important

**S1. EXT traffic while the gate is shut.**
- `nvram_hps` samples `io_strobe` on `clock_bus.clk` (`msx_system.sv:483`, `nvram_hps.sv:69-90`), so every EXT word needs an `msx_clk` edge.
- `nv_service()` runs from a `poll_when_frozen` poll (`desc.h:314-317`) and starts with "read `0x70`". Under halt, without `hold_reset` or
  `nv_win`, the transfer cannot finish.
- A command the app abandons leaves `byte_cnt` part-way for the next command; only `~io_enable` clears it (`nvram_hps.sv:72-77`).
- The same state is reached a second way. Step 3 of 4.2 waits only for `upload_busy`, but `load_sram` rises in `STATE_RESET`
  (`memory_upload.sv:479`) while `upload_busy` is still high (`:73`). At `release`, `nvram` is therefore in `S_WAIT_ACK`
  (`nvram.sv:303-304`), and the ack is left to the poll.
- Fix:
  - STATUS shows "gate open", and `nv_service()` uses EXT only then. `gen` moves only on `load_rise`, so nothing is missed while the gate is
    shut.
  - Step 3 of 4.2 waits for `!upload_busy && !nv_busy`, bounded by the 2 s. The images are then loaded before `release`.
- This changes WP3a's register map, so settle it before WP3a.

**S2. `media_flush` cannot finish while the FDC is busy, so the base refuses reset, return to host and power-off.**
- `nvram` starts a save only when `disk_ok = !disk_busy || disk_t == 0` (`nvram.sv:197,307-310`).
- `disk_t` counts `T_DISK` = 1 s of machine clocks (`:84,282-283`), and only while `msx_clk` runs.
- A machine frozen in the middle of a disk access keeps `fdc_busy` high (`msx_system.sv:454`). Each 64-clock window advances `disk_t` by 64
  of 21.5 M, so the 5 s of retries end in "the reason".
- `media_writeback` turns that reason into a refused reset, reload, return or power-off (`engines.cc:55`; callers `boot.cc:501`,
  `engines.cc:185`, `power.cc:29`).
- `media_pending` ("an owner is present") is true for every machine with an RTC (90 MSX2 machines). For disk games this is the common case,
  not an edge case.
- The app also cannot tell "no rise: nothing to save" from "FDC busy".
- Fix (WP10):
  - For `media_flush`, keep the gate open until `nv_busy` falls or until `T_DISK` plus the save has passed. The machine is about to be let
    go, and this is upstream's own bound.
  - Keep the 64 clocks for the autosave on menu open only.
  - Optionally add `|flush` as an output of a patched `nvram.sv`, so "nothing to save" needs no window.

**S3. The variant the main flow builds must be named through a key field.**
- `CORE_KEYS = ["blocks","features","defs","rtl","layer2_extra"]` (`keys.py:35`), and `core.toml` itself is outside the key (`:40-41`).
- Step 2 of 2.5 builds "the variant `core.toml` names". If that is a new field, or if `build.tcl` reads the staged `core.toml` itself
  (`build_core.sh:58`), switching the variant moves no key. `builder_bits.sh:21` then answers "in the cache already", and the old bitstream
  stays.
- Name the variant through `defs` or `rtl` (they reach Vivado as `TRX_DEFS` and `TRX_RTL`, `build_core.sh:83`), or through a file under
  `cores/msx/`. The `[[variant]]` request of section 12 must follow the same rule.

**S4. "So the run is green" is not assured, and the channel for a red run is not in this repository.**
- At the middle of 6.2, `msx1` needs 17,400 LUT, 2,200 over the budget. If it does not route, or WNS is below 0:
  - `build_core.sh:90-94` fails;
  - `builder_bits.sh:23` stops before `bits.py stage`;
  - no part of the entry is published.
- What remains is the builder's `bitlog-*` (`docs/upstream/pipeline.md:99-104`). That code is the builder's, not this repository's, and no
  failed run in this fork has used it yet.
- The OOC tables reach that bitlog only through `vivado.log`. That part holds: the tables are `puts` before the flat flow starts.
- Either say in 2.5, and in WP4's "Proven by", that the bitlog is the channel for a red run, or build the smallest variant in the main flow
  and treat the OOC-to-flat point as "if it routes".

**S5. Vivado first elaborates the SV shell only after WP3.**
- Risk 2 is resolved "by the OOC synthesis of WP4" (section 7).
- WP2's interface-array ports (`msx_system.sv:44-45`, `nvram` `nv_dev[3]`) are proven by Verilator only, and WP3a-c build on them.
- `build.tcl` can already carry one OOC entry (`full` against `msx_top`) and then run the unchanged flow on the example's layer2 with WP2's
  push. Such a run should stay green, and it is cheap: the whole step-1 run took 5 min 13 s, synthesis 2 min 46 s. Vivado's verdict on the
  shell then comes before WP3 depends on it.

### Minor

- **M1 – the window waits for a "rise" that may never come.** `nv_busy` is already high during `S_WAIT_ACK` or an image load
  (`nvram.sv:253`). Define the condition as "high within 64 clocks", not "rises within 64 clocks".
- **M2 – `osd_status` has a second user.** It also reaches `osd_pause = status[27] && osd_sync[1]` (`msx_config.sv:103-104`), and from there
  `devices.sv:441`. Hold `status[27]` at 0: our halt replaces upstream's "Pause when OSD open" (`MSX.sv:190`).
- **M3 – the autosave window has no upper bound.** A sector the app never serves keeps `msx_clk` running under halt. Give it the same 5 s as
  `media_flush`, then close it. `nvram` finishes the save when the machine runs again.
- **M4 – the CPU runs longer than 4.5 says.** When the FDC is busy and `nv_busy` never rises, the CPU runs 64 clocks (about 10 T-states)
  under the frozen menu, not "a clock or two". This is harmless; the text should say it.
- **M5 – `build.tcl` must source the upstream flow at global level.** Use `source ../tools/build_core.tcl` at the top level; a `catch` there
  is fine. `build_core.tcl:18-20` sets `bdir` and `stop`, and `impl_pass` reads `$::stop` (`:106`). Inside a proc these become locals.
- **M6 – the `N_FDC == 1` check must stop Vivado.** It has to be a check that both Verilator and Vivado 2024.1 refuse to pass. A generate-if
  that instantiates a missing module is certain to; check that an elaboration `$error` is honoured, or do not use it.
- **M7 – the 15.2k figure needs other wording.** 28,450 − 13,236 = 15,214 is right, but it is headroom to the best routed total. It is not
  what has routed beside this host: in T142 the C128 put about 17.0k beside an 11.4k host. The total is the right ceiling; call it "headroom
  to the best routed total".
- **M8 – 6.1 and 6.2 are optimistic in two places.**
  - At the middle of the estimates, `msx1` is 2,200 over the budget, not "borderline".
  - Three bitstreams at the low end need the host switches to save at least 1,000 LUT (`msx2_wd_opll1`, 16,200) and at least 1,800 LUT
    (`msx2_tc_opll1`, 17,000). These savings are not measured yet. The flat hierarchical table of WP4 gives the share of the JTAG debug master
    and of the network, so the same run can measure them.
- **M9 – the P14 copy engine bypasses the cache.** It writes system memory beside the cache, which breaks "every writer goes through
  `system_memory`" (3.4). Drain the write queue before a save and invalidate the cache after a restore. This belongs in WP19's spec.
- **M10 – the bitstream entry carries no notices.**
  - A `bit-msx-<key>` entry holds `msx.bit`, `key`, `wns.txt`, the reports and the log (`bits.py:129-135`), and no `NOTICE`.
  - Wallner's T80 licence requires the notice with every synthesized redistribution.
  - The first such entry comes with WP3a's push, which puts TV80a inside layer2.
  - Add `NOTICE` to the requests of section 12 (`bits.py stage`), or decide with Alex before WP3a how the release text of the entry carries it.

### What holds (points 1-5)

**B1 holds (with S1).**
- `hps_ok = main_seen` (`nvram.sv:189`), set by hello or ack (`:264`).
- `T_ACK` = 2 × `CLK_HZ` (`:82`), counted in machine clocks; `CLK_HZ = sysCLK` (`msx_system.sv:438`).
- The `0x70` answer is 2 + 3 × 20 = 62 words (`nvram_hps.sv:52-66`). Each strobe returns word n−1 (`:83-85`).
- `VD_BASE` = 1 + 2 × `N_FDC` = 3 (`msx_system.sv:481`).
- The hello in `init` reaches `nvram`, because the gate is open under `hold_reset`.

**B2 holds (with S1 and S2).**
- `save_dirty = !status[28] && osd_q[1]` (`msx_system.sv:453`); `osd_q` is a two-stage register (`:433-434`).
- `save_all = status[38]` (`:452`). Both requests are latched on their edge (`nvram.sv:260-261`), so a 3-clock pulse is enough.
- `nv_busy = hold || pause = load_sram || st != S_IDLE` (`:253-254`). `nv_pause` drives `cpu_held` (`msx_system.sv:373`).
- The base's exits are as described: `engines.cc:35-58`, with callers `boot.cc:501`, `engines.cc:185`, `mediamounts.cc:1143` and
  `power.cc:29`. `poll_when_frozen` exists (`desc.h:314-317`).

**B3 holds.**
- `ddram.sv` was read in full. A command is held while `DDRAM_BUSY` is high.
- An adapter is therefore correct if it accepts on edges where `RD|WE && !BUSY` and holds `BUSY` until the answer.
- The single-clock `ready` stays on `msx_clk`.

**WP4 (point 2) holds, except S3 and S4.**
- `build_core.sh:76-77` takes `../cores/msx/build.tcl`.
- `:58` stages `cores/msx/` without `app/`, `override/` and `sim/`, so `build.tcl` and `measure/` reach the stage and are inside the key.
- `build_core.tcl` ends without `exit` and `return`s at synthesis (`:96`).
- `utilization.rpt` is written at `:133`, copied by `build_core.sh:87` and staged by `bits.py:36,130-132`. `vivado.log` is staged as
  `vivado.log.gz` (`:133-135`).
- Only the fork's own paths change. A green run publishes both files.
- Time: 5-8 OOC synthesis runs fit the 180-min default (`trx64cfg.py:37`). `builder_bits.sh` sets no timeout of its own; `lane.sh:37` sets one
  for the other hosts.

**Point 3 is consistent with my numbers.** The core side is the total minus 13,236. The design's MSX1 drop of 5.4-8.7k agrees with my
6-9k. I agree with the verdict, with M7 and M8.

**Point 4: I agree with all three rejections.**
- (a) My "MSX1 fits at most estimates" was wrong. 14,000-20,800 against 15,214 fits only in the lowest fifth of the range.
- (b) 1,024 × 128 = 131,072 bits > 2 × 36,864. A 16 KiB direct-mapped cache needs 4 RAMB36; my "2" holds only for 8 KiB.
- (c) The window limits the size of one chunk, not the size of the state (with M9).

**Point 5 is sound.**
- The slice patch is exact. `block_device_FDD[2*MSX::N_FDC]` (`msx_system.sv:44`) has two elements with one FDC, so the slice `[0:1]` at
  `:558` is the whole array.
- `nv_hold`, `nv_pause` and `upload_busy` are internal wires (`:132`, `:146`), so the two outputs do need the patch.
- VRAM: `tms.sv:54-55,79` writes `we_lo` only and reads `q_lo` only. An MSX1 build is therefore `vram_lo` with 14 address bits and no
  `vram_hi`, which is 4 RAMB36. The parameter must drop `vram_hi` as well.
- Moving the data out of the key is sound. `keys.py:40-41` excludes `app/**`, and `build_core.sh:58` stages no `app/`, so nothing Vivado reads
  may live there. `rtl/gen/*.mem` is under `rtl/`, which is correct.
