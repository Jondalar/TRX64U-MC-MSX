# Review of WP1 "Vendor and provenance" (P1)

**Reviewer:** Opus, 2026-12-17. **Reviewed:** commits `30951c4` and `05e3883` on `main` (both pushed; CI run 50167231736 green, its
`Lint (core:msx)` log shows `test_vendor: green`). Plan: `docs/specs/msx-architecture.md` 1.1-1.5 and the WP1 row of 9; spec
`docs/specs/msx.md` Q1, Q3, Q6, S1.

**Evidence of my own** (nothing of the fork's tools used for the fidelity check):
- MSX_MiSTer fetched by SHA into a new directory (`git fetch --depth 1 ... 0aac8a51d36db9fb8ea3cf8cafa68131946982bb`; commit object: tree
  `6ea953c7`, "Merge branch 'SRAMR800'"). Only read; nothing of it run.
- C-BIOS release asset `cbios-0.34.zip` (GitHub release v0.34, sha256 `82aa220e218e497ede1eaef2cfc4deb4050f9fd7ddb854fa6028ce0b407d0f17`).
- openMSX `master` at `20a202b5` (README, doc/GPL.txt, meson.build, metainfo, VDP sources); MSX-old_MiSTer `2b093a7f` (ps2mouse.v, MSX.sv);
  the VHDL vdp18 originals in MiSTer-devel/TI-99_4A_MiSTer `rtl/vdp18/`.

**Working tree during the review:** a parallel agent changed files that are not part of WP1's commits (`createDev.py` added with
`MANIFEST.sha256`, `NOTICE`, `make_notice.py`, `vendor_msx_mister.py` edited; WP8 files `mkmachines.py`, `msxpack.cc`, ... untracked). This
review covers the two commits only (`git archive HEAD`, `git ls-tree HEAD`); see I3 for the `createDev.py` change.

**Verdict:** the vendored content is right: byte for byte, the right selection, the right ROMs, the licence classes as stated. What CI runs
does not prove S1 (B1). Accept WP1 after B1 and I2-I4; I1 and I5 must be settled before WP3a (the first bitstream with the VDP inside).

---

## Blocking

### B1. S1 in CI does not prove "the vendored tree equals the upstream commit"

`app/tests/test_vendor.cc` (the only part of S1 that `ci/lint.sh core:msx` runs, `ci/lint.sh:136-148`) compares the trees with
`app/data/MANIFEST.sha256`, a file of the same commit. The manifest is not tied to upstream by anything CI checks: the commit id on its
line 1 is only compared with the constant `COMMIT` (`test_vendor.cc:29,130`). `vendor_msx_mister.py verify --clone` is the real check, but
it needs a clone and is not in lint; `test_vendor_msx_mister.py` is not in lint either, and its own case T8a (`:89`) states the hole.

Shown on a copy of the committed tree (`git archive HEAD cores/msx`), `test_vendor.cc` built with `c++ -std=gnu++17` as lint does:
1. one byte of `rtl/peripheral/VIDEO/VDP/vdp.sv` flipped and its manifest row rewritten: **green**;
2. a line appended to `rtl/msx.sv`, manifest row rewritten: **green**;
3. a new file `vendor/msx_mister/rtl/extra/evil.sv` added with a manifest row: **green**.

