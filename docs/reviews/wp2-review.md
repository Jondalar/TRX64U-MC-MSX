# WP2 review: trim, RAMs, shell

Reviewer, 2026-12-18. Reviewed `a379bcc`, `c421978`, `2c57109`, `d8ef0b8` and the doc commits `cfd06ef`, `6e40e52` (HEAD = origin/main
`6e40e52`). Read: every `.diff` and patched copy, the 15 stubs, `msx_ram.sv`, `msx_top.sv`, `build.tcl`, `sim/lint.sh`, `core.toml`, and the
vendored files they touch. Upstream files that are not vendored (`MSX.sv`, `rtl/peripheral/bram.vhd`, `rtl/msx/devices/ocm.sv`,
`s1990.sv`, `turbor_*.sv`, `eseRam.sv`) were read in a clone of `0aac8a5`. Run: `cores/msx/sim/lint.sh` locally (green, below). Log read:
entry `bit-msx-9a5f43ee2540ffcd` (`key`: commit `d8ef0b84`), `vivado.log` and `utilization.rpt`. Machine census: a `python3 -I` script over
the 256 XMLs of `app/data/msx_mister/tools/CreateMSXpack/Computer/`.

## Verdict

**No blocking defect in the code. Accept after I1–I4.**
- The patches are justified, minimal and keep behaviour for the in-scope machines.
- The shell deviates from upstream in one wire (I3).
- The stubs are exactly the out set.
- `dpram` now infers block RAM.
- The numbers change the fit picture (see "Fit after WP2"). The full set is over the part itself, in LUT and in block RAM. No split of
  §6.3 reaches the budget without step 4.

## Blocking

None.

## Important

**I1. CI does not check the patched copies against their diffs.**
- `ci/lint.sh core:msx` runs `core.toml`, the ports, the stage, the app tests (`test_vendor`) and `sim/l2/l2.sh` (`ci/lint.sh:96-158`). It never
  calls `sim/lint.sh`.
- In CI, even `l2.sh` is skipped. The job "Lint core:msx" of run 50217121780 printed "no verilator here: the layer2 bench of msx did not
  run".
- Design §1.5 (`msx-architecture.md:100-102`) puts "every `.diff` applied to the vendored file equals our copy (compared by applying)" into
  `app/tests/test_vendor.cc`, because that test runs in CI. `test_vendor.cc` has no such check: it compares only the vendored blobs
  (`:230`).
- Today the 14 copies are proven only by a local run. Mine was green: "14 diffs reproduce their copies".
- These copies are keyed RTL and modified GPL files. An edit to a copy without its diff, or the reverse, passes CI unseen.
- Fix:
  - `test_vendor.cc` applies every `rtl/**/*.diff` (unified, fuzz 0) to the vendored file named on its `--- a/` line and compares the
    result byte for byte with the copy.
  - Every copy has a diff, and every diff has a copy.
  - Control: a copy with one byte flipped fails.
  - Alternatively, a decision recorded in the design that the check stays local.

**I2. Licence notices and design text do not show the 14 changed copies.**
- `app/data/NOTICE:71-74` still says "Changed copies: None yet … this list gets one line per copy". 14 modified copies are public
  (GitHub) since `a379bcc`. 11 are GPL-3.0-or-later, and `tc8566af.sv` is GPL-3.0-only.
- GPL-3.0 §5(a) requires "prominent notices stating that you modified it, and giving a relevant date".
  - The `.diff` beside each copy shows what changed, but no date.
  - The copies say nothing in themselves. Only `fdc_package.sv`, `msx_package.sv`, `msx_system.sv` and `nvram.sv` gained a comment.
  - `tv80.sv` and `tv80_mcode.sv` are under Wallner's licence (`tv80.sv:6-22`), which asks that the notice is kept, in source and in
    synthesized form. That holds for the source.
- Design §0 (`msx-architecture.md:13`, "`msx_system.sv`: 3 small …") and §1.3 still list only `msx_system.sv`, `nvram.sv` and
  `msx_package.sv`. Missing:
  - `FDC_PKG`: the package and its 5 users;
  - `MSX_TYPES`;
  - the five `output logic` copies.
- Fix:
  - NOTICE gets one line per copy: our path, the upstream path, what changed, 2026-12-18, the `.diff`. Generate it with `make_notice.py`, so
    `--check` keeps it true.
  - Each GPL copy gets one header line, "Modified 2026-12-18 for TRX64U-MC-MSX: <what>; see <name>.diff". The diff then carries it.
  - Design §1.3 lists the 14 copies. §7, risk 2, records the three Vivado facts:
    - `package FDC` collides with the unisim primitive (Synth 8-11475);
    - a package may not name `$unit` (Synth 8-10854);
    - a bare `output` driven in an `always` block is refused.

