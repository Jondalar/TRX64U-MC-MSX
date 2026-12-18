# Plan B review: the re-planned architecture against the code

Reviewer, 2026-12-18. Reviewed: the Architect's uncommitted re-plan of `docs/specs/msx-architecture.md` for option B (0, 3.2-3.5, 4.x
notes, 6.1, 6.4, 6.5.4, 7, 8, 9, 12; `git diff`). Code read: vendored `memory_upload.sv` (all of it), `system_memory.sv`, `msx_config.sv`,
`msx_slots.sv`, `devices.sv`, `kanji.sv`, `kanji12.sv`, `rtc.sv`, `s1985.sv`, `matsushita.sv`; `rtl/patched/msx_system.sv`, `nvram.sv`,
`memory_upload.sv.diff`; `rtl/msx_top.sv`, `rtl/msx_regs.v`, `layer2_msx.v`, `build.tcl`, `measure/variants.tcl`, `core.toml`,
`app/desc.toml`, `app/sdk.toml`, `app/lib/msxpack.h`; `tools/build_core.sh`, `tools/build_core.tcl`, `ci/keys.py`, `ci/lint.sh`,
`ci/dispatch.py`, `ci/bits.py`, `ci/ghrel.py`, `ci/upstream.toml`, `tools/check_ownership.py`, `.github/workflows/pipeline.yml`,
`sdk.pin`; SDK 0.6.6 `api.md`, `menusim/coreapp/src/freeze.cc`, `handover.h`; `blocks/host/rv_dcache.vhd`, `ddr2_port.v`,
`blocks/contract/layer2_ports.txt`; trx64mc-builder `origin/main` (`1ba07f6` and later): `pull/config.py`, `pull/trust.py`,
`pull/publish.py`. Both firmware-pack XMLs grepped for FDC cartridges.

## Verdict

- B is planned as a whole: every package of the earlier plan has a place under B (9.1), the two-core-id route is the only one the
  pipeline has, and nothing outside the fork is needed for it.
- **Two blocking findings, both about WP-R1's contract:** the app has no path to the loader's tables (B1), and the list of what the
  loader must drive is incomplete (B2). Both are fixed in the briefs, not by re-planning.
- **WP-R1 and WP3a can start once B1 and B2 are in their briefs.** WP6 can go on now in its first mode; I2 must be in WP-R1's brief
  before WP-R1 touches `msx_system.sv`.

## Blocking

**B1. The app cannot reach R1's tables: no register path, no owner, and 9.3's "paths disjoint" is not true.**
- WP-R1's loader is "written by the app while the machine is held in reset" (9.2). The app's only register path is the window `cw_*`
  (17 address bits, `layer2_ports.txt`). Today `msx_regs.v` decodes page 0 and page 6 only (`msx_regs.v:94-100,122,142`).
- WP-R1's outputs name `rtl/own/msx_loader.sv`, `app/lib/msxload.*`, `sim/loader/`. The write path needs four more files: the decode in
  `rtl/msx_regs.v`, ports on `layer2_msx.v` and `rtl/msx_top.sv`, entries in `app/gateware.toml` (TOML A). All four belong to WP3a,
  which starts at the same time.
- The same gap exists for R3: the `ps2_key` event register (2.1 gives it to `msx_input.v`, WP3c) and STATUS `leds.kana`. It also exists
  for R2's device-RAM port. And `rtl/msx_regs.v` and `app/gateware.toml` are missing from the shared-file list of 9.3.
- **Fix:** WP3a writes the full register map for B into its spec before coding. The map holds CTRL, STATUS (bits defined, I3), VARIANT,
  statistics, the 16 status bytes (I4), a loader page (for example cw page 1: offset, data, write strobe, as a bus to `msx_top` on
  `cpu_clk`), the key event of R3, and reserved offsets for RTC, tape and R2.
  - WP3a builds the decode and the port bundle.
  - WP-R1 builds only what sits behind them.
  - The write side lives on `cpu_clk` and the read side on `msx_clk` (an asynchronous group, 2.3). They are quasi-static, because
    writes happen only under the reset hold. Say so in the XDC and in the loader's header.
  - Add `msx_regs.v` and `gateware.toml` to the shared files.

**B2. WP-R1's row lists only part of what `memory_upload` drives. A coder who builds that list builds a loader the machine cannot use.**
The ports are `memory_upload.sv:19-60`; the consumers are in `rtl/patched/msx_system.sv`. Missing from the row:
- **`io_memory[8]`**: the Kanji ROM windows. `kanji.sv:39-40` and `kanji12.sv:36-37` read `io_memory[io_device[0].mem_ref]`. Set at
  `memory_upload.sv:579-586,864-866`. Kanji is in 34 of the 252 machines (census 2.2).
- **The firmware switch, live:** `active_block.mapper = fw_block[layout_id] && !firmware_sw ? MAPPER_NONE : ...`
  (`memory_upload.sv:271-274`). `firmware_sw` is status[26] (`msx_config.sv:97`), and it changes while the machine runs. So `fw_block[64]`
  and `fw_mapper` must be table bits, and the gate must stay in RTL.
- **`main_RAM`, `main_ram`** (`memory_upload.sv:265,281-283,987-990`): only `PANASONIC_RAM` sets them. In the XMLs only NIA-2001, FS-A1GT
  and FS-A1ST name it, all out of scope. Tie them off, and let the bench confirm it.