The byte-flip control of S1.5 is red only because it leaves the manifest alone. S1 as written in `msx.md` 4 ("the vendored tree equals the
upstream commit ... one changed vendored byte turns it red") is therefore not proven by lint, and the progress note "S1 ... green in
`ci/lint.sh core:msx`" claims more than lint checks.

**Fix (fork paths only, offline, no network in lint):** anchor the files to the upstream commit id through git's own objects.
- `vendor_msx_mister.py sync` also writes `cores/msx/app/data/upstream-0aac8a5.objects` (outside the key): the raw commit object
  (274 bytes) and the raw tree objects of every directory on a vendored path (69 trees, 25,994 bytes), each as
  `<kind> <size> <dir>\n<bytes>`, taken with `git cat-file` from the clone. `verify --clone` compares the file with the clone.
- `test_vendor.cc` adds SHA-1 (about 40 lines) and checks: SHA-1(`"commit 274\0"` + object) equals the compiled-in
  `0aac8a51d36db9fb8ea3cf8cafa68131946982bb`; every stored tree hashes to the id its parent tree names (the root to the commit's `tree`
  line); every manifest row's git blob id, SHA-1(`"blob <n>\0"` + bytes), equals the entry of its upstream path in its tree; no row
  without an entry.
- Pin the selection in the test as well (row count 452 and the SHA-256 of the sorted path list): otherwise deleting a file together with
  its manifest row stays green.
- Control: the T8 case (byte flipped and manifest rewritten) moves into `test_vendor.cc` and must be red.

To pass after a change, one would need a SHA-1 second preimage of upstream's commit, or a change of the commit constant in the test, which
is visible. Prototype of the check (scratch, not in the repository): `/private/tmp/claude-501/s/735930973863/scratchpad/rv_wp1_tools/prove.py`
with `export_trees.py`. On the committed tree it reports "green: 452 files equal commit 0aac8a51". On the tampered copy it reports RED for
`msx.sv`, `vdp.sv` and `evil.sv`.

Rejected as too weak: a SHA-256 of `MANIFEST.sha256` compiled into the test. It ties the manifest to the test, not to upstream.

---

## Important

### I1. "A combination under GPL-3.0" is not true while the ESE parts are in the same bitstream

`LICENSING.md` ("The MSX core is a combination under the GNU General Public License version 3", and design 1.4 asks for exactly that
wording). A bitstream is one synthesized work. GPL-3.0 §5(c) requires the whole of it under the GPL. §10 forbids further restrictions.
§12 says that if a work cannot be conveyed so as to meet the GPL and another obligation at once, it may not be conveyed at all. The ESE
terms forbid sale and commercial use. So the GPL-only parts in the same bitstream conflict with the ESE parts: Molekula's 85 files,
TC8566AF/modem, jt49 (Jose Tejada), `ddram.sv` (Sorgelig). The file's own last paragraph ("not reconciled") admits this, but its first
sentence contradicts it.

This conflict is real, and it is upstream's own: every MSX_MiSTer release combines the same parts. Molekula, who holds most of the GPL
code here, does it himself. Q1 was answered without the conflict being named: the question spoke only of "no sale, no commercial use".

**Fix:** reword `LICENSING.md` (and design 1.4) to say plainly that the bitstream combines GPL code with ESE code under a non-commercial
clause, that GPL-3.0 §12 does not allow that without the GPL holders' consent, and that MSX_MiSTer ships the same combination. Put the
point to Alex before WP3a, beside decision 2. The options, one line each:
- ship as upstream does, with the risk named;
- ask the third-party GPL holders (jt49, `ddram.sv`, the PC88/X68000 FDC authors) for an exception (an outward step: Alex's OK);
- replace parts (Q1's alternative V9938 has no V9958).

### I2. `vdp_access_slots.sv`: the reasoning in NOTICE, LICENSING and PROVENANCE is wrong in two ways

What openMSX says, read from its tree (`20a202b5`):
- `README:20-22`: files without their own notice are under "the GNU Public License (GPL)", copy in `GPL.txt`.
- `doc/GPL.txt:2`: the GPL is version 2.
- The project declares itself `GPL-2.0-only`: `meson.build:3`, `build/freedesktop/org.openmsx.openMSX.metainfo.xml:6`, and
  `src/imgui/ImGuiHelp.cc:92` ("license: GPL2").
- `VDPAccessSlots.cc`, `VDPCmdEngine.cc` and `VDP.cc` carry no notice of their own. The NOTICE's "does not say 'or later'" understates
  this: openMSX is GPL-2.0-only by its own metadata.

Where the reasoning goes wrong:
1. *Which combination would break.* A GPL-2.0-only file cannot be combined with any GPL-3 code. That is all 85 GPL-3.0-or-later files of
   Molekula, jt49 and `ddram.sv`, not only "the GPL-3.0-only floppy files" (NOTICE:46-47). Leaving out the floppy would cure nothing.
2. *Why only this file.* 44 of Molekula's SPDX GPL-3.0-or-later files cite openMSX, many as their model: "As openMSX src/MSXS1985.cc" (`s1985.sv:19`),
   `kanji.sv:19`, `matsushita.sv:19`, `panasonic.sv:19`, `halnote.sv:19`, `tcx200x.sv:18`, and others. All of them carry SPDX
   GPL-3.0-or-later. `vdp_access_slots.sv` differs only by having no header.
   - Upstream history: its author is Molekula (commits `2e648963`, `91299361`).
   - Its five slot tables are generated by upstream's `rtl/peripheral/VIDEO/VDP/gen_access_slots.py` from the lists in
     `VDPAccessSlots.cc`. Those lists are measurements of a real V9938 (`VDPAccessSlots.cc:17` "measured on real V9938").
   - The rest is Molekula's own arbiter and token design (`vdp_access_slots.sv:14-18`).

**Verdict:** no incompatibility is shown. Measured slot positions are facts. A model re-implemented in HDL is not shown to copy openMSX's
expression. The file is Molekula's, under the repository's GPL-3.0 like his other files. Asking upstream for a header is still good, but
it does not block the combination.

**Fix:** rewrite the paragraph in NOTICE (`:44-48`), the LICENSING row and the PROVENANCE row. Drop "may be GPL-2.0-only ... floppy", give
the author and the openMSX facts, and keep "header asked of upstream" as an open item.

### I3. `createDev.py` is needed and not vendored (design 1.1 gap)

S5 (design `msx-architecture.md:361-363`) wants "both firmware packs (EN, JP)" byte for byte against the vendored reference. Upstream
builds those packs with `tools/CreateMSXpack/createDev.py`, not `createComp.py` (upstream `tools/CreateMSXpack/README.md:16`, `:389`).
The design's "marks a missing firmware as `createComp.py` does" (`:360`) names the wrong tool. 1.1 omits `createDev.py`, and WP1 followed
1.1.

The uncommitted change seen in the working tree adds it. When that change is committed, it must also update:
- 1.1 and 4.1 of the design;
- the counts in `PROVENANCE.md` (452 files, 266 in the CreateMSXpack row) and in the `msx.md` progress note (452/290);
- the manifest;
- a `verify --clone` run, and with B1, the objects file (`createDev.py` sits in an already-anchored tree).

### I4. The other two sentences of S1 are not in lint

- "`NOTICE`, `PROVENANCE.md` and `LICENSING.md` name every module and licence": `make_notice.py --check` exists, but lint does not run it.
  It also compares only the generated text, not coverage: a new vendored file in a later bump would get no licence line and stay green.
  **Fix:** `make_notice.py` gets a coverage check (every manifest row of `vendor/` in exactly one licence group, by path list or glob,
  else red). `test_vendor.cc` runs `python3 -I cores/msx/app/tools/make_notice.py --check` through `std::system` and fails on a non-zero
  status (lint runs from the repository root and has `python3`). This stays inside the fork's paths.
- "No ROM file is in the tree": the ROM rule walks only `vendor/msx_mister/` and `app/data/msx_mister/` (`test_vendor.cc:88`). A `.rom`
  anywhere else in `cores/msx/` passes. **Fix:** walk all of `cores/msx/` for the ROM names (today the repository holds none besides the
  19 C-BIOS files; checked with `git ls-files`).

### I5. ESE-NOTICE: the terms are exact, the copyright notices are not reproduced

Condition 2 of both ESE texts asks for "the above copyright notice" with a binary. Section A gives "Kunihiko Ohnaka's ESE-VDP (Copyright
(C) 2000-2006; ...)" but not the notices as the files state them:
- "Copyright (C) 2000-2006 Kunihiko Ohnaka / All rights reserved." in `vdp.sv`, `_colordec`, `_command`, `_hvcounter`, `_interrupt`,
  `_package`, `_register` and `_ssg`;
- "Copyright (C) 2006 ..." in `_graphic123m`, `_graphic4567`, `_ntsc_pal`, `_spinforam` and `_text12`;
- "Copyright (C) 2004-2006 ..." in `_sprite`.

**Fix:** reproduce these lines verbatim, cut from the files by `make_notice.py` as the terms already are. Needed before WP3a.

---

## Minor

- **M1 `ps2mouse.sv`:** it is a modified copy of Sorgelig's `ps2mouse.v` (same states, signals and widths; read side by side).
  MSX-old_MiSTer's `MSX.sv:1-19` (Sorgelig, the same project) is GPL-2.0-or-later. Read the file as GPL-2.0-or-later, which combines
  under GPL-3.0. NOTICE `:41-43` should say that instead of "Open". No incompatibility.
- **M2 VDP18:** the reading "part of Laeuger's core" is confirmed by the VHDL originals. `vdp18_clk_gen.vhd` (v1.8) carries the full
  text; `vdp18_pack-p.vhd` (v1.14) and `vdp18_col_pack-p.vhd` (v1.3) carry only the copyright line, so the SV conversion dropped the
  text. Cite this in NOTICE `:38-39` ("the files do not say it" becomes "their originals do"). PROVENANCE's VDP18 row "3 have none"
  should read "2 none, 1 copyright line only".
- **M3 jt8255 MIT "added by us":** acceptable. The file licenses under "the MIT License" by name and points to mit-license.org, and the
  block is labelled as ours. But "Copyright (c) Jose Tejada Gomez" (NOTICE:186) is a line the file does not contain. Mark it as ours, or
  leave it out, since the file's "Author:" line is quoted just above it.
- **M4** ESE-NOTICE lines 29, 36, 46, 49, 52 and 62 are bare `//`: blank comment lines of the source left in by the cut.
- **M5** NOTICE "Files without a licence text" leaves out `kbd.mif` and `kbd_pc.mif`: generated by Molekula's CreateKeyMap (positional
  map and PC layout table, no ROM content; checked against upstream `tools/CreateKeyMap/README.md`). It also leaves out `jt49.yaml`.
- **M6** PROVENANCE's C-BIOS row: "version from the ROMs' own text" can become "byte-identical to `roms/` of the release asset
  `cbios-0.34.zip`", with its sha256 (above).
- **M7** `test_vendor.cc:8` says the control puts "one ROM named in the list". The controls add unlisted files; none adds a ROM row to
  the manifest. Fix the comment or add that control.
- **M8** Design notes for WP2:
  - 1.2 does not list `msx/devices/opl4.sv`. It is correctly left out, because it defines the stubbed `dev_opl4` (`opl4.sv:23`).
  - 1.3 names `dpram_dif`, which nothing in the vendored tree instantiates.
  - 1.5's `.mem` regeneration and `.diff` checks are still to be added to `test_vendor.cc`. Note them in `msx.md` so they are not lost.
- **M9** Where no host C++ compiler exists, lint prints a line and skips S1 while staying green (`ci/lint.sh:138`). This does not matter
  on GitHub, but a local run of `ci/lint.sh` can look green without S1 having run.

---

## What holds

- **Fidelity.** All 452 committed blobs (`git ls-tree -r HEAD` of both trees) have the same git blob id as upstream at the same path. All
  are mode 100644, as upstream. The working copies match as well (`git hash-object --no-filters`). No vendored file has CR bytes.
- **Selection.** I derived the list from my own reading of 1.1/1.2 against upstream's `ls-tree`: 162 RTL and 290 data files. It equals
  the fork's exactly, with nothing extra and nothing missing.
  - Excluding `devices/opl4.sv` is correct (it defines `dev_opl4`, which is stubbed).
  - A module scan of the vendored RTL finds exactly the 15 stubs of 1.3 plus `spram`/`dpram` (for `msx_ram.sv`) as its only undefined
    modules. There is no `` `include ``, and `.mif` is used only through `spram`'s `mem_init_file` (`keyboard.sv:73,82`).
- **Left out:**
  - the MiSTer framework: `sys/`, `MSX.sv`, Quartus files, pll, `sdram.sv`, `bram.vhd`, led_overlay, midi_port, spi_divmmc;
  - every `*.qip` and test bench;
  - jt51, opl4, and the OPM, YM2148, MIDI, OCM, S1990, turbo R and systimer devices;
  - the 6 stubbed mappers and `tv80n.sv`;
  - the non-C-BIOS binaries: `ROM/ocm/`, `ROM/kbd_svg8240.bin`, `CreateKeyMap/**/*.bin`, `releases/*.rbf`, the test `.rom`/`.dsk`, and
    the prebuilt `MSX/C-BIOS/*.msx` packs.
  - The XMLs carry only `kbd_layout`/`kbd_chars` as long text (keyboard tables, no ROM bytes).
- **No ROM elsewhere, no secrets.** The repository holds no ROM-like file besides the 19 C-BIOS ROMs, and the two commits contain no
  secrets. `vampier.db` is 8,151 records of 8 bytes, CRC and mapper (`createDB.py:237`), with no text in it.
- **C-BIOS (Q3).** All 19 ROMs have the same SHA-256 as `roms/` of the official 0.34 release. `CBIOS-LICENSE` is identical to the licence
  block of `doc/cbios.txt` at tag v0.34. The tag points to `dc19880`, and that file's blob `ec5ee497` is the release's file.
- **ESE terms (Q1)** are quoted exactly. Section A matches the 14 VDP files, whose terms are identical; section B matches the 3 English
  files, also identical. Both were checked by diff against the headers.
- **Licence table.** Every class the author gives is confirmed by the headers: Molekula 85 SPDX GPL-3.0-or-later; TC8566AF and modem 12
  SPDX GPL-3.0-only (`sftfrac.sv:3-5` port of GPL-2.0-or-later code); `tape.sv` GPL-2.0-or-later; `ddram.sv` and jt49 GPL-3.0-or-later;
  `jt8255.v` MIT by name; `tv80*` Wallner's T80 licence (KdL/OCM changes under the same header); VDP18 Laeuger 8 + 3; IKAOPLL BSD-2;
  17 ESE; 4 header-less files plus 2 `.mif` = 162. The T80, Laeuger and IKAOPLL texts in NOTICE are cut from the files
  (`make_notice.py --check` passes).
- **Two trees.** `05e3883` touches only `app/**`, docs and root `.md` files, so no key moves. `30951c4` moves the key through `vendor/`
  only, as 1.1 intends (`ci/keys.py:38-41`). All data, notices and tools are outside the key.
- **vampier.db (Q6)** is shipped as decided, and its missing licence is stated in NOTICE and PROVENANCE.

---

## Fix check (2026-12-17)

**Checked:** commits `09dfdd2` and `638dc73` (on top of `05e3883`). A later WP8 commit, `c09115a`, does not touch the S1 test.

**Verdict: WP1 accepted.** B1 and I2-I5 are fixed. I1 now states the question and decides nothing.

- **B1 fixed.**
  - `app/data/upstream-0aac8a5.objects` holds 70 objects: the commit object and 69 trees. Every one is byte-identical to the object of
    the same name in my own clone.
  - `test_vendor.cc` checks:
    - SHA-1 of the commit object against `COMMIT`;
    - every stored tree against the id its parent names, and the root against the commit's `tree` line (`:191-233`);
    - every manifest row's git blob id against its upstream entry;
    - the file set pinned (`ROWS` 453, `PATHS_SHA256`).
  - I built the test from `638dc73` as lint does and ran it on copies of the committed tree:
    - the committed tree is **green**;
    - my three tamper cases are each **RED**: (1) a byte of `vdp.sv` flipped with its manifest row rewritten ("differs from the upstream
      blob"); (2) a line appended to `msx.sv` with its row rewritten (same, plus the coverage check); (3) `rtl/extra/evil.sv` added with a
      row ("the set of files is not the pinned one", "upstream tree not stored").
  - The test's own controls include a removed file with its row, and a commit-object byte.
  - The test is unchanged at `HEAD` (`c09115a`), and it is green there.
- **I3 fixed.** `createDev.py` has blob `8eda6f1c`, which is upstream's at `tools/CreateMSXpack/createDev.py`. It is row 453 of the
  manifest, so it is in the chain. All 453 committed blobs equal upstream.
- **I4 fixed.**
  - `test_vendor.cc:276` runs `python3 -I cores/msx/app/tools/make_notice.py --check`.
  - `make_notice.py` `coverage()` turns red when a vendored RTL file falls in no licence group and has no SPDX GPL-3.0-or-later header.
    Tamper case 2 hit it.
  - The ROM rule walks all of `cores/msx/` (`:132-133`, with controls).
- **I2 fixed.** NOTICE, LICENSING and PROVENANCE now say: Molekula's file; slot tables generated from openMSX's measured cycle lists; the
  logic his own; openMSX GPL-2.0-only; 44 of his GPL-3.0-or-later files cite openMSX; read as GPL-3.0-or-later; header question open,
  combination unaffected.
- **I5 fixed.** ESE-NOTICE reproduces the three Ohnaka copyright notices and the files that carry each; `make_notice.py:104-109` cuts them
  from the files. The `//` artifacts are gone.
- **I1:** LICENSING and NOTICE now state the ESE/GPL-3.0 §10/§12 conflict as an "open question with the owner", and that it is "not decided
  here". The old "combination under GPL-3.0" sentence is gone. No decision is taken.
- **Minor, also fixed:** M1 (`ps2mouse.sv` read as GPL-2.0-or-later), M2 (VDP18 originals), M3 (jt8255 copyright line), M5 (`.mif`,
  `jt49.yaml`).
- **Left, minor (doc consistency):**
  - design `msx-architecture.md` 1.1 (`:34`) still does not name `createDev.py`; 4.1 was corrected by WP8;
  - 1.4 (`:92`) still says "GPL-3.0 combination";
  - the CI run for `638dc73` was still in progress at the time of this check (my local run is green).