**I3. `ddram` gets a different reset than upstream.**
- `msx_top.sv:267-268`: `ddram ddram (.reset(rst_core_async), …)`. Upstream `MSX.sv:604-606` gives it `.reset(reset)`, the registered core
  reset of `msx_system` (`msx_system.sv:185`: `rst_core_async || status[0] || upload_reset || status[10] || status[21] || nv_hold …`). That
  signal is already a port of `msx_top` (`:23`, `:194`).
- `ddram.sv` acts only on the falling edge (`old_reset && ~reset`, `ddram.sv:138-143`: `state <= INIT`, `cached <= 0`, pending requests
  cleared). Upstream therefore drops its 8-byte read line (`cache_en`, `:72`) at the end of every core reset: each upload, the reset key,
  `nv_hold`. Ours drops it only at power-up.
- The app writes staging data behind `ddram`, not through it: packs and CAS images (design 3.5, download emulation).
- Case: CAS A stopped within its first 8 bytes, the user mounts CAS B in the same region and presses Reset. `tape.sv` rewinds on `reset`
  (`msx_system.sv:524`). Upstream clears the line when the reset ends; ours serves the first bytes of B from A's line.
- The window is narrow, but it is a change of behaviour against the reference, and no comment or design line gives a reason for it.
  Design §2.1 (`msx-architecture.md:129`) maps the port as upstream's.
- Fix: `.reset(reset)`, as upstream.
- For WP3b: upstream has the same stale line when a CAS is replaced *without* a reset (`ioctl_isCAS` only rewinds, `:524`). The strobe
  of the download emulation could clear the line too (`.reset(reset | ioctl_download)`), a deliberate deviation to note in 3.5.

**I4. The measured block RAM breaks §2.4's verdict, and `msx.md` does not say so.**
- Design §2.4 expected 4-9 RAMB18 and "fits with one whole tile spare". OOC `msx_top` has **17 RAMB18** (log, Block RAM final mapping and
  hierarchy).
- 8 of the 17 RAMB18 were not in §2.4's list:
  - IKAOPLL's `logsinrom` and `exprom`: 2 + 2 RAMB18 per OPLL (`u_OP/u_cyc19c_logsinrom`, `u_cyc20c_exprom`);
  - `jt49_exp`: a 128 × 8 ROM, 1 RAMB18.