- **The reset outputs:** `upload_reset` drives three signals, not one (`msx_system.sv:187-192`):
  - `reset`;
  - `hard_reset`;
  - `sram_init`, which is driven only by `upload_reset` and not by `status[0]`.
  - `sram_init` fills the device SRAMs with FFh. It must stay high for at least 2,048 machine clocks (Matsushita `init_cnt`,
    `matsushita.sv:110-116`). The RTC needs 64 clocks (`peripheral/rtc.sv:441-452`) and the S1985 one (`s1985.sv:85-86`). A CTRL reset hold that
    drives only `status[0]` never initialises them.
  - So the loader must drive `upload_reset` while the app holds it. The app holds it for at least 2,048 `msx_clk` edges with the gate
    open (`hold_reset`, 3.3).
- **What `nvram` reads until WP-R2 removes it:** `load_sram`, `upload_busy`, `upload_pending`, `machine_id`, `rom_crc`, `flash_area`
  (`msx_system.sv:432-463`).
  - `hold = load_sram || ...` (`nvram.sv:256`), so `load_sram` must be tied 0. Otherwise the machine sits in reset.
  - With the EXT port tied idle, `main_seen` never rises. `nvram` then never enters `S_WAIT_ACK` (`nvram.sv:307`) and stays inert. That
    is the right interim state, but it must be written down.
- **The lookups must read asynchronously.** `layout_id` is combinational from the CPU address (`msx_slots.sv:113`). `active_block`,
  `active_RAM` and `lookup_SRAM[active_block.ref_sram]` are used in the same clock (`msx_slots.sv:116-141`).
  - Upstream reads `lay_slots` and `ram_slots` by continuous assignment, an asynchronous read (`memory_upload.sv:220-223,263-264`).
  - A block RAM adds a clock and breaks every slot access. Write this into the row.
- **`upload` to `system_memory`** (`system_memory.sv:61-64,82-88`) is tied 0. **`kb_upload_memory`** stays idle until R3 (the row says so).
- **Fix:** replace the row's list with the full port list above, each port marked "table written by the app", "live RTL" or "tied
  until R2/R3".

## Important

**I1. The equivalence bench is close, but it leaves out four things.**
- **The package of each bitstream.** Free device copies come from `MSX::dev_slots` of the build's package (`memory_upload.sv:176-178`).
  So the outcomes `ERR_DEVICE_MISSING` and `ERR_MISSING_SOURCE` (`:573,870`), and the FDC position (`:189,811`), depend on `N_*`.
  - The bench must run once with MSX1's package and defines and once with MSX2/2+'s (`MSX_V_OPLL1`, both FDC faces).
  - Example: FM-PAC beside a built-in MSX-MUSIC is `ERR_DEVICE_MISSING` only with `N_OPLL = 1` (9.4 relies on that).
- **Compare outputs, not table encodings.**
  - For each of the 64 `layout_id` and both `firmware_sw` values: `active_block`, `active_RAM` and `lookup_SRAM[ref_sram]`.
  - The 96 `io_device` entries, `io_memory`, `slot_expander`, `msx_config` and `flash_area`.
  - The system memory image over `[0, final ram_addr)`. That image includes the RAM power-on patterns (`:111-119,661-669`) and the
    FFh fills of SRAM and flash (`:689-692,736-740`), not only ROM bytes. The row says "ROM bytes into system memory"; it should say
    "the image".
- **Missing cases:**
  - an FDC cartridge in a machine with its own FDC (the restart through `fdc_cart_off`, `:817-823`);
  - `ERR_FDC_PRESENT` (`:824-828`);
  - a plain ROM without a DB entry, by its header (`:285-311,1038-1056,1081-1099`);
  - `ERR_ROM_TOO_BIG` (`:756-759`);
  - `ERR_NO_MEMORY` (`:932-936`);
  - `ERR_NOT_SUPPORTED_CONF` for a newer pack (`:499-501`).
- **The reset contract.** `sram_init` is not a table, so no table compare sees it. Add a check in `sim/loader/` or `sim/machine/`: after
  the app's load, the Matsushita SRAM is all FFh. Control: a hold shorter than 2,048 clocks fails.

**I2. WP6's second mode cannot run after WP-R1 as WP-R1 is written.** WP-R1 patches `msx_system.sv` with `memory_upload` out. S2 must
then compare "the vendored loader on WP8's packs and R1's tables (equal)" in one tree (9.1 WP6, 9.2 WP6).
- **Fix:** WP-R1's patch keeps both loaders behind a define (for example `MSX_UPSTREAM_LOADER` for the benches only). The flat and OOC
  lists build R1.
- Also say whether R1 enters the main `rtl` list at WP-R1's end, or stays a variant until WP-M1. The row names OOC variants `msx1_r1` and
  `msx2_r1`, which only make sense in the second case.

**I3. WP3a does not define STATUS under the gate, and the base's freeze depends on it.**
- `freeze.cc:17-23` stops the machine, then waits up to `timeout_ms` (200, `desc.toml [freeze]`) for STATUS & 0x02. Otherwise it logs
  "no PAUSED" and opens the menu anyway.
