# Integrator plan for milestone 1 (branch `m1`, 2026-12-18)

What the integrator expects of each coming block, so that each merge is mechanical. These are expectations from design 3.x, 4.5, 9.1-9.5 and
from the state of `layer2_msx.v` / `msx_regs.v` on `m1` (head after "WP-M1/WP-F2 (integrator)"). A coder's hand-over
(`docs/handover/m1-<block>.md`) wins where it differs; the integrator then changes this file. Nothing here was run on a builder.

## 0. What is already on `m1`

- `layer2_msx.v` holds `msx_top` in the flat flow. Every port of a block that is not merged is tied idle there, and each tie is named below ("tie").
  **No push while a tie is left** (9.1).
- `core.toml` of `msx` is MSX1: `defs = "MSX_V_OPLL1 MSX_V_NO_TC MSX_V_VRAM16"`; `rtl/stub/msx1/*` in, the vendored V99, RTC, S1985, Matsushita,
  Kanji12, rensha, mapper-RAM and TC chain files out. Variant `msx2` of `measure/variants.tcl` is the MSX2/2+ list (the generator reads it, coder G).
- Register map: every range of 9.5 is declared in `app/gateware.toml` (one byte property `data` per reserved range; owners replace it with their fields).
- **The forwarded register buses** (`msx_regs.v` header; all on `cpu_clk`, registered in `msx_regs`):

  | Bus | Ports on `msx_regs` | Range | Owner |
  |---|---|---|---|
  | `ms` | `ms_we`, `ms_re`, `ms_rdata[7:0]` | MOUSE 0B4-0B7 | `msx_input` (coder V) |
  | `mm` | `mm_we`, `mm_re`, `mm_rdata[7:0]` | TAPE 0F0-0F7, STATS 188-1BF | `msx_mem` (coder M) |
  | `dk` | `dk_we`, `dk_re`, `dk_rdata[7:0]` | DISK 100-13F | `msx_secbuf` (R4a) |
  | `nv` | `nv_we`, `nv_re`, `nv_rdata[7:0]` | NV 140-17F, page 2 (0x2000-0x2FFF) | `msx_devram` (R2) |

  Shared: `fw_addr[12:0]` (offset inside page 0, bit 12 set for page 2), `fw_wdata[7:0]`. A write is taken at the clock `x_we` is high. A read: the
  owner registers `x_rdata` at the clock `x_re` is high (a read with a side effect, a FIFO pop, happens there); `msx_regs` acknowledges two clocks after
  the app's `re`. **No `ack` from the owner**: a block whose data lives on `ui_clk` or `msx_free` keeps a `cpu_clk` copy (as MSX_HZ is). The JTAG read never
  reaches a forwarded range. A coder whose block does not fit this says so in its hand-over (the integrator adds an `ack`), it does not edit `msx_regs.v`.
- RTC is the integrator's: `rtc[64:0]` from `msx_clk.v` (0E4-0EB shadow, 0EC commit, handshake onto `msx_free`); wired to `msx_top.rtc`.

## 1. Merge order and what each merge touches