- The other RAMB18 are `matsushita`, `rtc` `ram_v`, `kbd_ram`, `chr_ram`, the V99 FIFO and two sprite line buffers, and the nvram buffer.
- Full set:
  - host 17 RAMB36 + 15 RAMB18;
  - `msx_top` 36 + 17;
  - shell: cache data 4 + writer 2 RAMB36 + tags 1 RAMB18 (design §2.4's own figures).
  - Sum: 59 RAMB36 + 33 RAMB18 = **at least 76 tiles of 75**, even if every RAMB18 pairs (the large core is flat, so pairing across host
    and core is possible).
- Over by one tile. Nothing is spare.
- `msx.md` Progress says "Other memories are block RAM or distributed RAM as intended".
- Fix:
  - Write the BRAM list and the over-by-one into `msx.md` Progress and design §2.4.
  - Add the lever: `ROM_STYLE distributed` for the IKAOPLL and jt49 ROMs, a property set in `build.tcl` or an XDC, no patch. It frees
    9 RAMB18 (4.5 tiles) at an estimated ~250 LUT.

## Minor

- **M1. The `dev_ocm` stub header claims too much.**
  - The header says every other output is "the value a device that is not enabled leaves on its bus". Upstream `ocm.sv` without the OCM
    gives something else:
    - `megaSD_enable` = `MegaSD_ack` = `ff_dip_req[7]` = **1** (`ocm.sv:112,202`; `msx_config.sv:95` bit 7 = `1'b1`);
    - `mapper_limit` = `~status[11]` (`ocm.sv:111,200`);
    - `Slot1Mode` = `status[22]`, `Slot2Mode` = `{status[23], status[24]}` (`:176-178,187`).
  - In scope, the stub's 0 changes nothing:
    - `megaSD_enable` reaches only `mapper_eseRam`, which is a stub (`mappers.sv:313`).
    - The slot modes reach only `MAPPER_MEGARAM` (`megaram.sv:60`), which only the 1chipMSX machine block uses. MegaSCC and MegaRAM carts
      have a fixed `mapsel`.
    - `mapper_limit` acts only at 256 segments (`msx2_ram.sv:92,96`; for ≤ 128 segments, bit 7 is already masked or forced). The largest
      in-scope mapper is 1 MB (CIEL).
  - Fix the comment.
- **M2. `dpram_dif` serves nothing.**
  - No vendored file instantiates it.
  - Its ports are not bram.vhd's: bram.vhd's `dpram_dif` has `enable_a/b` and `cs_a/b`, and no `mem_name`.
  - Its one-process form is the form Vivado dissolved.
  - Delete it, and its mention in §1.3 and `lint.sh` step 6. If a patched copy ever needs it, write it as `dpram` is now.
- **M3. Stubbed device types still count as one hardware copy.**
  - `dev_slots` `default: return 3'b001` (`msx_package.sv:670`) covers YM2148, MSX_MIDI, OCM_BOOT, S1990, TURBOR_PCM/PAUSE and SYSTIMER.
  - A pack naming one of them loads with a silent dead device, instead of `ERR_MISSING_SOURCE` as for OPM and OPL4.
  - The app strips them today (`machines.inc:3`, WP8 S5.6).
  - Optional: one `return 3'b000` line per stubbed type in the patched package.
- **M4. `build.tcl:88` probe list.**
  - It names `tv80a`; the module is `TV80a`.
  - The header says 22 parts; the list has 23.
  - This only matters on the failure path.
- **M5. `lint.sh` check 1 runs `patch` with its default fuzz.** Use `-F0` (BSD and GNU), so a diff whose context does not match the vendored
  file is refused, not just one whose result differs.
- **M6. The `msx.md` Progress line names the wrong commits.** It names `a379bcc`, `c421978` and `2c57109`, but quotes the numbers of
  `d8ef0b8`. The title of `d8ef0b8` says "not pushed", but it was pushed and built (entry `key`). Name `d8ef0b8` in the line.
- **M7. `mem_limit` counts one byte of block RAM that `BRAM_WIDTH = 0` does not build.**
  - `memory_upload.sv:165`: `(28'd1 << MSX::BRAM_WIDTH) + …` gives 1 + 32 MiB.
  - So `no_room` (`:167`) lets a byte at exactly 32 MiB through, one past the SDRAM window.
  - No in-scope pack comes near that size, so the effect is nil today.
  - Fix in the patched copy: `(MSX::BRAM_WIDTH ? 28'd1 << MSX::BRAM_WIDTH : 28'd0)`.
- **M8. 47 Synth 8-7137 warnings ("set and reset with same priority") in vendored files.**
  - They are in `VDP/` (vdp_register 7, vdp_sprite 7, vdp_ssg 3, vdp_text12, vdp_command), `VDP18/vdp18_col_mux` 3, the FDC
    (seekcont 4, fmdem/mfmdem 2 each, …) and jt49 (3).
  - Example: `vdp_register.sv:463` loads `FF_SPVDPS0RESETREQ <= ~SPVDPS0RESETACK` in the asynchronous reset branch, a value that is not a
    constant. Vivado builds that as a flip-flop with both PRE and CLR driven by logic.
  - It can differ from Quartus only while reset is active. Risk 2 of the design (Vivado against MSX_MiSTer's SystemVerilog) is not closed
    for these registers. The WP6 Verilator bench runs the source, not Vivado's netlist, so it cannot see this.
  - Fix: none now. List the 47 under design §7, risk 2, so a board fault in the VDP sprite collision, the FDC seek or the PSG envelope
    finds them first.

## What holds

- **`:558` and the guard.**
  - `block_device_FDD[2*MSX::N_FDC]` (`msx_system.sv:44`). With `N_FDC = 1`, the slice `[0:1]` is the whole array, which is what
    `fdd.sv:49` takes (`block_device[2]`).
  - The guard instantiates a missing module when `N_FDC != 1`. Both tools refuse that, as the architecture review asked (its M6).
- **The `nv_*` and `upload_busy` outputs.**
  - `nv_busy = nv_hold || nv_pause` = `load_sram || st != S_IDLE` (patched `nvram.sv:255-256`), as §4.5 and the architecture review's S1 and
    M1 say.
  - `upload_busy` is `state != STATE_IDLE` (`memory_upload.sv:73`), now a port.
  - `nv_dirty = |flush` (`nvram.sv:223`) is S2's optional output.
  - `load_sram` rises in the clock that sets `STATE_RESET` (`memory_upload.sv:478-479`), while `upload_busy` is still high, so
    `!upload_busy && !nv_busy` has no gap.
- **The `FDC_PKG` rename.**
  - A grep of `FDC::` over the vendored tree finds exactly the five users, and all five are patched.
  - The change is a pure rename, needed because of the unisim primitive `FDC`.
- **`MSX_TYPES`.** Only the typedef lines of `package.sv` (`:18-49`) moved. The import is at `$unit` and in `MSX`, and the values are
  unchanged.
- **The five `output logic` changes.**
  - The ports are `data_to_mapper` (2×), `ddr3_request`, `DO`, and 44 outputs of `tv80_mcode`.
  - Each was a net with only procedural drivers. As a variable with an added continuous driver it would not elaborate, and both tools
    elaborate it, so semantics are unchanged.
- **Package values.**
  - `N_OPM`/`N_OPL4` 0 (Q2, decision 1).
  - `N_PSG` 1: the second copy is only for YAMANOOTO (`CART_FW_EN.xml:94`); every machine has one PSG.
  - `N_MEM_MAPPER` 1: the second copy is only for MFRSD (`:287`).
  - `BRAM_WIDTH` 0 builds no `system_ram` (`system_memory.sv:212-229`).
  - `sdram_sz` `16'h8001` is a checked 32 MiB in `memory_upload.sv:164-166` (but see M7).
  - `system_memory` maps every address to SDRAM when `BRAM_WIDTH` is 0 (`system_memory.sv:43,47`).
  - `N_TC8566AF` may be 0 (`dev_slots`), which the variants need.
- **The stub set is the out set.**
  - Census (in scope = 252, out = turbo R ×3 + 1chipMSX):
    - SYSTIMER: Aucnet, FS-A1ST, FS-A1GT, 1chipMSX;
    - S1990, TURBOR_PCM, TURBOR_PAUSE: the three turbo R;
    - MSX_MIDI: FS-A1GT (plus the cart, out);
    - OCM_BOOT: 1chipMSX;
    - OPM, YM2148: the eight Yamahas, which Q2 keeps in without them.
  - Mappers:
    - `DRAM`: the turbo R machines and the OCM;
    - `ESE_RAM` (mapper id 25): only `OCM/1chipMSX.xml`; no ROM type in `romtypes.json` maps to it.
  - `eseRam` is correctly out:
    - Q1 accepted the ESE terms for the files we take. It did not put the MegaSD in scope.
    - Q2 dropped the OCM, eseRam's only user (`cs` needs `typ == MAPPER_ESE_RAM`).
  - Nothing in scope is stubbed. `lint.sh` step 5 proves each stub is needed.
- **The stub idle values.**
  - Mapper stubs give the merge identities: `MAPPER_OUT_IDLE`, `DEVICE_BUS_IDLE`, flash buses OR 0, SD `data_to_SD` AND FF
    (`mappers.sv:244-252,368-371`).
  - Device stubs match upstream's not-present state:
    - S1990: `cpu_status` resets to 11, so `r800` = `dram` = 0;
    - PCM: `dac` resets to 80h, so 0;
    - `sound_t` is signed, so `'0` is silence.
  - `dev_ocm`'s non-zero values match upstream (`ocm.sv:114-116,458-463`): `Slot0Mode` = `jis2_en` = 1, volume 7/7/7/0,
    `cpu_speed.en` 0.
- **`msx_ram` against `bram.vhd`.**
  - `spram`: altsyncram SINGLE_PORT, unregistered output, NEW_DATA_NO_NBE_READ.
  - `dpram`: BIDIR_DUAL_PORT, unregistered outputs, NEW_DATA per port. No mixed-port mode is set, so DONT_CARE.
  - Ours matches:
    - one clock latency;
    - write-first per port;
    - a cross-port read at the written address is undefined on a 7-series TDP in WRITE_FIRST, the same contract;
    - zero init, as `power_up_uninitialized` FALSE.
  - The log confirms it:
    - `track_dpram` 8K × 8 TDP → 2 RAMB36; nvram buffer 512 × 8 TDP → 1 RAMB18;
    - no "dissolved" message;
    - `kbd.mem` and `kbd_pc.mem` "read successfully" (`vivado.log:629,634`).
  - Memory still in registers:
    - `TV80_Reg` (128 FF, 811 LUT). `DIRSet` loads all 16 registers in one clock (`tv80_reg.sv:84-87`), so the file cannot be a RAM. Its
      only driver is the Z80/R800 context swap (`msx_cpu.sv:307`, `.DIRSet(swap)`). See the levers below.
    - The V99 palette (148 FF) and nvram's `fl_map` (256 FF). Both are upstream's design.
- **Ownership.**
  - `check_ownership.py --mode fork`: 0 upstream paths.
  - `git diff a379bcc^ 6e40e52 -- cores/msx/vendor cores/msx/app/data` is empty, and `test_vendor` is green in CI.
  - No ROM: the `.mem` files are keyboard tables from the vendored `.mif`.
- **`sim/lint.sh`, run 2026-12-18.**
  - Green: 14 diffs, 2 `.mem` files, 167 files with no warning, 197 elaborated, each of the 15 stubs needed.
  - Every control fails as it should.
- **Builder.**
  - Run 50217121780 is green. The OOC `synth_design` took 1 min 43 s elapsed.
  - The flat flow is still the example's picture, WNS +0.084.
  - Review S5 (Vivado sees the shell before WP3) is met. M5 (source at global level) is met.

## Fit after WP2

**Measured** (OOC `msx_top`, `d8ef0b8`, `N_OPLL = 2`, no WP3 shell): 24,378 LUT (Vivado's combined count), 14,848 FF, 36 RAMB36,
17 RAMB18, 9 DSP.

| Block | LUT | Share | BRAM |
|---|---|---|---|
| Disk: `dev_FDC` (TC8566AF 3,721 + WD2793 1,523) + `fdd` 1,250 | 6,497 | 27 % | track 2 RAMB36 |
| `memory_upload` (+ CRC) | 4,117 | 17 % | LUTRAM 216 |
| `msx_cpu` (TV80a 3,084; `TV80_Reg` 811 of it) | 3,093 | 13 % | |
| V99 | 2,139 | 9 % | 3 RAMB18 |
| OPLL × 2 | 1,842 | 8 % | 8 RAMB18 |
| `nvram` + `nvram_hps` | 1,814 | 7 % | 1 RAMB18 |
| SCC × 2 | 919 | 4 % | LUTRAM |
| slots + mappers | 829 | 3 % | |
| keyboard/PPI 593, flash 596, TMS 584, PSG 355, sound_mix 269 (9 DSP), RTC 198, tape 195, rest | ~3,300 | 13 % | VRAM 32 RAMB36, pc_rom 2 |

**OOC against a flat implementation.**
- What OOC overstates:
  - No `opt_design`. Its Retarget and Sweep removed ~970 cells (~6 %) from host + example in the same log.
  - `msx_top` has 1,654 LUT1 primitives.
  - Unused `msx_top` outputs stay: `cpu_acc_start`, `cpu_mem_free`, LEDs, `info`.
  - Inputs that layer2 will tie stay live: `tape_adc`, unused `status` bits, the upper `hps_img_size`.
  - Dangling nets *inside* `msx_top` (the UART TX, R800 context) are already swept in OOC, so these points are small.
- What OOC understates:
  - Nothing of WP3 is in it.
  - No timing constraints, which matters little at 21.5 MHz.
  - Above about 80 % LUT, routing depends on the build, not on the count (c64u-gateware skill §2). The count is a floor.
- My factor for flat `msx_top`: **0.92–0.98 × OOC = 22.4k–23.9k**.
- The shell (WP3, with the WP7 cache), net of the example parts it replaces: **+2.0k–3.5k**. That is my estimate, above the design's
  1.5–2.5k. It holds the DDR2 hub with combining, the uncached bridge, the 16 KiB 2-way cache with its queue, the staging adapter, the
  EXT command port with its readback FIFO, the frame writer, audio, input and the sector service (§9, WP3a-c and WP7).

**Best range, flat full set with the WP3 shell:**
- 13,236 + 22.4k..23.9k + 2.0k..3.5k = **37.7k–40.6k LUT, 116–125 % of the part (32,600)**.
- The core side is 24.4k–27.4k against 15,214 of headroom to the best routed total (and 19,364 to 100 %).
- Block RAM needs 76 tiles of 75 (I4).

**§6.1 verdict now: not even splits.** The table gives the core side as OOC minus the drops, × 0.92–0.98, + shell, against 15,214:

| Variant (`N_OPLL = 1`) | OOC | Core side | Over | BRAM tiles (of 75) |
|---|---|---|---|---|
| `full` (`N_OPLL = 2`) | 24,378 | 24.4k–27.4k | 9.2k–12.2k | ≥ 76 |
| MSX1 (no V99, TC, MSX2 devices; VRAM 16 KiB) | ~17,120 | 17.8k–20.3k | 2.5k–5.1k | 43 |
| MSX2/2+ WD2793 or none (no TMS, TC) | ~19,150 | 19.6k–22.3k | 4.4k–7.1k | 74, only if every RAMB18 pairs |
| MSX2/2+ TC8566AF (no TMS, WD) | ~21,350 | 21.6k–24.4k | 6.4k–9.2k | 74, same |

The OOC column subtracts the measured blocks from 24,378: one OPLL 921 (half of 1,842), TMS 584, TC8566AF 3,721, WD2793 1,523, V99 2,139,
and for MSX1 also RTC, S1985, Matsushita, Kanji12, rensha and msx2_ram (~473). Glue that a removed block leaves behind in `devices` and
`MSX` is not subtracted. The BRAM column is the full set's 59 RAMB36 + 33 RAMB18, less 4 RAMB18 for one OPLL; MSX1 also less 28 RAMB36
(VRAM) and 5 RAMB18 (V99's FIFO and line buffers, RTC, Matsushita).

- One bitstream is impossible: the full set is over the part itself.
- The three-way split of §6.3 leaves every MSX2/2+ variant 4–9k over. §6.3 gave it a chance at the low end of §6.2 (16,200 and 17,000
  for the core side). The measured floors are 19.6k and 21.6k.
- The host switches are not measured. Even if dropping JTAG and the network gave 3k, the MSX2/2+ variants stay over. MSX1 comes within
  reach only with every no-loss lever plus the switches.
- §6.3 step 4 (smaller implementations, or machines left out) is needed for MSX2/2+ in any split.

**Which blocks dominate, and which levers hit them:**

| Lever | Hits | Gain |
|---|---|---|
| FDC split (§6.3 step 3) | TC8566AF or WD2793 | 3.7k / 1.5k |
| `N_OPLL = 1` (step 2) | the second OPLL | ~0.9k + 4 RAMB18 |
| MSX1 split | V99, MSX2-only devices | 2.1k + 0.5k + 28 RAMB36 |
| `N_SCC = 1` | the second SCC | ~0.45k |
| Keyboard character mode | `pc_rom` | 2 RAMB36, ~0.2k |
| R800 out (step 1) | `TV80_Reg` as a RAM, MULUB/MULUW decode | ~0.75k + unmeasured |

- **R800 out:**
  - The context registers are already pruned: `msx_cpu` has 32 FF of its own, because `r800_sel` is the S1990 stub's 0.
  - But `DIRSet` still keeps the register file in flip-flops: Vivado decides that before the constant reaches it. A patched `tv80_reg.sv`
    without the `DIRSet` load lets the file be a RAM (3 read ports, 1 write: about 8 RAM32M). That saves ~750 LUT and 128 FF.
  - P14 (decision 5) would then need another state path for the CPU registers.
  - What else is left is the MULUB/MULUW decode under `.r800(msx_config.cpu == R800 || ocm_r800)` (`msx.sv:188`). That is a one-line
    patch.
- **Levers §6.3 lacks:**
  - **`ROM_STYLE distributed`** for the IKAOPLL and jt49 ROMs: −9 RAMB18, +~250 LUT.
  - **Step 4 candidates:**
    - `memory_upload`, 4.1k (17 %), a loader that runs only at load time. The app already builds the packs, so it could write the tables.
    - The disk chain, 6.5k: two controllers, each with its MFM modem, plus the drive model's own modem pair (`fdd` receive 783, transmit
      233). The TC also has four `headseek` units (792 LUT) for two drives.
    - `nvram`, 1.6k.

**Point 5: pull the per-variant OOC measurement ahead of WP3. Yes. It is feasible now.**
- It is the OOC half of WP4 (`build.tcl` variant loop, `measure/variants.tcl`), whose inputs §9 lists as WP3a-c. It needs none of them.
- **Why:**
  - `msx_top` alone is ~9k over the headroom, so step 4 is certain, not a fallback.
  - Step 4 can change what WP3 builds. Example: if `memory_upload` (4.1k) gives way to tables written by the app, the staging path of WP3b
    (`msx_avl.sv`, download emulation) serves only the tape.
  - Decision 3 can then be taken with numbers before WP3b/c, one question at a time.
  - WP3a (clock, gate, registers) does not depend on the variant and can go ahead in parallel.
- **How:**
  - `build.tcl` loops `msx_ooc` over the variants of a keyed file (`cores/msx/measure/variants.tcl`): name, file substitutions, defines.
    Defines go in with `synth_design -verilog_define`.
  - Package values come from `ifdef MSX_V_*` in `msx_package.sv`: `N_OPLL`, `N_TC8566AF`, `N_SCC`. Its `.diff` grows; lint still proves it.
  - Variant stubs (`dev_v99`, `dev_tms`, `dev_WD2793`, the MSX2-only devices) go outside `rtl/stub/`, because `lint.sh` step 5 demands
    each stub there.
  - The VRAM depth patch is not needed for the LUT numbers. Its BRAM effect is arithmetic.
- **S3:**
  - The rule is about the variant the *flat* flow builds. That flow stays the example's.
  - OOC variants defined in a keyed file under `cores/msx/` move the key, so the builder runs them.
- **Cost:** ~1 min 45 s per variant, so 6–8 variants add about 15 min to the run.
- **Also in that run:** the lever variants (`ROM_STYLE`, `.r800(0)`, `TV80_Reg` LUTRAM, `N_SCC = 1`).
- **The host switches** (the flat half of WP4) need no WP3 either: one measurement run with `features = ""` and `defs = "NO_NET"`
  (key fields; `top.v:126,780,1229`), then reverted.
- Then Alex decides decision 3 with measured numbers, one question at a time.

## Fix check (2026-12-18)

Checked `34ea086` (fixes and variant loop) and `7b458ee` (docs) at origin/main `7b458ee`. Run 50223863251 is green. Entry
`bit-msx-54704fa4305b95bd` (`key`: commit `34ea0865`) was downloaded into a new scratch directory, and its SHA256SUMS were OK. I ran
`test_vendor.cc` locally (green, "14 diffs reproduce their copies") and `sim/lint.sh` (green, all controls fail as they should).

**Verdict: WP2 accepted.** I1–I4 and M1–M8 are fixed. The measurement can be trusted. Its numbers are read correctly, and each variant
contains what §6.2 says. Three small text points remain (F1–F3), and they do not hold WP2.

**The fixes**
- **I1.**
  - `test_vendor.cc` S1.7 applies every `rtl/**/*.diff` itself (strict: offset 0, every context line compared, hunk counts checked) and
    compares the result with the copy. It also checks diff↔copy pairing.
  - It runs in CI: the "Lint core:msx" job of run 50223863251 prints "14 diffs reproduce their copies" and "test_vendor: green".
  - Six controls, each red. `lint.sh` step 1 uses `patch -F0`.
- **I2.**
  - Each of the 14 copies starts with a dated modification line, and the diff carries it.
  - NOTICE lists the 14 with the original's licence (11 GPL-3.0-or-later, `tc8566af` GPL-3.0-only, the two `tv80` files Wallner's licence).
  - `make_notice.py --check` exits 0.
  - Design §0, §1.3, §1.4 and §1.5, PROVENANCE and LICENSING are updated.
- **I3.**
  - `msx_top.sv` now has `ddram ddram (.reset(reset), …)`, as upstream.
  - `lint.sh` step 8 checks it, and its control (the line back on `rst_core_async`) is red.
  - My WP3b note is not in design 3.5 yet: a CAS replaced without a reset keeps the stale line in upstream too. It is for WP3b, not WP2.
- **I4.** Design §2.4 now has the measured 36 + 17, the overrun by one tile, the `ROM_STYLE` lever, and risk 4.
- **Minors.**
  - M1: the `dev_ocm` comment now names the four outputs that differ from upstream, and why that is harmless.
  - M2: `dpram_dif` and its lint step are gone.
  - M4: `TV80a`, 23 parts.
  - M5: `-F0`.
  - M6: commits named.
  - M7: `mem_limit` is `(MSX::BRAM_WIDTH != 0 ? 28'd1 << MSX::BRAM_WIDTH : 28'd0)`.
  - M8: the 47 warnings are listed under risk 2.

**The main bitstream did not change in content.**
- The configuration data of `msx.bit` in `bit-msx-54704fa…` and `bit-msx-9a5f43ee…` are the same size, and only 6 bytes differ.
- Offsets 78-79 are the value written to register 0x0D (`3001a001`, USR_ACCESS): `9634394a` against `96344953`, the build time stamp
  (03:37 against 04:37).
- The other 4 bytes are the CRC word after `30000001`.
- Every frame is identical. WNS is +0.084 in both.

**The measurement**
- **Separate runs.** `msx_ooc` creates a fresh in-memory project per variant and closes it (`build.tcl`). So no file of an earlier
  run is still read in.
- **The defines are applied.**
  - `-verilog_define` is used, and `lint.sh` checks the preprocessed package (`OPLL=1 TC8566AF=0` / `OPLL=2 TC8566AF=1`).
  - The hierarchy confirms it: every variant has one `OPLL_INSTANCES[0]` (913/904/903 LUT); `msx1` and `msx2_wd` have no `TC8566AF`.
- **Each variant against §6.2, read from the published hierarchical tables:**
  - `msx1`:
    - has: TMS (578), WD2793 (1,515), `fdd` (1,249);
    - lacks: V99, RTC, S1985, Matsushita/CIEL, Kanji12, rensha, `msx2_ram`.
    - `reset_status` (6 LUT) stays, although §6.2 lists it among the drops. That is noise.
  - `msx2_wd`:
    - has: V99 (2,591), WD2793 (1,532), RTC, S1985, Matsushita, Kanji12, rensha, `msx2_ram`;
    - lacks: TMS and TC8566AF.
  - `msx2_tc`:
    - has: V99, TC8566AF (3,709);
    - lacks: TMS and WD2793. The drive model stays (`fdd` 1,293).
- **The stubs.**
  - Each `measure/stub` module gives the values its original gives when not enabled. Examples: `dev_tms`/`dev_v99` give VRAM addr/data
    `'1`, we 0, video `'0`, data FF; `dev_WD2793` gives the vendored `fdc_if_idle` on the FDD bus.
  - `lint.sh` elaborates each variant, and each one without its stubs is refused.
- **The numbers are read correctly.** The `=== VARIANT` lines equal the `Slice LUTs*`, `Slice Registers`, `RAMB36/FIFO*`, `RAMB18` and
  `DSPs` rows of each variant's own summary in `vivado.log` (24,381/14,840/36/17/9; 16,630/9,988/20/8/9; 19,613/12,132/36/13/9;
  21,918/12,746/36/13/9). `msx.md` and §6.2 carry the same values.
  - The block RAM checks out:
    - `msx1`: 20 RAMB36 = `vram_lo` 16 + track 2 + `pc_rom` 2. 8 RAMB18 = 17 − 4 (one OPLL) − 3 (V99) − RTC − Matsushita.
    - MSX2 variants: 13 = 17 − 4.
- **S3.**
  - `ci/keys.py:40` excludes only `app/`, `sim/`, `logo/` and `core.toml`, so `measure/**` and the package `ifdef`s are key fields. The
    key moved (`9a5f43ee…` → `54704fa4…`), and the builder ran the variants.
  - There is one key per core, not one per variant: every variant runs in every build of the entry. That is the intended form.
  - A side effect: a variant that fails makes the run red after the flat flow, so a broken measurement stub also holds back the
    shipped core's entry. This is stated in the design and accepted.

**The two §6 mismatches.**
- **MSX1 VRAM.** Confirmed: `msx1` keeps `vram_lo` (64K × 8, 16 RAMB36), and `vram_hi` is swept.
  - But §6.2's wording "saves 12 beyond what is measured here, not 28 against the full set's 32" mixes two baselines (F3).
  - Against the full set, an MSX1 bitstream with the depth patch still goes from 32 to 4 RAMB36: it saves 28, as §6.4 says. Of those 28,
    the measured variant already shows 16, and the patch adds 12.
  - With host and shell: 55 tiles measured, 43 with the patch.
- **V99 +452 when the TMS is stubbed.** Confirmed in the tables, and the cost is real, not moved:
  - The growth sits in `VDP_i`'s own logic (5 → 462 LUT). Its sub-blocks are unchanged within ±15 LUT.
  - The `devices` totals add up: 12,516 − 3,721 (TC) − ~940 (OPLL) − 584 (TMS) + 452 ≈ 7,733 measured.
  - So removing the TMS saves ~130-150 LUT net, not 584.
  - The cause ("the merge lost its constants") is not shown by the reports. That does not matter for the decision.

**Fit with the measured numbers.** Core side = OOC × 0.92–0.98 + shell 2.0k–3.5k, against 15,214:

| Variant | OOC | Core side | Over |
|---|---|---|---|
| `full` | 24,381 | 24.4k–27.4k | 9.2k–12.2k |
| `msx1` | 16,630 | 17.3k–19.8k | 2.1k–4.6k |
| `msx2_wd` | 19,613 | 20.0k–22.7k | 4.8k–7.5k |
| `msx2_tc` | 21,918 | 22.2k–25.0k | 7.0k–9.8k |

`msx1` is 0.5k better than my estimate. Each MSX2/2+ variant is 0.4–0.6k worse, because of the V99 effect. The verdict is unchanged:
**not even the three splits fit**. Step 4 is needed for MSX2/2+; MSX1 needs every no-loss lever plus the host switches. The lever
variants and the host-switch run are not built yet, and the design says so.

**Left (text only):**
- **F1.** Control c2 of S1.7 (`test_vendor.cc`, "a diff changed (a '+' line)") flips the first `"\n+"` of the diff. That is the
  `+++ b/` header, so it turns red through the header check, not through a changed added line. It is still red, and c1 covers the
  comparison path. Fix: search from the first hunk, `d.find("\n+", d.find("\n@@"))`.
- **F2.** `tv80.sv` and `tv80_mcode.sv` say "(GPL-3.0 section 5(a))" in their new first line, but their licence is Wallner's (NOTICE
  says so). Write "modification notice" there.
- **F3.** The §6.2 VRAM sentence, as above.
