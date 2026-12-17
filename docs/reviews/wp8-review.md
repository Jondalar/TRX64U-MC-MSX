# WP8 review: machine table and pack writer (P5)

Reviewer, 2026-12-18. Reviewed `c09115a`. The code is unchanged at `992e826`, because the later commits touch only docs. Every point below
was read in the code or run on a copy (`git archive`, `git clone` into the scratchpad). The vendored `createComp.py`, `createDev.py` and
`tools.py` were read before they ran. They ran with `python3 -I`, with the cwd outside the vendored tree and no network.

## Verdict

**Not accepted as is. Accept after B1, I1, I2, I5 and the text fixes (I3 text, I4 comment, M1, M2, M4, the 1 MiB figure).** The rest of I3,
I4 and I6 is for WP9/WP11 and the owner. It does not hold WP8.

## Blocking

**B1 A ROM that goes away while the pack streams gives a short pack and no error.**
- In the streaming pass (`dry` false), the first lookup of a ROM is handled as in the measuring pass. When it fails, the writer calls
  `note_missing`, skips the record and goes on:
  - `msxpack.cc:157-161` (OP_ROM)
  - `:184-195` (OP_LIST)
  - `:214-218` (OP_DEVROM; `if (!w->dry && w->sub)` catches only the second lookup)
- `writer_read` (`:500-545`) never compares what it gave with `total`.
- Shown on HB-10 with the s0 stand-ins:
  - `writer_machine` gives PACK_OK, size 34,408.
  - The BIOS is hidden before `writer_read`.
  - Result: 1,632 bytes streamed, `writer_error` null.
- The app streams in steps, between other work (`msxpack.h:9`). Two things can happen in between: a stick is pulled, or "Scan ROM folder" (4.4)
  rewrites `.sha1index`. memory_upload then gets a pack without its BIOS, with stale staging bytes behind it.
- Fix:
  - In the streaming pass, every failed lookup is `fail()`.
  - At the end of the stream, `fail()` when the bytes given differ from `total`. This also catches a file whose size changed between the passes.
  - Add an S5 control: hide a ROM after open, then expect `writer_error` set and fewer bytes.

## Important

**I1 The scope rule of Q2 is applied to the writer side and to the oracle by one function, and nothing checks that function.**
- `msxoracle.strip_devices_out` (`msxoracle.py:97-103`) feeds both the table (`mkmachines.py:276`) and the oracle (`s5_oracle.py:134`).
  S5 compares the writer with createComp run on the *stripped* XML, so a wrong strip cannot show up.
- Shown on copies, with the table regenerated as a real change would do:
  - A strip that also removes the block's `mapper`/`memory` (the SFG ROM): S5 green (917 compared).
  - `DEVICES_OUT` plus `"PPI"`, so all 252 machines lose their PPI: S5 green.
- The strip is right today. My check runs createComp on the vendored XML and on the stripped XML, with the same s0 stand-ins:
  - 243 packs are identical.
  - The 9 others differ only by removed records, as a subsequence:
    - the 8 Yamahas: `BLOCK_DEVICE OPM` and `BLOCK_DEVICE YM2148` at `c3`/`f3`;
    - CIEL: `CONF_DEVICE CIEL_TURBO`, port B6.
  - The firmware side holds too: the IDs of `FIRMWARE_OUT` (3, 13, 14, 37) point at the empty configuration, and the other 41 have one.
- Fix:
  - Add S5.6 to `test_pack`: for each machine, run the oracle on the vendored XML and on the stripped XML. Exactly the 9 named machines may
    differ, and each only by DEVICE records of `DEVICES_OUT`.
  - Pin the lists to msx.md Q2. The 4 out ids are pinned already (`test_pack.cc:216`). Add the 9 affected ids and the 4 out firmware IDs.

