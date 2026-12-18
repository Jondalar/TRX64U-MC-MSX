# m1-msx2: WP-V and the generator part of WP-F2 (coder G), branch `m1-msx2`

## Done
`cores/msx/app/tools/make_variant.py` (generator, `--write | --check | --out DIR | --rtl | --defs | --table`, `python3 -I`, stdlib only) and
`cores/msx/app/tools/test_make_variant.py` (34 checks, all green, pure Python, no Verilator). No `cores/msx2/` tree is committed (integrator
regenerates at integration, then commits it on `main`, outside `[fork] cores`).

**Driven by `cores/msx/core.toml`, not by a file list.** The generator takes the master's `rtl` list as it stands, then applies the table
`VARIANTS["msx2"]` (the only place that names an MSX2 difference):
1. `rtl/stub/msx1/*` entries (MSX1's idle stubs) go; each stub's module comes back as the real file (`rtl/patched/` first, then `vendor/`);
2. the real `dev_tms` (`vendor/.../devices/tms.sv`) goes, `rtl/stub/msx2/*.sv` come in (must define `dev_tms`);
3. `rtl/own/msx_tcface.sv` is added and pinned (refused if the file is not there: `msx2` cannot build without it);
4. closure: the layer2 and `msx_top` are roots; what they reach by instantiation, import or interface use (with the `ifdef` branches the
   variant's `defs` leave out cut away) is the list. A module used and defined in no entry is added from the master's files; an entry nothing
   reaches is dropped (today: the whole `VIDEO/VDP18/*` chain with the TMS gone). Every addition and drop is printed on stderr.
   T1 proves the parser on the real tree: the master's current list == the set it reaches, nothing missing. T3 proves the result does not
   depend on whether the master is trimmed: from an MSX1-shaped master (stubs in, devices and VDP chain out) the same msx2 list comes out.
Other outputs: `core.toml` (id/name/short, no `template`, `defs` = master's - `MSX_V_NO_TC` + `MSX_V_OPLL1`), `layer2_msx2.v`, the `*.xdc`,
`build.tcl`, `rtl/gen/*`, `app/lib/*`, `app/*.toml` (new identity), the licence texts of `app/data/`, `logo/icon.rgb565`.
Not generated: `measure/`, `sim/`, `app/tools`, `app/tests`, vendored-tree test. `../cores/msx/` in RTL (`msx_ram.sv` reads `rtl/gen/kbd.mem` by that
path: without the rewrite msx2 would read msx's file) and `cores/msx/` in `build.tcl`/xdc/tomls become `cores/msx2/`.
Checked by hand on a fixture: `verilator --lint-only` over the generated msx2 list, top `msx_top`, `-DMSX_V_OPLL1 -DMSX_V_MEASURE`: clean;
`tools/layer2_ports.py check msx2`: 247 ports; `trx64cfg.core("msx2")` reads.

## Identity: a separate ID, not `id_shared`
Core id `msx2`, name "MSX2", `short` `MSX2`, ID register `MSX2` = `32'h3258534D`, VARIANT 2, `desc.toml` folder `msx2`, store "MSX2 Settings",
`sdk.toml [app] name` `msx2` (library `msx` and `hooks = "msx"` stay: one source for both). Why not `id_shared` + `[id_feature]`:
`id_shared` exists for two descriptors in ONE app table with one gateware ID (`.sdk/trx64-sdk-0.6.6/menusim/coreapp/src/desc.h:330-334`:
"Since T213.3 the A1200 has its own app, so no shipped table has two"); MultiCore's `cores/amiga` and `cores/amiga1200` carry
`id_shared = true` + `[id_feature]` (`desc.toml:23,374`; `:19,371`) only from that history. Here each core is its own app and its own `.cor`:
nothing is shared, and a separate ID makes the base refuse a wrong pairing (app MSX2 on the MSX1 bitstream) at the ID block, before any
register read. `layer2_msx2` differs from `layer2_msx` anyway (module name, VARIANT), the key differs anyway.

## For the integrator (your files)
- `app/tests/test_vendor.cc`, after the `make_notice.py --check` line (S1.5), once `cores/msx2/` is committed:
  `CHECK(system("python3 -I cores/msx/app/tools/make_variant.py --check") == 0);` and optionally
  `CHECK(system("python3 -I cores/msx/app/tools/test_make_variant.py") == 0);`. Regenerate: `python3 -I cores/msx/app/tools/make_variant.py --write`.
  `--check` fails on: a changed byte, a missing file, a file the generator does not make, the master moved and the copy not, no folder.
- **What the generator needs from you**: `rtl/stub/msx2/dev_tms.sv` (module `dev_tms`; `measure/stub/dev_tms.sv` is the pattern) and, from
  coder R4b, `rtl/own/msx_tcface.sv`. Until both exist `--write` stops with a message naming the file. If `msx_top` (or `devices.sv`) instantiates
  `msx_tcface` under `N_TC8566AF`, MSX1 (`MSX_V_NO_TC`) needs the module defined too (a gated-off generate still names it): give `msx` the file
  or an idle stub in `rtl/stub/msx1/` (the generator then sends the stub away and keeps the real file). `rtl/stub/msx1/*` stubs each need a real
  module behind them in `rtl/` or `vendor/` (else the generator refuses). MSX1's idle stubs that stay in `msx` must not be named like a file in `rtl/stub/msx2/`.
- `core.toml` of `msx`: if `defs` becomes `MSX_V_OPLL1 MSX_V_NO_TC` for MSX1, msx2's is derived (`MSX_V_NO_TC` out, `MSX_V_OPLL1` kept). `MSX_V_MEASURE`
  leaves msx2 with msx (it is the master's token).
- `build.tcl` (copied as is into msx2): the unconditional OOC `full` (line 99-129), the variant loop (`source $msx_cdir/measure/variants.tcl`, :136) and the
  three host-switch passes (:185 on) must run only `if {[file exists $msx_cdir/measure/variants.tcl]}`; msx2 has no `measure/`. Its failure
  text names `cores/msx2/build.tcl` after the rewrite.
- `sim/lint.sh` and `sim/machine/` read the variant by `python3 -I cores/msx/app/tools/make_variant.py --rtl` (the list, one entry per line,
  relative to `cores/msx/` except that `rtl/stub/msx2/*` and restored files exist there too), `--defs` (for `-D`), or elaborate a tree made by
  `--out DIR`. `--rtl` needs no `cores/msx2/`; lint steps 1 to 5 apply to msx2 with the list from `--rtl` and `-DMSX_V_OPLL1`.
- `layer2_msx.v` lines 13-14, 278: the comments say "ID MSXC ... the generator of core msx2 writes ID MSX2 and VARIANT 2 here" and
  "1 MSX1 (this core)". The copy carries a banner line saying its comments describe cores/msx; the code lines (`.ID(...)`, `VARIANT`) are the
  generated ones. Optional: make the comments variant-neutral. The generator needs the shapes `localparam [7:0] VARIANT = 8'dN;` and
  `.ID(32'h4358534D)` ... `// ID "MSXC"` on the `msx_regs` line, and stops with a message if they change.
- `trx64.toml`: `cores = ["msx", "msx2"]` on `m1`, on `main` with WP-F2's green flat build (risk 15). Then `python3 -I tools/trx64cfg.py check`.
- README / BUILD: name both cores, the folder `cores/msx2/` as generated (do not edit, `make_variant.py --write`), `fork.md` "A second core".
- PROVENANCE: one row: `cores/msx2/**` | generated | `cores/msx/` (and through it MSX_MiSTer, GPL-3.0) | GPL-3.0, files are copies of `cores/msx/` or the generator's
  text; `cores/msx/app/tools/make_variant.py`, `test_make_variant.py` | | this repository | GPL-3.0.
- NOTICE (`app/data/NOTICE`, your `make_notice.py`): the generator copies `app/data/NOTICE`, `*-NOTICE`, `*-LICENSE` and `msx_mister/LICENSE` of `cores/msx`
  into msx2. The text names the files of msx's bitstream; msx2's set differs (V99 chain, no TMS). Whether `make_notice.py` writes a second NOTICE is yours.

## Open points (Alex's)
- The icon: `logo/icon.rgb565` is copied (the colour bars of msx); a distinct tile for MSX2 is a design choice.
- Menu name "MSX2" (as the spec fixes it) while the bitstream is MSX2 and MSX2+: say so in the title ("MSX2/2+") or keep.