1. `m1-mem` (5): the memory channels are the longest cut and everything (R4a's buffer, tape) hangs on the hub.
2. `m1-r4a` (8): needs the hub's `c_*` client port.
3. `m1-video` (6): after the hub (the writer is a DDR2 client on `e_*`, independent of `c_*`).
4. `m1-r2` (7): changes `msx_system.sv` (NV out) and `msx_top.sv`; merged after R4a so the two hunks of `msx_system.sv` meet once.
5. `m1-r4b` (9), `msx2` list only.
6. `m1-msx2` (10): the generator reads the `msx2` variant and `core.toml`; last of the lists, so it sees the final ones.
7. `m1-state` (11): ~40 patched copies; those that a merged block also changed (`devices.sv`, `msx.sv`, `msx_system.sv`, `fdc.sv` ...) are re-based by the
   integrator on the merged copy and the diff regenerated against the vendored file (the vendored tree never changes).

After each merge: `sim/lint.sh` (both lists, step 4 proves every listed file is reached from `layer2_msx`), the yosys implicit-net check on the plain-Verilog
files (skill §3), `python3 -I app/tools/make_notice.py --check`, `app/tests/test_vendor.cc`; at night `ci/lint.sh core:msx`, `sim/l2/l2.sh`.
Licence files (NOTICE, PROVENANCE, LICENSING) are regenerated or edited by the integrator from each hand-over's lines.

## 2. Block 5: memory (`rtl/msx_ddr.v`, `rtl/msx_mem.v`, `rtl/msx_avl.sv`)

- **Instance point:** `layer2_msx.v`, beside `machine`. `msx_mem` takes `machine.ch1..ch3` and `machine.cpu_phase*` / `cpu_acc_start` / `cpu_mem_free`;
  `msx_avl` takes `machine.DDRAM_*` (`ddram.sv` runs on `msx_clk`, inside `msx_top`).
  Replaces the ties on `.ch*_q/_ready/_done` and `.DDRAM_*` in the `machine` instance, and `assign c_* = 0` / `c_en = 0` (the host's DDR2 port).
- **Clocks:** `msx_clk` (ports to the machine), `msx_free` (cache lookup, miss handling, write queue front), `ui_clk` (hub, DDR2 side), `cpu_clk` (registers).
  `msx_clk` and `msx_free` are one clock object (BUFGCE of the same MMCM output): paths between them are timed. `msx_free` -> `ui_clk` and back are
  toggles/gray FIFOs inside the block.
- **Into `msx_clk.v`:** `.stall` (today `1'b0`) = `lookup && miss || wq_full`, combinational from `msx_free` flops; the path tag RAM -> compare -> `run` ->
  BUFGCE CE is the one at the edge (3.3: 46.6 ns budget). `stall` must be a function of `msx_free` state only (no `msx_clk` flop in it unless gated by `run`, 3.3).
- **Into `layer2_msx.v`'s `status`:** b7 "no machine write in flight" replaces `1'b1` (`status[7]`); it is sampled by `msx_regs` with the two-sample filter, so quasi-static
  after a `cpu_clk` re-register inside the block (the block owns that crossing).
- **From `msx_regs`:** `inval` (1 `cpu_clk` pulse; the block crosses it), `ctrl[3]` (CTRL b3 bypass; static, two flops), the `mm` bus. The TAPE registers drive
  `ioctl_download/ioctl_index/ioctl_addr` of `msx_top` (index 5) through `msx_avl`/`msx_mem` per 3.5: **these three inputs of `msx_top` are tied 0 today**; the block
  hands over the drive and the integrator connects it (the strobe is a toggle across to `msx_clk`).
- **`c_*` ports:** hub on `c_addr/c_cmd/c_en/c_wdf_*` (`ui_clk`), `c_rdy`, `c_wdf_rdy`, `c_rd_valid`, `c_rd_data` as inputs. The idle `assign` lines go; the inputs are
  already ports of `layer2_msx`.
- **Constraints expected in the hand-over:** every crossing named (toggles, gray pointers) with `set_false_path`/`set_max_delay -datapath_only` or the
  `set_clock_groups` already covering `msx_free` as asynchronous to `cpu_clk`/`ui_clk`; `ASYNC_REG` on the first flops. `msx.xdc` carries
  `set_clock_groups -asynchronous` for the MMCM object against every other clock: a `msx_free`/`ui_clk` crossing is therefore **untimed unless the block adds a
  `set_max_delay`**; the hand-over must say which ones are quasi-static and which carry a data bus that needs a bound.
- **Statistics:** 188-1BF through the `mm` bus; `STATS` 180-187 stay in `msx_clk.v`.
- **core.toml `rtl`:** `rtl/msx_ddr.v` and `rtl/msx_mem.v` sit straight under `rtl/` as `.v` (read without `-sv`); `rtl/msx_avl.sv` after `rtl/msx_ram.sv`. Step 4 of
  `sim/lint.sh` reaches them through `layer2_msx`.
- **Memory map:** the base is `0x02000000 + sysaddr`; frame buffers stay `0x01C00000` (the writer). The sector buffer's 64 KiB is `0x01B10000`.

## 3. Block 6: picture, sound, input (`rtl/msx_fbw.v`, `rtl/msx_audio.v`, `rtl/msx_input.v`)

- **Instance point:** `layer2_msx.v`, replacing `msx_video`, `msx_dots` and `msx_pixw` (and the test-picture `PICTURE` register if the block drops it: it is a `reg_bind`
  setting of `app/desc.toml`, the app coder's; `msx_regs` keeps the register until the app stops binding it). `rtl/msx_pixw.v`, `rtl/msx_dots.v`, `rtl/msx_video.v` leave the `rtl` list
  when `msx_fbw` is merged (they stay in the tree only if the writer reuses `msx_pixw`'s file by renaming it: then one of the two).
- **Ports to `machine`:** `video_r/g/b`, `video_de/hs/vs`, `video_hblank/vblank`, `video_ce_pix`, `video_interlace`, `video_f1` -> `msx_fbw` (`msx_clk`
  capture side, lines in block RAM, `ui_clk` DDR2 side on `e_*`); `audio_l/audio_r` (16 bit) -> `msx_audio` (decimator on `mclk`, `audio_sample_en`);
  `joy_a/joy_b/ps2_mouse` of `machine` from `msx_input` (`cpu_clk` registers: `c64_joy1/2` and the `ms` bus; crossings to `msx_clk` in the block).
- **Replaces ties:** `assign audio_l/audio_r = 0`, `.video_*()` unconnected, `.joy_a(6'd0)`, `.joy_b`, `.ps2_mouse(25'd0)`, and `px_*`/`e_*` of the old writer. `fb_latest/fb_seq/fb_over/fb_base/fb_stride` wires
  keep their registers in `msx_regs`; GEOM_LINES / PIX_W parameters of `msx_regs` become 576 x 576 (`layer2_msx.v` parameter line; `app/desc.toml [video]` and `app/lib/msx.cc` W/H are
  the app coder's, same numbers).
- **Halt:** the writer publishes no frame and the audio is silent while `held` (3.3): the block takes `held` from `layer2_msx.v` (`held` is on `cpu_clk`; it crosses).
- **Clocks and crossings expected:** `msx_clk` -> `ui_clk` (line buffers are dual-clock block RAM or a toggle/gray handshake); `msx_clk` -> `mclk` for audio (the sample is taken once per
  `audio_sample_en`). VMODE b0 keeps driving the A/V raster `pix_x/pix_y` in `layer2_msx.v` (host wiring, not the machine's): unchanged unless the block takes it over.
- **Constraints:** each crossing named in the hand-over; `msx.xdc` gets them from the integrator.

## 4. Block 7: device RAMs R2 (`rtl/own/msx_devram.sv`, form (b)'s copies)

- **Instance point:** inside `msx_system` for form (a) (`nvram`'s path replaced) or beside `msx_top` with patched device copies for form (b); the hand-over names the form. Either way:
  `msx_system.sv` loses `nvram`, `nvram_hps` and the NV side of `blockDevMux` (`msx_top.sv`: `block_device_NV`, `hps_ext_*`, `hps_sd_*` NV slots; `VDNUM` becomes `1 + 2*N_FDC`), `nv_busy`, `nv_dirty`,
  `upload_busy` outputs go or are rebuilt from the block (the integrator edits `msx_system.sv`/`msx_top.sv` from the hand-over's hunks).
- **`dev_win` (form a):** `.dev_win(1'b0)` of `msx_clk` in `layer2_msx.v` takes the block's term (a function of `msx_free` state). Form (b): stays 0.
- **Registers:** the `nv` bus (140-17F and page 2). Page 2 is addressed with `fw_addr[12] = 1`.
- **Clocks:** `cpu_clk` registers; `msx_clk` / `msx_free` side per the form; the hand-over states, for every RAM port on `cpu_clk` (form b), that the RAM is a true dual-port with two independent clocks.
- **Constraints:** the same rule as block 5.
- `core.toml`: `rtl/own/msx_devram.sv` in; `rtl/patched/nvram.sv`, `vendor/.../nvram_hps.sv` out (and `rtl/patched/nvram.sv.diff`); the MSX1 build has Matsushita/S1985/RTC as stubs, so R2's MSX1 side
  is the SRAM images of cartridges only: the hand-over says what is built in `msx` and what in `msx2` (the integrator checks both lists with `sim/lint.sh`).

## 5. Block 8: sector buffer and WD face R4a (`rtl/own/msx_secbuf.sv`, `rtl/own/msx_wdface.sv`)

- **Instance points:** `msx_wdface` replaces `wd2793` + `fdd` in `devices.sv`/`dev_FDC` (inside `msx_top`'s tree: the integrator's copies of `devices.sv`, `msx_system.sv`, `msx_top.sv` change from the
  hand-over's hunks); `msx_secbuf` sits in `layer2_msx.v` beside `msx_mem`/`msx_ddr`: hub client on `c_*` (`ui_clk`), the app side on the `dk` bus, the face side on `msx_clk`.
- **Replaces ties:** `.hps_sd_*` / `.hps_img_*` of `machine` (the sector side of `blockDevMux`; with the NV side gone (R2) and `blockDevMux` removed, those ports leave `msx_top` altogether).
- **Registers:** the `dk` bus (100-13F); STATUS/commands as in the hand-over; `app/gateware.toml` fields replace `disk.data`.
- **Clocks and crossings:** face on `msx_clk`; buffer's DDR2 client on `ui_clk` (hub priority fixed, below `c_en` rules of 3.4); app on `cpu_clk`. Crossings by toggle/handshake; `msx_clk` stopping loses nothing.
- **Both bitstreams.** MSX1 list and `msx2` list each carry it; `fdc.sv` (patched N4 WD copy) leaves both lists, with its `.diff`, when the face replaces it (lint step 1 and NOTICE follow).

## 6. Block 9: TC face R4b (`rtl/own/msx_tcface.sv`), msx2 only

- **Instance point:** inside `dev_FDC` of the MSX2/2+ build (replacing `dev_TC8566AF`'s chain: `devices/tc8566af.sv`, `patched/tc8566af.sv`, `FDC/TC8566AF/*`, and what only they use leave the `msx2` list).
  The integrator edits `variants.tcl`'s `msx2` entry (drop/add) and the patched `devices.sv` hunk from the hand-over; `msx` is untouched (its key moves only for shared files: `rtl/msx_top.sv`, `devices.sv`).
- **Clocks/crossings:** `msx_clk`; sector side through `msx_secbuf` (R4a's), no new clock.

## 7. Block 10: second core id (`app/tools/make_variant.py`, `cores/msx2/**`)

- Reads the `msx2` variant of `measure/variants.tcl` (defines, drop, add) and `core.toml`; `layer2_msx2.v` (ID `"MSX2"` = `32'h3258534D`, `VARIANT` 2, module renamed) from `layer2_msx.v`; `build.tcl` copied (its
  `msx_measure` is 0 and `measure/variants.tcl` is absent there, so the flat flow runs alone).
- **Whatever the generator renames in `layer2_msx.v` must be a literal on a line it can find:** `localparam [7:0] VARIANT = 8'd1;`, `.ID(32'h4358534D)` on the `msx_regs` instance. Anything else in `layer2_msx.v` I change stays out of the generator's way.
- `app/tests/test_vendor.cc` (`--check`): integrator's; `sim/lint.sh` already elaborates the `msx2` list; `cores/msx2/` is committed on `main` only with `msx2`'s green build (risk 15).
- `trx64.toml` `[fork] cores = ["msx", "msx2"]` on `m1`, set at push 1 and only when the `msx2` blocks are in (R4b, the TMS stub, the generator).

## 8. Block 11: state ports (patched copies of ~40 modules)

- Each copy: `rtl/patched/<name>.sv` + `.diff` + dated first line; the integrator adds the file to the `rtl` lists (`msx` and the `msx2` variant entry, `drop`: the vendored file, `add`: the copy
  where a list is built from `variants.tcl`; for the `msx` list: swap the entry) and to NOTICE/PROVENANCE/LICENSING counts.
- **The state bus** (one shared port set per module) is **one more bundle between `msx_system` and `layer2_msx`**: `msx_top.sv` gets its ports from the hand-over (the integrator writes them), the
  consumer in layer2 is the app's save/load register block: **a new register range** (not in 9.5 today) is the integrator's to declare in `gateware.toml` and `msx_regs.v` through a fifth forwarded bus; the hand-over says
  how many bytes and the access pattern. Until the range exists nothing in the state path may be tied off silently: the hand-over lists what it expects.
- The VRAM port: with `MSX::VRAM_AW` (N7) the port is 14 bits in `msx`, 16 in `msx2`; the VRAM RAM is in `msx_system.sv` (`vram_lo`/`vram_hi`): the hunk is the integrator's.

## 9. Crossings the integrator owns (all in `msx_clk.v` / `msx_regs.v`)

| Crossing | From -> to | Kind |
|---|---|---|
| halt, hold | `cpu_clk` -> `msx_free` | 2 flops, quasi-static |
| ack, locked | `msx_free`/MMCM -> `cpu_clk` | 2 flops |
| CTRL b0, b2 | `cpu_clk` -> `msx_clk` | 2 flops, quasi-static (reset; machine in reset) |
| KEY / RAWKEY | `cpu_clk` -> `msx_clk` | data + toggle, ack toggle back |
| status word | `cpu_clk` -> `msx_free` (read on `msx_clk`) | request/ack, newest merged |
| RTC | `cpu_clk` -> `msx_free` (read on `msx_clk`) | request/ack, newest merged |
| loader bus | `cpu_clk` -> `msx_clk` | quasi-static (load hold), untimed (`msx.xdc`) |
| STATUS | any -> `cpu_clk` | 2-sample filter in `msx_regs` |
| forwarded buses | `cpu_clk` only | registered in `msx_regs`; the owner crosses |

`msx.xdc` has the one group: the MMCM output asynchronous to every other clock. Every new crossing is a toggle pair or quasi-static by construction; anything that is a data bus without a handshake
(for example a counter read across) needs its own `set_max_delay -datapath_only` in the block's hand-over, which the integrator copies into `msx.xdc`.

## 10. Push 1 and what is read after it

Push 1 when every block of a bitstream has its cut and `sim/lint.sh` elaborates the integrated top with no tie left in `layer2_msx.v` (`grep -n "tie\|until" layer2_msx.v` is empty of block ties). The orchestrator is told before the push.
After the run: utilization per hierarchy against 6.1 (`build.tcl` writes the post-route hierarchical depth-4 report into `utilization.rpt` even with `msx_measure` 0), failing paths to their cells, congestion, DRC, methodology, CDC;
each cause with file and owner into `msx.md`; the next push carries every fix (skill §1a.3).


## 11. What changed at integration (second integrator session, 2026-12-18; head of `m1` after it)

Merged in order: mem, r4a, video, r2, r4b, msx2 generator. `sim/lint.sh` green on both lists after each; `make_notice.py --check`, `test_vendor.cc`, yosys implicit-net check of the plain-Verilog files green.
**Not merged: `m1-state`** (it was merged once and taken back: see "State, what is left" below). Nothing pushed.

- **Block 5:** wired as the hand-over 3 says. The hub line "mismatch" was M's typo (0x01B100): `msx_secbuf`'s REGION 0x1B1000 is right (m1-mem.md corrected). The "msx_avl.sv in the msx_top list" problem was `build.tcl`'s OOC filter (msx_top list = `rtl` minus `rtl/*.v`), not `sim/lint.sh`: the filter now leaves `rtl/msx_avl.sv` out too.
- **Block 8 (R4a):** the face bundle travels in `FDD_if` (msx_package.sv copy: `t_*`, `d_*`, `sp_*` + modports), so `devices.sv` and `msx.sv` stay vendored and unchanged. `rtl/patched/fdc.sv` (dev_FDC) holds `msx_wdface`; `msx_system.sv` loses `fdd` and `block_device_FDD` and gets `fdd_*` ports; `msx_top` the same ports and `fdd_en`; `layer2_msx.v` instantiates `msx_secbuf` (`rst_free` = `rst_core`). Out of both lists: wd2793, WD279x, modem, FDD, patched receive/transmit/modulators (kept in the tree: `sim/fdc` builds them as the reference), blockDevMux.
- **Block 6:** `ms` bus 0B4-0BB (msx_regs `sel_ms`); `msx_fbw.rst` = two-flop `msx_clk` release of `rst_core` | `m_reset_hold` | `m_load_hold`; GEOM/PIX_W 576; msx_pixw/dots/video deleted.
- **Block 7 (R2):** hunk applied with `patch -F3`; it never elaborated because it dropped the `nv_pause` declaration (added). `blockDevMux`, `hps_sd_*`, `hps_img_*`, `hps_ext_*` and `VDNUM` are gone from `msx_top` / `layer2_msx.v`; `dev_win` into `msx_clk`. `nv_page2` block removed from gateware.toml (unused in form (a)).
- **Block 9 (R4b):** `msx_tcface` in `dev_FDC` muxed with the WD face by `tc_enable` on the sector port (outputs muxed, `sp_ack` gated per face); `tc_bus`, `fdd_if_mux`, `fdc_if_idle` gone; msx2 list: TC8566AF chain and modem out, `msx_tcface` in; variant `msx2_nl` and `measure/lever/tc8566af.*` retired (test_vendor's lever controls run on `rtl/patched/nvram.sv`).
- **Block 10:** generator drops `MSX_V_VRAM16` as well; its tests follow the tree (master is MSX1-shaped, stubs in `rtl/stub`); `cores/msx2/` regenerated (163 files), its list equals lint's msx2 list; `test_vendor.cc` S1.8 runs `--check` and the generator tests. Not in `[fork] cores`.
- **Own files carry `// Replaces vendor rtl/<file>` on line 2** (make_notice requires it).

### State (block 11): merged (third integrator session, 2026-12-18)
`m1-state` (f1114f8) merged; all nine steps done, `sim/lint.sh` (both lists), `make_notice.py --check`, `test_vendor.cc`, the yosys implicit-net check of the plain-Verilog files green.
- Lists: every state copy replaces its vendored entry in `core.toml` and in `measure/variants.tcl` (`msx2` drop/add); `rtl/patched/devices.sv` and `msx.sv` are new copies (the five ports, the fan-out, the OR; `msx.sv`: the reset register and `ram_cs`/`sram_cs` `& ~act`); `rtl/patched/fdc.sv` (the faces' ports), `psg.sv` (the mouse), `msx_system.sv`, `msx_top.sv` carry the bus; `rtl/own/msx_state.sv`, `msx_vram.sv` are in. `rtl/stub/**` of the state-port devices have the five ports (Dout 0). `cores/msx2/` regenerated (165 files).
- `ss` bus: `msx_regs.v` fifth forwarded bus (0x200-0x27F, `fw_sel` 5 bits); `layer2_msx.v` instantiates `msx_state` (`SS_WORDS` 0x303 / 0x380 from VARIANT; `ss_adr` gated to 0x3FF unless held); `msx_clk.v` has `step_tgl`/`ss_act` in, `step_ack_tgl`/`act_ack`/`ss_act_m` out, `step_p` into `run`.
- VRAM: `msx_vram #(.AW(MSX::VRAM_AW))`, 16 KiB in `msx`, 128 KiB in `msx2` (decided: N7, no loss); `rtl/msx_ram.sv` stays in the list for `dpram` (named by `system_memory.sv` in an untaken branch): `sim/lint.sh` step 4 allows that one file.
- `gateware.toml`: `state` (0x200), `vram` (0x220). XDC: none needed (see `msx.xdc`). NOTICE/PROVENANCE/LICENSING: 104 changed copies, `msx_state` listed as new, the licence tags of the copies (`make_notice.py` reads them).
- Changed on the way: `test_vendor.cc` applies diffs of files without a final newline; `test_make_variant.py` follows the patched names; `jt8255.v`'s concatenated assignment split (yosys refuses the mix of lookahead IDs).
- Not covered (by the S coders' notes): `keyboard.sv` (T_HOLD counter, scan state: the matrix itself is the app's), `video_idle`, pipeline registers of the VDPs (first-cut allowance), flash image contents and a flash write in flight, R800. Unproven until the board / S14: CPU restore at T1 (`swap` semantics).