**I2 A ROM file shorter than skip + size gives a pack whose ROM record promises more bytes than follow.**
- The block count of the record comes from the definition's `size` (`msxpack.cc:163`). The data comes from what the file holds (`:101-102`).
- memory_upload copies `{conf[4],conf[3]}` x 16 KiB (`memory_upload.sv:719`), so it reads the next records as ROM bytes.
- Shown on the CIEL Expert-Turbo, its ROM offered at 0xA000 bytes (the definition needs 0x8000 + 32 KiB):
  - The first ROM record is `00 01 01 02`: 2 blocks.
  - Only 16 KiB follow it, and the next "record", at byte 32,856, is ROM data.
  - The writer gives PACK_OK, no error.
- createComp cannot reach this case, because it matches files by SHA1 (`createComp.py:246-252`). S5 never reaches it either: `pick_size`
  makes every stand-in at least skip + size long (`s5_oracle.py:80-91`).
- The writer can reach it. Design 8 ("a ROM found by name with a differing SHA1 is used and marked") and 4.4 make name lookup the first path,
  while `msxpack.h:19-20` says "The SHA1 decides".
- Fix:
  - When a reference with a `size` (machine, device or firmware) gets a file shorter than skip + size, the writer gives PACK_ERROR. The message
    names the file, the size found and the size needed.
  - Add a control to `test_pack`.
  - Bring `msxpack.h:19-20` in line with design 8.

**I3 With its firmware ROM missing, a firmware cartridge is not "without ROM": it shows the machine's first memory.**
- createDev leaves the ROM record out (`createDev.py:62-66`), and the writer does the same (S5.3).
- In memory_upload:
  - The cartridge's blocks were cleared to `ref_ram 0` (`memory_upload.sv:389`, `:422`).
  - No ROM record sets `ref_add`.
  - `BLOCK_MAPPER` -> `STATE_SET_LAYOUT` writes the mapper into `lay_d = lay_q0` (`:346`, `:796-804`, `:938-990`).
- So the FM-PAC, GM2 or VY0010 mapper maps RAM entry 0: the first memory of the machine pack, normally its BIOS ROM.
- No error is raised. Only a device with `memory="block"` (MoonSound, which is out) is refused (`:852`).
- Design 4.1 says "(open: it is a cartridge that then has no ROM)". By the code, that is wrong.
- Fix:
  - Correct 4.1.
  - WP9/WP11 decide what the app does with the writer's list of missing files. My recommendation: do not start that cartridge type, and name
    the file.
  - S6 gets the case.

**I4 `FIRMWARE_OUT` is not the one place that holds the list, and two of its four entries are not open.**
- `msxscope.py:12-16` says "DECISION 1 IS OPEN ... nothing else holds the list". But:
  - The RTL behind all four entries is not vendored: `mfrsd.sv`, `yamanooto.sv`, `opl4.sv`, `msx_midi.sv` (`vendor_msx_mister.py:57-61`;
    design 1.2, "Out of scope (Q2)").
  - MoonSound and MSX-MIDI are already decided out (msx.md section 6, Q2).
  - The 2 MiB firmware staging window holds only with yrw801 and MFRSD out (design 3.2, row `0x02400000`).
- So taking an entry out of the tuple gives configurations whose mapper or device the bitstream lacks, and a pack that can overflow its
  staging window.
- Decision 1 as asked (design 8) has in effect been answered for these four by WP1's vendoring. The orchestrator should ask it with that fact.
- Fix:
  - Split the tuple: Q2-decided (MOONSOUND, MSX_MIDI) and decision 1 (MEGA_FLASH_ROM, YAMANOOTO).
  - The comment names what moves with it: the vendor EXCLUDE list, design 1.2, design 3.2.

**I5 Four of the five S5 controls test `diff()`, not the writer.**
- `test_pack.cc:267-290` change the oracle's expected bytes and check that `diff()` finds the change. The writer's output plays no part.
  "Two swapped records" checks only `diff >= 0`.
