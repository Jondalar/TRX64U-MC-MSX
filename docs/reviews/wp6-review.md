# WP6 review: machine bench, first mode

Reviewer, 2026-12-18. Reviewed `42dacb7` (`cores/msx/sim/machine/**`, `cores/msx/app/tests/test_machine.cc`, the WP6 block of `docs/specs/msx.md` §5)
against `docs/specs/msx-architecture.md` 9.2/9.3/9.5 and S2 of `msx.md`. Read: every file of the commit, `rtl/patched/tv80.sv`, the vendored
`tv80.sv`, `v99.sv`, `vdp_register.sv`, `ddram.sv`, the C-BIOS machine XMLs, `ci/lint.sh`, `ci/lib.sh`, `ci/keys.py`, `sim/cpu/run.sh`, and
openMSX `CPUCore.cc` (the copy in the session scratchpad). Run in a detached worktree of `42dacb7` (scratchpad, `nice`, one bench at a time
after the orchestrator's load rule): the full bench, `ci/lint.sh core:msx`, a red control, a VDP probe, long logo runs, a cross-check of the
model. Nothing in the main checkout was changed except this file.

## Verdict

**Accept WP6 first mode. No blocking defect.** S2's first mode holds as claimed and reproduces byte for byte. Four important points: the
"in CI" claim is local only (I1), the reset contract of 9.2 is deferred by the author alone (I2), S2 cannot tell MSX2+ from MSX2 (I3), and
interrupts are not covered (I4). F3/F5: masking is right for WP6; a fix is recommended separately (last section).

## What holds

- **Reproduced.** `machine.sh` (full) in the review worktree: `0 failure(s)`, every hash, pack and signature equal to `expected.txt`
  (215 s, 8 jobs, machine under load). The PNGs it wrote for frame 100 are byte-identical to `expected/{msx1,msx2,msx2plus}.png`.
- **The pictures are right.** Looked at all three: MSX1 is the C-BIOS TMS logo (C, "bios", "V0.34") on light blue; MSX2 and MSX2+ the
  V9938 logo (orange gradient C, grey "bios", "V0.34") on blue. Nothing torn, no garbage lines.
- **MSX2+ really runs as MSX2+.** The XMLs differ in `VDP_ID="V9938"`/`"V9958"`, main and logo ROM, OPLL, RESET_STATUS and the MUSIC ROM;
  `tb_machine.cpp:104-105` refuses a ROM whose SHA-1 is not the definition's; the packs differ (66,720 / 83,128 bytes). A probe ROM of mine
  in the main ROM's place read S#1 (`vdp_register.sv:344`: `{2'b00, VDP_ID, ~REQ_HSYNC_INT_N}`, `VDP_ID` = `io_device.param[4:0]`,
  `v99.sv`): **00h on MSX2, 04h on MSX2+** (ID 2 = V9958). The equal hash is C-BIOS drawing the same logo, not a wrong machine. The
  start-up frames do differ (frames 20 and 30 hash differently; 2-15 and 35-87 are equal).
- **Frame 100 is a stable choice.** MSX2: frames 86-87 animate, **88 to at least 200** identical (`391cddfc…`), the screen changes before
  250. MSX1: **18 to at least 130** identical (`8b05fcec…`), changed by 150. Frame 100 sits 12 frames after MSX2's start and 30-49 before
  MSX1's end; `--quick`'s frame 30 sits 12 after MSX1's start. Frames are counted from the release (`tb_machine.cpp:357`), so a different
  loader (second mode) shifts nothing that matters.
- **`z80model.py` is independent of TV80.** x/y/z opcode decoding and Sean Young's flag rules; nothing of `tv80_mcode.sv`/`tv80_alu.sv`'s
  structure. Cross-checked against flag formulas ported from openMSX `CPUCore.cc` (Z80 branch): the 8 ALU ops over every A x operand x
  carry, DAA over every A x F, INC/DEC, RLCA/RRCA/RLA/RRA, CPL, NEG, the 8 CB rotates, BIT n,r, RLD/RRD, IN A,(C), LD A,I, and sampled
  LDI/LDD, CPI/CPD, INI/IND, OUTI/OUTD, ADD/ADC/SBC 16: **0 differences**. Control: the model with DAA +7 and IN's F3/F5 cleared fails in
  exactly `daa` and `in_a_c`. (Script: `scratchpad/rv-wp6-out/xchk/xchk.py`.)
- **The controls mutate what the comparison sees.** `machine.sh:123-141` copies the compiled `tv80_alu.sv` and `rtl/patched/tv80.sv` (the
  basename match finds the file of the build list, not the vendored one), rebuilds the Verilator model, runs the same program and the same
  `z80gen.py --check`; the group set must be exactly `daa, ini_ind, inir_indr, outi_outd, otir_otdr`, else red. The expected side is
  pinned too: a changed model changes the signature, which `expected.txt` holds (`machine.sh:184`).
- **The CI hook works where verilator is.** `ci/lint.sh core:msx` in the review worktree: `lint core:msx: green`, `machine.sh --quick` 53 s
  (2 jobs, warm model). Red control: `logo_msx1` changed by one digit in `expected.txt`, the built `test_machine` exits 1
  (`FAIL MSX1: frame 284x294 SHA-1 8b05fcec…, expected … 8b05fced…`, `status 256`); file restored.
- **Record integrity.** The magic is written last (`z80gen.py` `finish`), so `find_sig` never reads a half record; no "Z80T" in the C-BIOS
  ROMs or the generated ROMs (searched).
- **Key, ownership, ROMs.** `git diff --name-only 422ad07 42dacb7 -- $(python3 ci/keys.py specs msx)` is empty: the key does not move
  (`ci/keys.py:40` excludes `app/**`, `sim/**`). `tools/check_ownership.py`: 0 upstream paths changed. No ROM in the commit; the test ROMs
  are generated into the cache; the PNGs are C-BIOS output (`CBIOS-LICENSE`); `test_vendor`'s ROM walk is green.

## Blocking

None.

## Important

**I1. S2 does not run on GitHub; "in CI" means the local lint.**
- `test_machine.cc:17-19` passes with a message when there is no verilator. The lint job's image has none: job 154994278881 (run
  50253402076) prints "(no verilator here: the layer2 bench of msx did not run)" for `l2.sh`, and `test_machine` runs in the same job.
  WP2 review I1 found the same for `l2.sh`.
- The author's "`--quick` 23-50 s in CI" and msx.md's "runs `machine.sh --quick` inside `ci/lint.sh core:msx`" are true only on a machine
  with verilator.
- Fix: say "local `ci/lint.sh core:msx`; skipped on GitHub (no verilator in the build image)" in msx.md and `test_machine.cc`. Whether the
  fork adds a lint leg in `SIM_IMAGE` (`ci/images.env:4`, used by nothing) is Alex's call: `.github/workflows/` is upstream's path.

**I2. The reset contract of 9.5 is in WP6's "Proven by" (9.2) and was not built; the deferral is the author's alone.**
- msx.md lists it as "Open". The reason is sound for the control: a 2,047-clock hold needs CTRL b2 -> `upload_reset` (WP3a, R1's
  `msx_loader`); under the vendored loader the bench only drives `ioctl_download` (`tb_machine.cpp:334-341`) and `memory_upload` makes the
  reset itself.
- Half of it is possible now: "Matsushita SRAM all FFh after a load" with a Panasonic pack built from stand-in ROMs (`--rom` skips the SHA-1
  check, `tb_machine.cpp:101-103`) and a probe reading the SRAM through its ports.
- Fix: Alex decides; then 9.2 moves the contract (or its control) to the second mode in writing, not only an "Open" line.

**I3. S2 cannot tell an MSX2+ from an MSX2.** Same logo hash, same signature. A loader regression that drops `VDP_ID` (exactly what WP-R1
re-implements for the second mode) would pass S2. Fix: record S#1 per machine (expect 00h/00h/04h on MSX2/MSX2+; skip MSX1's TMS). My probe
is ~30 lines of `z80asm` input and runs in 0.5 M clocks.

**I4. No interrupt is tested.** IM 1/IM 2 acceptance, the EI delay (`EI; RET`, `EI; HALT`), HALT resuming, IFF after acceptance and RETN
are what almost every MSX program relies on (IM 1 with `EI; HALT` frame waits; some titles IM 2). WP5's `sim/cpu` runs random INT against
the vendored TV80 (equivalence, not correctness); C-BIOS's logo run exercises IM 1 only indirectly. NMI is tied high (`msx_cpu.sv:284`): not
needed. Fix: one script group on the VDP frame interrupt (R#1 IE0), expected bytes by hand like `ctrl_flow`; about 60-80 lines of
`z80gen.py`, full and quick. Best before WP-M1, where an interrupt fault costs a board session.

## Minor

- **M1. Numbers that disagree.** `machine.sh:20` says `--quick` "about 2 minutes" and full "about 6 minutes"; `test_machine.cc:9` "about six
  minutes"; msx.md says 50 s and 114 s. Fix them in one place.
- **M2. Thin vectors.** 5 per ALU instruction, 16 for DAA (`VEC_SCALE = 0.4`). The model is right exhaustively (above). The RTL is only
  sampled. An exhaustive DAA (A x H,N,C) and ALU-on-A group in the full mode only would make S2 a correctness check for the ALU.
- **M3. Block instructions narrow.** BC 1..4 and B 1..4 (`z80gen.py:502,507`), source and destination 16 bytes apart: no overlapping
  LDIR/LDDR (the classic fill idiom), no B = 0 (256) for INIR/OTIR.
- **M4. Masks that could go.** `scf_ccf` (`:101`): openMSX and TV80 both take X/Y from (F|A); the model takes A. Model (F|A) and lift the
  mask. `cb_bit_(HL)` (`:157`): MEMPTR is checked by nobody against a reference except for block I/O (WP5 `bio_check.py`).
- **M5. R register.** Only `LD R,A; LD A,R` (+2, bit 7 kept). No R increments over DD/FD/ED/CB prefixes; LD A,R's flags are never folded.
- **M6. `--quick` runs the short program twice.** `machine.sh:112` and `:144` are the same run on the same model (~10 s).
- **M7. Load.** `machine.sh:30` defaults JOBS to every core and starts up to four `tb_machine` at once, without `nice`. Every package's end
  lint runs it on Alex's Mac. Default to `nice` and two jobs.
- **M8. Plan text (orchestrator).** 9.3 gives WP6 `sim/machine/` only; `app/tests/test_machine.cc` should be listed. "Running: WP6" and
  9's "Done:" line are now stale.

## F3/F5 of IN r,(C), LD A,I (and LD A,R)

- **Confirmed in code.** `rtl/patched/tv80.sv:653-659` (`I_INRC`: H, N, Z, S, P only) and `:618-631` (`Special_LD` 00 = LD A,I and
  **01 = LD A,R**: P, N, H, S, Z only). The vendored file is the same at `:652`, `:617-631`. The finding misses **LD A,R**. The program
  never folds LD A,R's flags, so it is masked by absence.
- **Against the Z80.** openMSX `in_R_c` (Z80 branch) sets `ZSPXY[res]`, `ld_a_IR` `ZSXY[A]`. Only its R800 branch keeps X/Y from F, and
  that is what TV80 does. Sean Young's table agrees with openMSX. `msx_cpu.sv:277` ties `R800_mode` to 0 (N2). So this is an upstream
  deviation from the Z80 in MiSTer MSX's TV80: the 2022 additions set S/Z/H/N, not X/Y.
- **Does it matter?** I know of no MSX title that reads F3/F5 after these instructions. I did not search software for it. Test suites that
  check undocumented flags would show it.
- **Is masking acceptable?** Yes for WP6. WP6 must not change the CPU, and the bench reporting the difference is the right outcome.
- **Recommendation: fix it as a WP5 correction, decided by Alex (it departs from upstream).** Size:
  - `rtl/patched/tv80.sv`: +6 lines (`F[Flag_X]`/`F[Flag_Y]` from `DI_Reg`, `I`, `R` in the three places), `.diff` and header line again.
  - `sim/cpu/run.sh`: the reference gets the same 6 lines, or WP5's lockstep equivalence goes red at exactly these instructions.
  - `z80gen.py`: drop the `0xD7` of `in_r_(c)` and `ireg_iff_r`, add LD A,R's flags; `expected.txt --update`.
  - A handful of LUT (two more inputs on F[3], F[5]). The key moves, so one builder run; it can ride on WP5's or WP-M1's next push.