- Today bit 1 is the registered halt request (`layer2_msx.v:273-285`), not an acknowledgement.
- With the gate, `halt` crosses from `cpu_clk` into `msx_free`. Bit 1 must come back only after `run` has really fallen.
- Under the reset hold the gate stays open by design. Bit 1 must still read 1 there, because R1 loads with the menu frozen.
- **Fix:** define STATUS bit 1 and `c64_halted` as "halt seen, and (gate closed by it, synchronised back, or reset hold)". Test both
  cases in `l2.sh`.

**I4. The status word and the machine's options have no package.**
- 2.1 says the app writes the 16 bytes of `status[127:0]`, but no package builds that register.
- No package maps the options upstream's OSD set (`msx_config.sv:83-104`) into app settings:
  - joystick swap [13];
  - firmware switch [26];
  - cassette audio source and tape monitor [40, 42];
  - border [41];
  - the audio page [57:83];
  - rensha speed [84:86];
  - keyboard and kana layout [87:90, 93:94];
  - mouse mode [95:96].
- Under the no-silent-drops rule, each option is either built or decided out with Alex.
- **Fix:** the register goes to WP3a (B1). The settings go to WP18 (or WP9a for the ones the first picture needs). List them.

**I5. R2's "device RAMs through a small port while the gate is shut" cannot work.**
- The RTC, S1985 and Matsushita RAMs are clocked by `cpu_bus.clk`, which is the gated clock (`msx.sv:128`; `msx/devices/rtc.sv:43` and
  `peripheral/rtc.sv:448-458,464-476`; `s1985.sv:53-64,85-90`; `matsushita.sv:111-129`). With the gate shut they have no clock edge.
- The app must save while the base has frozen the machine (`freeze.cc:17`): on menu open, "Save SRAM", and `media_flush`. That needs
  either:
  - a gate term, a short device-RAM window with the CPU held (what the save window was), or
  - patched copies of the three devices with a second port on `msx_free`, and the CPU-side writes reworked.
- Loading under the reset hold works, because the gate is open then.
- **Fix:** decide before WP-R2. Note it now in WP3a's `run` formula as a reserved term, so the gate is not rewritten later.

**I6. WP-M1 changes the base list of every measurement and does not say so.**
- Variants are deltas against the `rtl` list of `core.toml` (`variants.tcl:3-5`; `build.tcl:32-41,135-140`). `build.tcl` measures that
  list as `full`.
- When WP-M1 makes `core.toml` MSX1 (with `rtl/stub/msx1/`), three things follow:
  - `full` becomes MSX1;
  - every `msx2_*` variant measures an MSX2 without a V99;
  - `sim/lint.sh` step 6 breaks.
- The MSX2/2+ figures of R2, R4a and R4b, which risk 1 and decisions 8 and 9 need before WP-F2, have no source after WP-M1.
- The machine bench needs MSX2/2+ file lists after WP-M1 too.
- **Fix:** WP-M1's outputs add a rewrite of `variants.tcl`: MSX2/2+ variants drop `rtl/stub/msx1/*` and add the vendored devices.
  Also lint step 6, and a variant-parametric file list for `sim/machine/`. Each package that changes the `rtl` list keeps
  `variants.tcl` in step (WP-R3 drops `keyboard.sv`, which `msx2_wd_kbd` drops already).

**I7. WP-V's generator misses the identity register and three smaller things.**
- **The identity register.** The base refuses a bitstream whose ID block differs from `desc.toml [core] id`: SDK
  `menusim/coreapp/src/run.cc:863-868` sets `identity_refused`, and the core is never released (`api.md` 6.14.13). `docs/upstream/fork.md`
  says a second core has "another ID register". The ID is a literal in
  `layer2_msx.v:295` (`.ID(32'h4358534D)`). The plan changes `desc.toml` id but renames only the module. `msx2` would stay held at
  every start.
- **Builder time.** `build.tcl` also runs the `full` OOC and the three host-switch passes. Gate them like the `measure/` loop, or the
  builder pays for them on every `msx2` build.
- **The repository documents.** README, BUILD, PROVENANCE and LICENSING must name both cores (`fork.md`, "A second core").
- **`msx2`'s file list.** It lives in the generator. Nothing elaborates it locally: no `sim/` in the copy, and `sim/lint.sh` reads
  `msx`'s `core.toml`. Let `sim/lint.sh` and `sim/machine/` read it.

**I8. Two ask-by points come earlier than the plan sets them.**
- **The USB-HID request:** "before WP-R3 starts", and WP-R3 is the next free coder.
  - `keys_read` gives the C64 matrix only (`api.md` 4.15.15). The keys an MSX has beyond it (TAB, ESC, GRAPH, CODE, SELECT, STOP, F1-F5,
    the cursor keys as their own keys) then have no direct way in.
  - If MultiCore does not give raw events in time, what R3 ships without them is Alex's decision, not a default.
  - The outward request needs Alex's OK now.
- **P14 (decision 5):** "by WP-R4a". But 9.2/WP19 wants "the state ports of R3/R4", while decision 5 says "R3's matrix is readable",
  and WP-R3's row builds no read or write port.
  - Either ask decision 5 before WP-R3, or give WP-R3 a matrix read/write port regardless (a few LUT).

## Minor