- The stale-table control (`:291-298`) is real.
- My controls on copies all went red:

  | Change | Result |
  |---|---|
  | writer padding byte 0xFF -> 0xFE | 382 FAIL |
  | one byte of the character-table header | 897 FAIL |
  | the block bytes of the firmware ROM record swapped | 5 FAIL |
  | device records reversed in `mkmachines.py`, table regenerated | 898 FAIL |
  | one `k_ops` byte | `--check` red, then the binary segfaults (exit 139) |
  | one padding byte of the vendored `createComp.py` | 371 FAIL |

- So S5.2 does catch these. The committed controls do not show it.
- Fix: controls that go through the writer:
  - an Io that flips one ROM byte: the difference must be at that offset;
  - an Io that truncates a file;
  - machine i written and compared with machine j's pack.
  Otherwise, reword 4.1 and the test header.

**I6 Not proven: the SFG ROM with no YM2151 behind it.**
- The strip keeps the SFG block's ROM and its `YAMAHA_SFG` mapper. With no device record, the block's `device_ref` stays 0.
- In `yamaha_sfg.sv`:
  - Reads at 3FF0/3FF1 have `rom_cs` 0 (`:37-49`) and `out.data` FF (`:65`).
  - Writes to 3FF2-3FF6 go to device_ref 0, which no block device holds.
- What the SFG ROM does when its YM2151 status reads FF (busy bit set) cannot be known here, because the ROM is not in the tree.
- If it waits on that bit, the 8 Yamahas hang at start, and Q2's rule "if they give sound, they are in" fails for them.
- Fix:
  - a hand check with Alex's ROM in the first machine bench or board test;
  - or a decision by Alex to strip the whole SFG block.

## Minor

- **M1** `s5_oracle.py:16,18` say that s1 offers the FM-PAC and s0miss the Game Master 2. The code does the reverse.
  - `fw_order` is sorted by SHA1: `5c00` GM2, `6996` FM_PAC_EN, `8924` VY0010, `9d78` FM_PAC_JP.
  - s1 takes `[:1]` (GM2), s0miss takes `[1:2]` (FM_PAC_EN) (`:155-156`).
  - Fix the docstring.
- **M2** `msxoracle.py:29-38` has the `$MSX_CREATEDEV` fallback and the docstring "being added by another Coder". Both are stale now that
  `createDev.py` is vendored, and the fallback could run a file from outside the tree. Remove both.
- **M3** Missing names are checked one way only (`test_pack.cc:164-166`: the oracle's names must be among the writer's).
  - A writer that names a file that is offered passes.
  - Add a check that every SHA1 the writer names is absent from the offered set.
  - The writer names every missing part of a ROM list, while createComp names only the first (`createComp.py:296-299`). That is fine; keep it.
- **M4** Design 4.1 has text to fix:
  - "they also equal the packs MSX_MiSTer ships in `MSX/C-BIOS/`": those packs are not in the tree, and nothing checks the claim. Either
    vendor the 24 packs (C-BIOS data, BSD-2) and compare them in S5, or mark the claim as a one-off check with its date.
  - The size breakdown leaves out the machine records (3,024 bytes): the named parts sum to 94,595.
  - "~100 KB of the 1 MiB app image": see the answer to item 5 below.
- **M5** Some paths are never reached by the five variants. I traced the line coverage of createComp/createDev over all five:
  - list parts with size/skip (`createComp.py:255,258`);
  - a device ROM with skip (`:687`);
  - devices with a shared window (`:658-666`);
  - in createDev: secondary slots, expander, `memory="block"` (`createDev.py:105,128-151`).

  No in-scope definition has any of these. The one unreached path that matters is the short file of I2.
- **M6** In one case that cannot be reached today, the writer and createComp differ:
  - A device ROM file shorter than `rom_skip`, with no `rom_size`: the writer refuses (`msxpack.cc:220`).
  - createComp writes a size-0 record when skip - 16 KiB <= size < skip (`createComp.py:650,673`).
  - No device ROM has `rom_skip`. Note only.
- **M7** A corrupt table crashes the writer, because `k_ops` has no bounds check. Acceptable while `--check` gates the table.

## Answers to the review items

1. **S5's strength.** S5 runs the vendored tools at test time: `test_pack` -> `s5_oracle.py` -> `createComp`/`createDev` in process. No
   expected bytes are committed.
   - `ci/lint.sh core:msx` on a clone of HEAD is green: 895 packs compared, 137 refused. S5 takes about 3 s of the 2:25 total.
   - Drift is caught:
     - a changed vendored file turns S1 red (manifest), and S5 compares against the new oracle (my vendored-byte control went red);
     - a changed table turns `mkmachines --check` red (S5.1);
     - the generator is deterministic: 3 runs with random hash seeds gave identical output, equal to the committed file.
   - Controls: see I5.
2. **Coverage.** 1,032 = 24 + 4 x 252 machine cases, each compared or refused.
   - The 4 out are exactly the 4 that name S1990 or OCM_BOOT (256 - 252).
   - Every ROM-dependent operation runs:
     - 652 memory ROMs, 45 with skip and 67 with size;
     - 2 mirrored ROMs, with stand-ins of 1, 8,192, 12,288 and 32,768 bytes;
     - 5 ROM lists, including the divide-by-zero refusal (5 cases in s2);
     - 36 KANJI device ROMs;
     - both firmware packs with all, one and none of their ROMs.
   - Gaps: M5 and I2.
3. **Scope rules.** The drop is load-safe in memory_upload:
   - Device refs are given out as the load runs (`io_ref_mapper` starts at 1, `:450`).
   - The 9 dropped records carry no ROM, so `io_ref_mem` does not shift.
   - None of the 9 definitions has a REF_DEV.
   - With the records kept, a build without OPM stops with ERR_DEVICE_MISSING (`:573`).

   The oracle runs with the same drop. That drop was untested (I1); I checked it by hand. Running the 8 Yamahas remains unproven (I6).
4. **Missing ROMs.** In all 1,032 cases the writer refuses exactly where the oracle does (132 missing files, 5 errors), and accepts exactly
   where the oracle accepts.
   - Outside the oracle's reach: a short pack after a lookup that fails late (B1), a short file (I2), and M6.
   - Missing firmware ROM: see I3.
5. **`machines.inc`.** It is deterministic, and S5.1 checks it with `--check` in CI.
   - Its compiled size is 97,632 bytes of constants plus about 8 KB of code (host arm64, -O2).
   - It is **not in the app yet**: `sdk.toml:25` links `msx.cc` and `bmp.cc` only. `msxpack.cc` has never been compiled for RV32.
   - The limit for a large core's app is 4 MiB (`.sdk/.../tools/cor_pack.py:103`, `LARGE_APP_MAX`; `docs/upstream/multicore/core-guide.md:239`).
   - The image end plus the heap (default 0x7A0000) plus 0x20000 must stay below 0xE90000. With the default heap the image may end at
     0x6D0000, so the 4 MiB limit is the one that binds.
   - 1 MiB (`U2A3_IMAGE_MAX`, `api.md:37`) is the limit of a `.u2a` library image, not of this app.
   - Usable: 4 MiB less the MSX app's own base, which is not measured. The reference app is 1,308,796 bytes (`docs/upstream/multicore/sdk-guide.md:212`), which
     leaves about 2.9 MB; the table takes about 3.6 % of that.
   - WP9 measures the real image end when it links the writer.
6. **Firmware list.** It is not one place: see I4.
7. **Ownership.** All 9 paths are under `cores/msx/app/` and `docs/`.
   - `ci/keys.py:40` excludes `app/**`, so the key does not move.
   - `check_ownership`: 0 upstream paths.
   - No ROM was added. `machines.inc` carries keyboard tables and records only, and the stand-ins are made under `/tmp` at test time.