- **M1.** 3.4's body still says `c_addr = (0x04000000 + sysaddr) >> 1` (line 366). It still lists ch3 and the P14 copy engine as hub
  clients (360, 363-365) under the B note that removes them. Rewrite the lines; do not only annotate them.
- **M2.** In 2.1, "with `BRAM_WIDTH = 0` the limit is 32 MiB + 1 byte" is stale. The patch makes it exactly 32 MiB
  (`memory_upload.sv.diff`, hunk at 162).
- **M3.** §0 item 4 says "no download emulation". 3.5 keeps it for index 5 (the cassette).
- **M4.** In 9.3, "R1 ... costs about nothing on that path" understates it. R1 (L) + WP9a (M) is the longer chain against WP3a + WP3b/c
  (M + M), so the first picture waits for R1.
- **M5.** WP-M1's proof does not exercise R3: C-BIOS has no BASIC, so the board session cannot type. R3 is on WP-M1's path for fit
  (-0.45k, 2 RAMB36, 2 RAMB18) and because R1 writes no keyboard tables. Say that, and prove the key path in WP20/S15 with a cartridge.
- **M6.** WP3c changes `GEOM_LINES`/`PIX_W` in `msx_regs.v` (WP3a's file) and `W`/`H` in `app/lib/msx.cc` (WP9a's file). Add both to
  the shared files.
- **M7.** Until WP-M1, the MMCM output of WP3a drives nothing in the flat flow: `msx_top` is out. Vivado may remove it, and then neither
  its timing nor its lock is seen. Give it a load that the app reads: a `msx_clk` frequency counter in STATUS or statistics. It also
  gives a board check before WP-M1.
- **M8.** `sdk.pin` is 0.6.6 (`6960dbf`), not 0.6.5 (header, line 10). The sections cited (4.14.8, 4.15.7, 4.15.11, 4.15.15) are
  unchanged; only 4.13.2 and 4.13.20 differ.
- **M9.** Decision 4: on the builder host the `bit-*` release is created by trx64mc-builder `pull/publish.py:208,325-327`
  (`target_commitish` = the default branch), not by `ci/bits.py`. `ci/ghrel.py:167` takes a target for the other hosts. The conclusion
  stands.
- **M10.** 6.5.3 arithmetic: 13,897 × 0.96 + 2,569 − 350 = 15,560, not 15,422. Against 16,214 that is −654, not −792. The headline
  −0.7k holds.
- **M11.** `msx.md` (decision 3) says "both with both FDCs". The plan gives MSX1 only the WD face. That is right: the only FDC cartridge
  in either firmware pack is the Philips WD2793 (`CART_FW_EN.xml:222`, `CART_FW_JP.xml:221`). Make `msx.md` say so.
- **M12.** 3.2: the hand-over page `0x03EFF000` (`coreapp/src/handover.h:11`) lies inside system memory. It is harmless: the app copies
  it at start, and the worst case of 21 MiB ends at `0x034FFFFF`. Name it as on loan instead of counting all 32 MiB as the machine's.
- **M13.** R1's app side holds `vampier.db` (65,208 bytes), the firmware pack directory and the configurations, and stream buffers.
  `sdk.toml` declares `heap_keep = heap_peak = 0`. State the budget, or static buffers, in WP-R1.
- **M14.** WP-V to WP-F2 on one branch for months means `cores/msx2/` is regenerated on every rebase. Alternative: keep `cores/msx2/` on
  `main`, outside `[fork] cores`. `--check` keeps it in step there. Only the `trx64.toml` line goes on a branch for the builder runs
  (rule a builds a maintainer push on any branch: `pull/trust.py` `judge`, `pipeline.yml:10-11`).
- **M15.** Risk 8: comment-only edits usually move no key, because `ci/code_hash.py:98-104` cuts comment nodes out. A file whose cut does
  not re-parse to the same tokens is hashed raw, so for that file a comment edit does move the key.
- **M16.** WP-M1's dependency column should name decision 4 (8 sets it "by WP-M1's push").

## What holds

- **Two core ids are the only way to get two bitstreams.**
  - `build_core.sh:46-58` stages `cores/<id>/` alone and needs `layer2_<id>.v`.
  - `keys.py` `specs()` keys one id; `CORE_KEYS` makes `defs` and `rtl` key fields.
  - A pathspec `cores/msx` does not match `cores/msx2`: tried with `git ls-files -- cores/exampl`, which is empty.
  - `dispatch.py` orders one lane `bits:<id>` per missing entry.
  - Ownership: `cores/*` belongs to the fork (`ci/upstream.toml`).
  - `lint.sh core:<id>` needs `core.toml`, `layer2_<id>.v` and the app checks, nothing more.
  - The builder row `msx` (`pull/config.py` at `1ba07f6`) has the entry regex `^([a-z][a-z0-9_]{1,23})-...`, lane `bits:{id}`, 32
    entries.
  - `pipeline.yml` runs on every branch.
  - Nothing outside the fork is needed. The two requests (`[[variant]]`, core switch) are wanted, not needed.