## What holds

- The writer's formulas match the code of createComp/createDev, read line by line:
  - the block count from the `size` attribute or from the file size (skip not taken off), the data as min(size, file - skip);
  - the mirror rule, and the list's `(parts or mirror)` with the zero division;
  - the size byte of a device record;
  - firmware ROM IDs in order of first use, keyed by skip#size#SHA1;
  - in the firmware ROM table, addresses advance by the announced block count, not by the padded data.
- The rewrite of design 4.1 is justified by the code:
  - The firmware pack is createDev's. createComp reads only `Computer/` and skips anything that is not `msxConfig` (`createComp.py:759-761`).
  - The layout is a 16-byte header, a 1,024-byte directory, the configurations with an END record first, the ROM table, the ROMs and the
    names (`createDev.py:222-316`).
  - A missing ROM is not marked (`:62-66`).
  - The old text ("marks a missing firmware as createComp.py does") was wrong.
  - The new text still has errors: I3, I5, M4.
- Streaming with changing chunk sizes, the dedup of keyboard tables and the firmware directory are proven equal on all 1,032 machine cases and
  all 10 firmware packs.

## Fix check (2026-12-18)

Reviewer (a new one; the first one's context ran out), 2026-12-18. Checked `7f4dc65` against the code, not against its message. The mutations ran on
a clone in the scratchpad, each one built and run (`test_pack.cc` with `msxpack.cc`), and where the table depends on the change it was
regenerated with `mkmachines.py` first.

### Verdict

**Not accepted yet. Accept after two small fixes:**
- **B1 rest:** one line, plus two S5.7 cases.
- **The I4 comment.**

Everything else of the first verdict is fixed. I2, I1, I5, I3 text and M1 to M4 hold.

### Run

- `ci/lint.sh core:msx` on a clean clone of `7f4dc65` is green (2:31).
  - `S5: 1127 packs compared byte for byte, 137 refused as the oracle refuses, 20 short-file machines refused (11 of them broken in the oracle's pack)`.
- CI run 50181422480 (head `7f4dc65`) is a success. It has the same S5 line, and `Lint (core:msx)` is green.

### Findings

**B1: fixed for a ROM that vanishes, not for one that grows.**
- Fixed: every failed lookup while streaming is now `fail()`, through `lost()` (`msxpack.cc:143-147`).
  - It is called from OP_ROM `:210`, OP_LIST `:240` and OP_DEVROM `:266`.
- Restoring the old behaviour (`lost()` names the ROM as missing, and the end checks `:558`, `:600`, `:602` are removed) gives 3 FAIL (`test_pack.cc:496`, `:497`, `:508`).
- Not fixed: a stream that is longer than measured is caught only when the caller reads past `writer_size`.
  - `:602` checks for more of the table only when `segk == SEG_NONE`.
  - When the measured size is reached inside a segment, nothing is checked.
  - Shown with my own Io:
    - The machine is HB-10 in s0. Its BIOS has no `size`.
    - After open, the BIOS grows by 1 byte or by 16,384 bytes. Reads of the new file succeed.
    - The caller reads exactly `writer_size` (34,408) in steps of 4,096, 1,000 and 7: in all 6 runs there is no error.
    - The BIOS record now promises 3 blocks, and the tail of the pack is cut off. That is B1's harm, and it breaks `msxpack.h:10-11`
      ("ends at exactly writer_size bytes or fails").
    - Only a read past the size gives "the pack is longer than it was measured".
  - A file that shrinks fails correctly at `:558`.
- Fix:
  - At `:602`, write `w->given == w->total && (w->segk != SEG_NONE || next_seg(w))`. I tried it on a copy: all 6 runs error, and S5 stays green.
- The test gap:
  - With only the end checks removed, S5 stays **green**. S5.7's "grows" case (`:511-519`) fails through a read error, because the file behind it did not grow, so the size check is never reached.
  - With only `lost()` reverted, S5 also stays green, because the end check catches the vanished ROM.
  - So each of the two defences is untested on its own.
- Add to S5.7:
  - a file that grows with reads that succeed, read to exactly `writer_size`;
  - a file that shrinks with reads that succeed.

**I1: fixed.**
- The oracle still runs the vendored `createComp.py` / `createDev.py` unchanged through `runpy` (`msxoracle.py:44-45`). The `$MSX_CREATEDEV` fallback is gone.
- The one thing it adds is `watch()` (`s5_oracle.py:151-169`):
  - It wraps `add_block_type_to_file` in the module's globals and calls the original with the same arguments.
  - The original returns nothing (`createComp.py:212-229`).
  - Its packs are byte-identical with and without the wrapper (s0, short; firmware too).
- The drop is applied outside the oracle (`strip_devices_out`, `strip_firmware_out`) and is itself pinned:
  - S5.6 runs the oracle on the definitions as vendored and as stripped. `scope.txt` must equal `SCOPE` (`test_pack.cc:239-249`): the 9 machines and their records.
  - The firmware directory must be 45 in, 41 out, and the IDs out exactly {3, 13, 14, 37} (`:270-282`).
- Mutations, each with the table regenerated:

  | Change | Result |
  |---|---|
  | `DEVICES_OUT` plus PPI | 1 FAIL (`:450`), S5.2 green |
  | `DEVICES_OUT` without CIEL_TURBO | 1 FAIL (`:450`) |
  | the strip body also takes the block's `memory`/`mapper` | 1 FAIL (`:450`) |
  | `FIRMWARE_OUT` without MEGA_FLASH_ROM | 6 FAIL: `:467`, and `:216`/`:218` (`short` firmware, result 2) |

- Note: the oracle now calls the strip with explicit arguments (`s5_oracle.py:226`), and `mkmachines.py:276` uses the defaults. A changed default
  splits them, but S5.2 catches that (36 FAIL).

**I2: fixed.**
- `lookup()` (`msxpack.cc:123`) gives `PACK_ERROR` with "ROM file NAME has N bytes, its definition needs M (skip + size)". This covers machine, device and
  firmware references.
- `short_refs()` (`s5_oracle.py:129-148`) builds the expected message from the XML and the stand-in sizes, without the writer's table.
- Mutations:

  | Change | Result |
  |---|---|
  | the guard removed | 20 FAIL (`:174`) |
  | the name dropped from the message | 20 FAIL |
  | the needed size off by one | 20 FAIL |

- Where the files are whole, the writer is still byte-equal: 1,127 packs compared. That includes 232 of the `short` variant.
- Of the 20 refused machines, 9 have an oracle pack that is intact in structure: their file is a byte short, and createComp pads it with 0xFF.
  - Refusing those is the I2 fix as asked, and it is right: the file cannot be the ROM the definition names.
- `fail_promise` (`:215`) cannot be reached while `fail_short` is in place, and no in-scope reference has a `skip` without a `size`. Removing it
  leaves S5 green. It is a second guard, acceptable.
- `msxpack.h:22-23` now matches design 8.

**I5: the three controls asked for now go through the writer.**
- The three are an Io that flips a byte (`:377-391`), an Io that cuts a file (`:393-404`) and machine i against machine j (`:406`).
- There is also a firmware ROM flip through the Io (`:414-437`).
- Mutation: a short read padded with 0xFF instead of an error gives 2 FAIL (`:402`, `:527`).
- The flipped byte, the swapped records, the one-byte-short output and the firmware directory entry (`:357-375`, `:411-413`) still change a
  *copy* of the writer's output and test `diff()`.
  - They are harmless, and their positions are now exact.
  - But design 4.1 ("Controls go through the writer or the table: a changed byte of the writer's output, ...") and the S5.5 header count them
    as going through the writer.
  - Text only, not blocking.

**I3 text: fixed.**
- Design 4.1 now states what `memory_upload.sv` does. I checked this in the code:
  - the layout default `lay_d = '0` at `:422`;
  - `lay_d = lay_q0` at `:346`;
  - `BLOCK_MAPPER` -> `STATE_SET_LAYOUT` at `:796-804`.
- msx.md section 5 has open point 7.

**I4 comment: not fixed.** The first verdict made it a text fix that WP8 waits on.
- `msxscope.py:12-16` still says "nothing else holds the list".
- `vendor_msx_mister.py:58-61` also excludes `mfrsd.sv`, `yamanooto.sv`, `opl4.sv` and `msx_midi.sv`.
- The tuple split is the owner's decision. The wrong sentence is not, and it must go.

**M1 to M4: fixed.**
- M1: the docstring `:19`, `:21` matches `:248`.
- M2: `createdev_path` is removed.
- M3: `test_pack.cc:194`. Mutation: the writer also names a neighbouring reference, which gives 101 FAIL.
- M4: no C-BIOS pack claim any more. The breakdown with the machine records adds up to 97,619 bytes. The 4 MiB limit is stated.

**M5 to M7: leaving them is acceptable.**
- No in-scope definition reaches them:
  - I found no `rom_skip` in `Computer/` or `Extension/`;
  - every memory ROM with a `skip` also has a `size`.
- The vendored tree is pinned by S1 and the table by `--check`.
- M7's table is a compile-time constant and cannot come from the user.

**The firmware short-file guard needs no synthetic table entry.**
- The only sized firmware ROMs are MEGA_FLASH_ROM's (`CART_FW_*.xml`), and MEGA_FLASH_ROM is out.
- The `short` variant shortens every sized firmware ROM (`collect_fw` -> `SIZED`).
- Taking MEGA_FLASH_ROM back in turns S5.3 `short` red with `PACK_ERROR` (see I1). So the gap announces itself on the day it can be reached.

**Ownership: clean.**
- 7 files changed, all under `cores/msx/app/` and `docs/specs/`. No file was added.
- The vendored tree is untouched: `test_vendor` is green.
- No ROM was added: the stand-ins are generated at test time.

### What WP8 still needs

1. `msxpack.cc:602`: `(w->segk != SEG_NONE || next_seg(w))`.
2. S5.7: a file that grows with reads that succeed, read to exactly `writer_size`; a file that shrinks with reads that succeed.
3. `msxscope.py:12-16`: the false "nothing else holds the list" removed. The comment names the vendor EXCLUDE list, design 1.2 and design 3.2.
4. Optional, text: design 4.1 and the S5.5 header separate the controls on a copy of the output from those through the writer.

## Final check (2026-12-18)

Reviewer, 2026-12-18. A narrow check of `5b3d3e2` (writer, S5.7, `msxscope.py`). Mutations ran on a clone, each one built and run.

### Verdict

**Accepted.** The code is right, and the cases asked for are in. Two conditions go into the next commit, as text and one test case. They need no
re-review; the orchestrator checks them in the diff.
- C1: correct the size claim in five places (below).
- C2: an S5.7 case for `:600`.

### Run

- `ci/lint.sh core:msx` on a clean clone of `5b3d3e2` is green (2:31). The S5 line is the same as before: 1,127 compared, 137 refused, 20 short
  (11 broken).
- CI run 50184485558 (head `5b3d3e2`) is a success. `Lint (core:msx)` shows S5 green.

### Findings

**The end check `:602`: fixed.**
- It reads `w->given == w->total && (w->segk != SEG_NONE || next_seg(w))`.
- In my harness, the 6 grow runs (+1, +16,384 bytes; steps 4,096, 1,000 and 7; reading exactly `writer_size`) now error.

**S5.7, the grow and shrink cases (`test_pack.cc:522-544`).**
- `Files::pad` (`:98`) makes reads past a file's end succeed, and the caller caps each read at the remaining size.
- Mutations:

  | Change | Result |
  |---|---|
  | `:602` back to `segk == SEG_NONE && next_seg(w)` | 6 FAIL (`:539`, the +1 and +16,384 runs) |
  | `:602` removed | 6 FAIL (the same runs) |
  | `:558` removed | 3 FAIL (`:539`, the −16,384 runs) |
  | `lost()` names the ROM again | 2 FAIL (`:499`, `:510`: "vanished" is now required) |
  | `:600` removed | **green** |

- `:600` is load-bearing for a caller that reads in fixed steps and stops once it has `writer_size` bytes:
  - With a grown BIOS and steps of 4,096, 1,000 or 7, the last read passes the size.
  - With `:600` the read errors. Without it, nothing does (my harness, 6 runs).
- **C2:** in the new block, add one caller with a fixed step that does not cap at the remaining size. The msx.md line "each end check and `lost()`
  red on its own" is not true for `:600` until then.

**A shrink by 1 byte (or any size change that stays inside the ROM's last 16 KiB block): acceptable, not a silent wrong pack.**
- From the code:
  - Each streaming pass computes the record and the data again from the size `find()` gives now. The record comes from `blocks = ceil(file_size / 16 KiB)`
    (`msxpack.cc:214`); the data length comes from `dlen` and `size` (`:153-154`).
  - `:215` makes the two agree.
  - Above `dlen * reps`, `writer_read` pads with 0xFF (`:571-579`).
- So a BIOS (HB-10, no `size`) that loses 1, 100 or 16,383 bytes after open gives:
  - 34,408 bytes, equal to the measured size, and no error;
  - a pack **byte-equal to the writer's pack of that shorter file opened fresh**;
  - a difference from the old pack only in the lost tail, which is now 0xFF.
- That is createComp's padding for a file of that size: the odd-size variants s1/s2 prove it byte for byte.
- The records agree with the data, and nothing is cut off or left stale in staging. That was B1's harm, and it does not happen here. What changes is
  only the content of a file that changed after open.
- That is the same class as a same-size replacement, which the writer cannot see without a hash. The file's identity belongs to `Io::find`
  (name / SHA1 index, design 8).
- A reference *with* a `size` cannot take this path: `lookup()` gives `fail_short` (`:123`) at every streaming lookup.
- Growth inside the last block behaves the same way: one more real byte where there was 0xFF.
- **C1:** five texts claim more than the code does. Say instead: "a size change that changes the pack's size is an error; one inside the
  last 16 KiB block gives the pack of the file as it now is". The five are:
  - `msxpack.h:10` "A ROM that is gone, of another size or shorter than at open is an error";
  - `test_pack.cc:16` (S5.7 header) "gone, shorter, or of another size ... is an error";
  - `test_pack.cc:522` "longer or shorter ... an error all the same" (true only for the sizes it tests);
  - design 4.1 (`msx-architecture.md:374`) "a ROM that goes away, changes size or gets shorter while the pack streams is an error";
  - msx.md WP8 "a ROM that goes away or changes while streaming is an error".

**The `msxscope.py` comment: fixed (`:17-21`).** "nothing else holds the list" is gone. Its references hold:
- `vendor_msx_mister.py:58-61` excludes `mfrsd.sv`, `yamanooto.sv`, `opl4.sv` and `msx_midi.sv`;
- design 1.2 has "Out of scope (Q2)" (`msx-architecture.md:57`);
- msx.md section 6 has MIDI and OPL4/MoonSound "decided out, Q2" (`:290`);
- design 3.2 has the 2 MiB row with "holds without ... yrw801.rom and MFRSD" (`:266`).

**Ownership: clean.** 4 files changed: `msxpack.cc`, `test_pack.cc`, `msxscope.py` and `msx.md`. No vendored file and no ROM was touched.