- **Where the ROM bytes go.**
  - The app reads each file from SD (through `msxpack`'s `Io`) and writes it with `ddr_write` to `0x01000000 + off` (`api.md` 4.15.7)
    at `0x02000000 + sysaddr`.
  - With `BRAM_WIDTH = 0`, `sdram_addr` is the identity (`system_memory.sv:46-48`), so that is the byte the machine reads on ch1.
  - The RISC-V does not cache it: its cache limit is `0x00EA` (`rv_dcache.vhd:33,198`). The core's writes there toggle no flush
    (`ddr2_port.v:212`).
  - No staging is needed. Coherence with WP7's cache is the invalidate already planned.
- **WP-M1 needs no cache.** The path is CPU → `msx_slots` → `system_memory` ch1 → `msx_top` ch1 → WP3b's bridge on `msx_free`.
  - The bridge drops `run` on every access until the 128-bit word is back on `c_*` (the gate of 3.3, with "miss" = "bridge busy").
  - Writes go straight through. ch2 and ch3 are idle for C-BIOS.
  - The machine runs slower than real time but exactly, because every clock stops together.
  - Without R1, MSX1 does not fit at the middle without lossy levers (6.1), so WP-M1 with R1 is the earliest first picture.
- **WP6, first mode, is independent of WP3a-c and R1.**
  - Ideal memory answers on ch1-ch3.
  - The packs go through `ddram.sv`'s Avalon side from a model at `package.sv`'s regions, with the index 1/2/6 strobes.
  - The C-BIOS logo hashes need no key, RTC, NV or writer. The golden hash should come from a rendered frame checked once by eye and
    committed, not only from the first run.
- **The MMCM figures check:** 100 MHz / 5 × 47.25 = 945 MHz VCO, / 44 = 21.47727 MHz.
- **The halt rule of 3.3** matches the halt as wired (`layer2_msx.v:273`).
- **The risk-15 flow works:** a maintainer push on a branch is trusted by rule a, and `[fork] cores` on `main` decides the
  pre-releases.

## Fix check (2026-12-18)

Reviewer, second pass. Checked: the uncommitted `msx-architecture.md` (3.3, 4.5, 8, 9.1-9.5, 10 "Plan-B review", 12, risks) against the
code. Read: `rtl/patched/memory_upload.sv:19-60,160-283,380-481`, `rtl/patched/msx_system.sv` (all), `rtl/patched/nvram.sv:180-330`, `msx.sv`,
`msx_slots.sv:100-160`, `msx_config.sv:83-125`, `system_memory.sv:52-101`, `matsushita.sv:105-121`, `peripheral/rtc.sv:436-490`,
`s1985.sv:50-91`, `peripheral/keyboard.sv:23-50`, `mappers/panasonic.sv:76-91`; `rtl/msx_regs.v`, `layer2_msx.v`, `rtl/msx_top.sv`,
`core.toml`, `build.tcl`, `measure/variants.tcl`, `sim/lint.sh`, `sim/l2/l2.sh`, `sim/machine/tb_machine.cpp`, `ci/lint.sh:130-160`,
`app/tests/test_vendor.cc`, `app/tools/make_notice.py`, `app/gateware.toml`, `app/desc.toml`, `app/lib/msx.cc`, `PROVENANCE.md`,
`LICENSING.md`, `blocks/host/hdmi_out.v`; SDK 0.6.6 `api.md` 4.15.15, `coreapp/src/rawkeys.{h,cc}`, `engines.cc:20-31,117-135`,
`descrec.cc:1817-1824`, `tools/descrec.py:39-56,1755-1765`, `sectors.h:14-23`, `run.cc:859-868,998,1025`, `freeze.cc:15-25`;
`docs/upstream/multicore/core-app-guide.md:124,315-325`; MultiCore `cores/amiga/app/desc.toml:459-475`, `app/gateware.toml:379-390`,
`rtl/trx/amiga_regs.v:34,86-90,290,333`, `rtl/trx/amiga_input.v:103-133`. The working tree as it is now, WP5's uncommitted edits included.

### Verdict

- **B1 and B2 are resolved** (points 1 and 2 below). **WP-R1 can start.**
- **WP3a can start with F1, F3, F4 and F5 in its brief.** All four lie in WP3a's own files; none is a re-plan.
- **WP-R3 can start, USB part included.** Q-USB rests on a false premise (F2): the pinned SDK already gives a core the USB keyboard
  as raw key events, and MultiCore's Amiga core uses it. Q-USB must not go to Alex or to MultiCore as written.
- **The path boundaries do not hold as written (F6).** All coders share one checkout. The shared-file list also misses files that WP5
  is already editing. One rule fixes both (point 4).

### New findings

**F1 (WP3a's brief, before it builds the commit). SW_COMMIT as a bare toggle loses settings.**
- 9.5 0E0: "any write: the 16 bytes go to the machine side together at the next `msx_clk` edge (a toggle)".
- The base applies a live setting in the menu at once, while the machine is frozen. The gate is then shut and `msx_clk` stands
  (3.3). A person who changes two live options in one menu session ([13], [41], the audio page) makes two commits. The toggle flips
  back, and the machine keeps the old word.
- **Fix:** use request and acknowledge, not a bare flip. A commit while one is in flight is merged: the newest word goes out when the
  acknowledge returns. Take it on `msx_free`, or on `msx_clk` with the merge. 0E0 read b0 = in flight.
- `l2.sh`: two commits while the gate is shut, the second word arrives. Control: a bare toggle loses it.

**F2 (blocking for section 8's Q-USB and for WP-R3's brief). The USB keyboard reaches a core as raw key events today.**
- The SDK the fork pins (0.6.6) has the record `[rawkeys]`: section 10 of desc.toml (`tools/descrec.py:39,1755-1765`;
  `core-app-guide.md:124,320`; `rawkeys.h`).
- `engines_poll` calls `rawkeys_pace` for every described core (`engines.cc:117-135`), a library core too. The base:
  - turns each HID usage into the core's code through the record's `hid`/`mod` tables;
  - writes `{release << 7 | code}` (code 0-127) to the record's register, up to 8 at a time and only while the register's read b0
    says 8 more fit (`rawkeys.cc:98-112`);
  - releases every key when the menu opens, by writing to the register while the machine is frozen (`rawkeys.cc:272-281`). A key held
    across the menu is ignored until it is up (`:284-303`);
  - keeps SCROLL LOCK as the menu key; F10 goes to the machine (`rawkeys.h:7`).
- The held-keys mode is not open to a library core: `descrec.cc:1818` refuses it without `DescCode::rawkeys_held`, and `CoreHooks`
  has no such member. The event mode needs no code.
- MultiCore's Amiga core routes the whole USB keyboard this way: `desc.toml:459-475` (a 104-entry HID table, `mod`, `caps_usage`), RAWKEY
  at `0x1C4` (`gateware.toml:379-390`), and a 16-event queue whose room flag is "count <= 8" (`amiga_input.v:103-133`).
- 128 codes cover the MSX matrix (16 x 8, `keyboard.sv:30-31`), so a positional table HID usage -> row * 8 + column serves every layout.
  Typing by character stays the app's path (C64 keys, paste).
- **What changes:**
  - Q-USB leaves section 8. The section 12 request goes. Risk 6 is closed. WP-R3's "USB HID events once MultiCore gives them" and
    9.3's "WP-R3's USB part waits for Q-USB" become "the `[rawkeys]` table, now".
  - WP-R3 then also changes `app/desc.toml` (a shared file).
  - The map gains a RAWKEY register (F5).
  - P14: the base becomes a second writer of R3's matrix, so "the app's own copy is its state" (WP-R3 row, risk 11, Q-P14) no longer
    holds as worded. The conclusion still stands: no read port. A savestate is taken from the menu, where the base has released every
    USB key and ignores held ones after the close. So a restore starts with every USB key up, plus the app's own keys. Write that.
- **Where the miss came from:** `api.md` documents no record section (`rawkeys`, `mouse`, `sector_media`, `pad` do not occur in it).
  They are in `core-app-guide.md:124`, `tools/descrec.py:25-56` and the headers. Point 5 lists two more of the same kind.

**F3 (WP3a). `MSX_V_MEASURE` is lost where it matters.**
- `build.tcl:194` replaces `TRX_DEFS` for the three host-switch passes; it does not append to it. With `msx_top` kept out by
  `ifndef MSX_V_MEASURE` in `layer2_msx.v`, those three synthesis-only passes take the whole machine in. That costs three machine
  syntheses more per builder run. The HOSTSWITCH numbers then also no longer compare with the base, which is built without the
  machine.
- `l2.sh:68` passes no defines either. It would compile the machine into the layer2 bench, which CI runs (`ci/lint.sh:153-156`).
- **Fix in WP3a's end commit:**
  - `build.tcl:194` becomes `set ::env(TRX_DEFS) [concat $msx_env_saved(DEFS) $hdefs]`. This stays right after WP-M1 too.
  - `l2.sh` passes `core.toml`'s `defs` as `-D`.
  - `build.tcl` goes into WP3a's paths. 9.3's "nobody edits `build.tcl` now" then reads "only WP3a, until WP-V".

**F4 (WP3a; 4.5). The FFh fill runs for as long as `sram_init` is high, not once.**
- Matsushita writes FFh at `init_cnt` every clock, and the 11-bit counter wraps (`matsushita.sv:111-116`).
- S1985 writes all 16 bytes every clock (`s1985.sv:85-86`).
- The RTC's 6-bit counter wraps (`peripheral/rtc.sv:441-452`).
- So a device-RAM load while CTRL b2 is set is wiped. 9.5's order is right (WP-R2 loads after b2 falls). 4.5's "loaded under the load
  hold" is wrong.
- STATUS b3 "cleared with b2" is a clear on the `cpu_clk` side. It says nothing about when `sram_init` falls on the machine side.
- **Fix:**
  - b3 is the machine-side flag synchronised back. It is set after 4,096 advanced clocks with `load_hold`, and cleared only when the
    machine side has seen `load_hold` low.
  - The sequence becomes: clear b2, wait for b3 = 0, then WP-R2 writes.
  - 4.5 reads: "under the reset hold, after b3 has fallen".

**F5 (WP3a's map). Two offsets later packages need are not reserved.**
- **RAWKEY** (WP-R3, F2), for example `0B2`:
  - W: one event into a queue of 16 on `cpu_clk`. The base writes up to 8 back to back, also at menu open with the gate shut, so the
    queue cannot sit behind a crossing into the gated clock.
  - R b0: room for 8 more (count <= 8, as the Amiga's).
  - The queue drains one event at a time into the same crossing as KEY (one event path into R3's keyboard).
  - While WP-R3 is not built, it reads 0 and the base never writes. WP3a builds the queue; WP-R3 gives the codes their meaning.
- **WP7's invalidate:** 3.4 and 9.5 name it, but no register holds it. Example: `0A6`, W.
- Both offsets are free. Nothing else clashes: 000-03F, 0A0-0AB, 0B0-0B7, 0C0-0CB, 0D0-0E0, 0E4-0EC, 0F0-0F7 and 100-1BF are disjoint.
  Pages 1 and 2 are undecoded today (`msx_regs.v:94-100,122,142`).

**F6 (the order of work). One checkout, and an incomplete shared-file list.**
- WP5 and WP6 work in the main checkout. WP5 has already changed these files there, uncommitted: `core.toml`, `measure/variants.tcl`,
  `sim/lint.sh`, `app/tools/make_notice.py`, `app/data/NOTICE`, `app/tests/test_vendor.cc`, `rtl/patched/tv80.sv` + `.diff`, and
  `measure/lever/*` (deleted).
- A coder who starts in the same checkout lints against another package's half-done edits. Whoever commits a shared file first
  commits the other package's hunks with it, because `git add <file>` takes the whole file. "Never `git add -A`" does not prevent that.
- 9.3's list also misses:
  - **`app/data/NOTICE`**, generated. `test_vendor.cc:369` (S1.5) runs `make_notice.py --check`. It changes with every new patched
    copy (WP5), every changed first line (WP-R1's `msx_system.sv`) and every "replaced by" (WP-R1, WP-R3).
  - `app/tools/make_notice.py` (WP5 now; WP-R1, WP-R3).
  - `sim/lint.sh`: WP5 now (`rtl/patched/*.v`, `lint.sh:60,62`); WP-R1.
  - `PROVENANCE.md:17` and `LICENSING.md:18` ("14 changed copies").
  - `docs/specs/msx.md` (every package).
  - `app/desc.toml` (WP-R3 with F2).
  - **`app/lib/` as one link unit:** `ci/lint.sh:147` links every `lib/*.cc` into every app test. A library that names a `DRV_`
    register of a block WP3a has not landed yet turns every app test red. So do two libraries with the same non-static symbol.
  - Paths that have one owner each but are named nowhere: WP5's `rtl/patched/tv80.sv` and `measure/lever/` (lint step 6 turns a lever
    copy that no variant uses red, `lint.sh:179`); WP-R3's `measure/stub/keyboard.sv`, which must go with `msx2_wd_kbd` (`lint.sh:180`).
  - **WP6:** its bench takes `core.toml`'s list (`tb_machine.cpp:2`). WP-R1's end commit takes `memory_upload.sv` and `crc32.sv` out of
    that list. WP6 should therefore build with `MSX_UPSTREAM_LOADER` and the two files now. That is harmless before WP-R1, and then WP-R1
    need not touch `sim/machine/`.
- Also: 9.5, 9.2 and 9.3 exist only uncommitted in the main checkout. A coder's worktree cut from `main` would not have them.

### 1. The register map (B1)

Complete for what B needs now:
- CTRL b0/b1/b2;
- STATUS b0-b7, with b3 as F4 has it;
- VARIANT;
- KEY with its busy bit;
- STATUS_WORD with its commit (F1);
- the loader page: 4 KiB, write only, forwarded only under b2 on `cpu_clk`; the tables need about 750 bytes (`lay_t` 64 x 20, `ram_t`
  16 x 45, `lookup_SRAM` 4 x 43, `io_device` 96 x 31, `io_memory` 8 x 35, `slot_expander`, `msx_config`, `fw_block` 64);
- the reserved TAPE, RTC, MOUSE, DISK and NV ranges, and page 2;
- STATS with MSX_HZ.

The layer2 keeps its 247 ports: everything goes through `cw_*`, and VARIANT is a parameter. Missing: RAWKEY and the invalidate (F5).

For the later packages, capabilities of the SDK the plan does not weigh:
- **R4:** 4.5 refuses the base's `[sector_media]` because it has "at most 3 units; MSX needs 2 FDD + 3 NV". Under B the NV images are
  the app's (R2), and 2 FDD units fit `SEC_UNITS_MAX` 3 (`sectors.h:14`; the Amiga uses it). WP-R4a weighs it against its own `.DSK`
  service before coding. DISK 100-13F can hold its mailbox.
- **WP16:** it weighs the base's `[mouse]` sink (`counters` / `pot1351`, the USB mouse) and `[pad]` (USB pads) before it builds
  `ps2_mouse` input of its own.

Minor:
- `status[10]` and `status[21]` reset the machine directly (`msx_system.sv:190`). Under B both are held 0. 9.5 lists [10] under WP11
  without saying so.
- 2.1 puts `pause` and the LEDs "into STATUS". 9.5's STATUS has no such bit, and none is needed in scope.

### 2. `memory_upload`'s ports (B2)

- All 39 ports are accounted for. Each classification is right against its consumers:
  - `io_memory`: `kanji.sv`, `kanji12.sv`.
  - The firmware-switch gate: `memory_upload.sv:271-274`, `status[26]` (`msx_config.sv:97`).
  - `fw_switch`: the menumask only (`msx_system.sv:162`).
  - `main_RAM`/`main_ram`: panasonic's `is_ram` needs `main_ram_size != 0` (`panasonic.sv:76`), so tying them is upstream's
    behaviour outside turbo R.
  - `flash_area`, `lookup_SRAM`, `machine_id`, `rom_crc`, `upload_*`: `nvram` only.
  - `ddr3_*`: the DDR3 mux only (`msx_system.sv:330-333`).
  - `upload`: `system_memory`'s ch1 mux and its yield (`:61-64,82-88`).
  - `error`, `done`, `cart_report`: `info` and `cfg_report` only.
- The lookups are read asynchronously, two levels: `lay_slots`, then `ram_slots` (`:262-264`).
- One nit: `active_block.external` is tied 0, as upstream does (`:275`; nothing reads it).
- `nvram` is inert as written:
  - `hold = load_sram || st == S_WAIT_ACK || ...` (`nvram.sv:256`) stays 0 in `S_IDLE`;
  - `can_save` needs `valid`, so `flush`, `nv_dirty` and every save stay 0;
  - `flash_area` tied 0 gives no `fl_hit`.
- **The reset contract is sufficient for the machine to start like MiSTer's:**
  - b2 gives `reset`, `hard_reset` and `sram_init` together (`msx_system.sv:187-192`), held longer than upstream's whole upload holds
    them;
  - b0 then holds `reset`/`hard_reset` as `STATE_RESET` and `nvram`'s hold do (`memory_upload.sv:413-419,477-481`);
  - b0 alone keeps the SRAMs, as `status[0]` does.
  - The one gap is F4.

### 3. I1-I7

| | Resolved? |
|---|---|
| I1 | Yes: the bench runs per package with the defines, compares outputs, has every case and the controls; the reset contract is in WP6 |
| I2 | Yes (`MSX_UPSTREAM_LOADER`; R1 in `rtl` at WP-R1's end); WP6's file list: F6 |
| I3 | Yes. `ack_f` registers `halt_f` one `msx_free` edge after the gate term has seen it, so no `msx_clk` edge follows b1 without a hold; `!locked_c` answers without a lock; `l2.sh` has the check and its control |
| I4 | Yes, except the commit's crossing (F1) |
| I5 | Yes in the gate (`dev_win` reserved); the load order in 4.5: F4 |
| I6 | Yes (`build.tcl:143` confirmed; WP5, WP-R1, WP-R3 and WP-M1 keep `variants.tcl` in step) |
| I7 | Yes (`32'h3258534D` = "MSX2" byte 0 first; `run.cc:859-868`; `build.tcl` gating; documents; variant table) |

### 4. Path boundaries

The own paths are disjoint. Four coders plus WP6 collide anyway, through the one checkout and the files of F6. **The smallest rule:**
1. Before any worktree is cut, commit `msx-architecture.md` and this review to `main`.
2. WP3a, WP-R1 and WP-R3 each work in a git worktree of their own, cut from `main`. WP5 and WP6 stay in the main checkout.
3. A shared file changes only in the package's end commit: 9.3's list plus the files of F6.
4. End commits land on `main` one at a time. The orchestrator holds the turn. For each one:
   - rebase it on `main`;
   - run `make_notice.py` again;
   - get `sim/lint.sh` and `ci/lint.sh core:msx` green on the rebased tree;
   - commit only its own paths and the shared files it names.
5. WP-R1 and WP-R3 land after WP3a (`msx_top.sv`, and the `DRV_` names their libraries use). WP5 may land at any time.

### 5. The two questions of section 8

- **Q-USB: wrong (F2).** Its premise, "today a core only sees the C64 keyboard's 64 keys", is false since T141. Its key list is also
  loose: STOP and GRAPH have C64 twins (RUN/STOP, C=), and the C64 has four function keys. Drop the question; there is nothing to ask.
- **Q-P14: right in substance.** Two corrections:
  - "~0.7k LUT of margin" is against the 87 % ceiling and with N6. Against the 80 % line MSX2/2+ is 1.7k over at the middle (6.1).
  - The keyboard sentence needs F2's wording.
- **Spot check of section 12 and the risks**, for capabilities declared missing that exist:
  - **`NO_C64VIDEO` is already in this fork:** `blocks/host/hdmi_out.v:168-185,253-262` leaves out `vic_scaler` and `c64_text`.
    `core.toml` `defs` reaches the whole design (`build_core.tcl:38-41`). So option F (~0.3k LUT, 1 tile, 6.5.4) is a `defs` value, not
    a request to MultiCore; it can be measured as a fourth host-switch pass. Section 12's entry goes.
  - Still true: the core-example requests (`ci/bits.py:36` `REPORTS` has no hierarchical report; no `[[variant]]` and no `notices` in
    `tools/` or `ci/`) and the core switch (nothing in `api.md`). MultiCore's own precedent agrees: A500 and A1200 are two cores,
    `cores/amiga` and `cores/amiga1200`, on one gateware ID (`id_shared`, `[id_feature]`). VARIANT at 0A5 is the register an
    `[id_feature]` would read, should WP-V prefer one ID.
  - Risk 6 closes (F2). Risk 3 and 4.5's refusal of `[sector_media]`: point 1.
