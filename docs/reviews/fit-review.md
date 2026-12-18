# Fit review: the lever run and the options of decision 3

Reviewer, 2026-12-18. Reviewed: commits `46b02f9`, `6c9b889`, `8d657cd` and the Architect's uncommitted rewrite of
`docs/specs/msx-architecture.md` (6.1, 6.5.1-6.5.4, 7, 8, 9). Release `bit-msx-a52f6a4a052852f6` (run 50237961125, `key`: commit `6c9b889`)
downloaded, SHA256SUMS checked, `vivado.log`, `utilization.rpt`, `timing.rpt` read. Done: every lever copy diffed again against its base;
`msx.bit` of this entry compared byte for byte with `bit-msx-54704fa4305b95bd` and `bit-msx-eec52120e5577abf`; the per-hierarchy tables of all
19 OOC syntheses parsed and compared; every derived figure of 6.5 recomputed with a script. Code read: `build.tcl`, `tools/build_core.tcl`,
`measure/**`, `rtl/patched/tv80.sv`, `msx_cpu.sv`, `tc8566af.sv` (both), `wd2793.sv`, `nvram.sv`, `memory_upload.sv`, `msx_system.sv`, the
S1990 stub, `deviceParams.json` and the 258 machine/extension XMLs.

## Verdict

- The measurement is sound. Every number of the lever table and the host-switch table matches the release. The published bitstream is
  unchanged in content. Nothing under `measure/` can reach it.
- The arithmetic of 6.5 is right, within rounding, everywhere.
- **One blocking finding:** N1 is not a lever that loses nothing. As measured, it breaks the flags of the block I/O instructions (B1).
- **The options table can go to Alex after B1 and I1-I4.** Its conclusions hold: no option dominates, and A against B is function
  against effort. But "fits" needs the 80 % line beside it, and the spread of the unwritten rewrites. The order in which the choice can
  be made is missing, and so is one option.

## Blocking

**B1. N1 as measured changes the CPU: OUTI, INI, OUTD, IND (and their repeats) get wrong flags, and MEMPTR is wrong.**
- The compiled `rtl/patched/tv80.sv` copies BC, HL and IX/IY out of the all-pairs read `DOR` at every M1 (`:839-841`, `DOR_logical`
  `:398-399`).
  - The copy feeds the block I/O flags `bio_F` (`:796-813`). They overwrite F when the next instruction starts (`:711-712`).
  - It also feeds MEMPTR (`:767-786`).
- The lever ties `DOR = '0` (`measure/lever/tv80_reg.sv.diff`). Then `s_bc` is 0 and `bio_b` is FFh, so after every OUTI or INI the
  flags are Z = 0 and S = 1.
  - `OUTI` followed by `JR NZ,loop` never ends.
  - INIR and OTIR end with Z wrong.
  - These are documented Z80 flags, and VDP and I/O loops use them.
- The report shows the loss. From `msx2_wd` to `msx2_wd_reg`, TV80's own logic goes from 2,233 to 2,157 LUT and from 466 to 422 FF: the 48
  snapshot FF and the logic behind them folded away. The register file goes from 809 to 680 LUT (648 + 32 LUTRAM). So about 76 of the
  -225 are removed function.
- The stated reason is wrong too (M1). The all-pairs load is already dead:
  - `DIRSet` is `swap` (`msx_cpu.sv:226,307`), and `r800_sel` is the S1990 stub's constant 0 (`rtl/stub/dev_s1990.sv:14`).
  - `(cpu)` holds 32 FF in every variant, so the 2 x 212 context FF are already swept.
  - What keeps the register file in flip-flops is the all-pairs read, and that read is live.
- Not affected:
  - EXX: it switches `Alternate` in the addresses (`:607-608`, `:914-953`).
  - EX AF: it swaps ACC/F with Ap/Fp outside `TV80_Reg`.
  - EX DE,HL and the register loads: they write through the one write port, as upstream does.
  - The RAM reads asynchronously and writes synchronously, exactly like the flip-flops.
- Fix:
  - Keep the M1 snapshot. Either a shadow copy of BC/HL (both banks) and IX/IY, written beside the RAM, or a second set of 8 RAM32M
    (32 LUTRAM) whose three read ports give BC, HL and IX/IY.
  - Re-measure. Expect N1 at about -0.1k instead of -0.225k, so every `_nl` base and every derived figure rises by about 0.1k.
  - Correct the places that adopt N1 before WP5's no-loss half starts: N1's cost column ("none for the user", `:660`), "Adoption: N1 ... as
    measured" (`:767`), 6.3 step 1, the defaults in section 8, and WP5.
  - Add bench checks: an OUTI / JR NZ loop that ends, and the INI/OUTI flags against openMSX.
- The decision does not hinge on B1. The cells near the edge move by about 0.1k: C at the middle goes from +0.17k to +0.27k, and A's
  L5 margin from 0.25k to 0.15k.

## Important

**I1. "Fits" is measured against the largest build that ever routed. The 80 % line appears only in C's row.**
- The 15,214 comes from one C128 build, `b_r6` (MultiCore T113, Task 5):
  - WNS was +0.039 on the first pass.
  - The overlay was stubbed to free block RAM ("73 of 75 tiles ... the overlay gone").
  - The board had not run it.
  - It is a fair ceiling. It is not a criterion for "fits".
- The 80 % line comes from DFX pblocks (c64u-gateware §2: `pb_l1` routed at 81.5 %, and the same design plus a 10-line change did not).
  For a flat design it is an analogy, not a measurement.
- So neither line is "the honest one" alone; both belong in the table.
- Where the options land at the middle, as a share of 32,600 LUT (host 13,236 - 1,000 for N6, plus the core side):

  | Option | Share |
  |---|---|
  | MSX1 with R1-R3 | 74 % |
  | A with R1 | 81.5 % |
  | D, WD bitstream | 83 % |
  | B, MSX2/2+ | 85 % |
  | D, TC bitstream, with L3 + L1 | 85.6 % |
  | A with L5 | 86.5 % |
  | C | 87.8 % (above the ceiling; 86.3 % with L3) |

- Fix:
  - Add the 80 % position, or the share of the part, to every row of 6.5.4.
  - Add one sentence: between 80 and 87 % a build may route, and any later change can flip it; above 87 % there is no precedent.

**I2. Low / middle / high hold R1-R4 at the middle of their own estimates.**
- R1-R4 have no code. Their own range for B's MSX2/2+ is 12.9k-14.6k OOC (6.5.3).
  - At the middle point of f and shell, that range gives -1.6k to +0.1k, so "yes (0.8k)" means "yes if R1-R4 land at their middle".
  - For C it gives -0.7k to +1.0k.
- The estimates in this design have this track record:
  - In aggregate, the no-loss levers landed at the low end. For `msx2_wd` the estimate was 2.0-2.6k, the measurement about 2.1k flat
    with N6.
  - Single levers missed by a factor of 2-3 either way: N1 700-780 against 225, L5 ~600 against 1,567, N6 690-734 against 1,061.
- Fix: in 6.1 and in the note of 6.5.4, say "B fits at the middle if R1-R4 reach the middle of their estimates; at their low end it is
  even".

**I3. The order in which the choice can be made is missing.** The rewrite deleted "B or C can wait for R1's measured size".
- R1 belongs to A at its high end (or replaces A's four lossy levers), and to B, C, D and E. R3 (M, risk L) belongs to all of them.
- Section 9 already starts B-E with WP-R1 and WP-R3. A and B first differ later:
  - A builds the EXT port, the save window and the NV protocol (WP3a, WP10).
  - B replaces all three with R2.
- So decision 3 can be taken in two steps without lost work:
  1. Now: R1 + R3, and WP3a's clock, gate and registers. Measure them.
  2. Then: A or B/C/D', before WP3a's EXT port and save window.
- Alex should see this as a choice of its own, beside A-E.

**I4. The options table lacks an option, names no TC machine, and overstates B at the low end.**
- **Missing: MSX1 plus MSX2/2+ with a WD2793 or no disk, as two bitstreams.** This is D without its TC bitstream.
  - It covers 244 machines and needs R1-R3 but no R4. That saves R4's L and L-XL packages and the third core id.
  - It fits at low and middle (2.8k / 1.3k under). At the high end it is 0.2k over, and L3 closes that. 44 tiles.
  - It is the first part of both B and D: the TC bitstream can follow later.
- **Name the 8 TC machines:** Panasonic FS-A1F, FS-A1FM, FS-A1FX, FS-A1WX, FS-A1WSX; Sanyo PHC-70FD, PHC-70FD2; Al Alamiah AX370.
  - These are the XMLs that name TC8566AF, without FS-A1ST and FS-A1GT.
  - They include Panasonic's MSX2+ line. That is what R4's TC face (L-XL) buys.
- **Dominance:** "B is the best in function at every point" fails at the low end. There C, the same work, gives all 252 in one
  bitstream without a lossy lever. Write instead: "B and C are one piece of work; the measured total decides one bitstream (C) or two
  (B)".

**I5. With N6, the debug build no longer fits.**
- Every figure assumes the JTAG debug master off. A build with it is 1.0k LUT and 4 RAMB18 larger.
  - B's MSX2/2+ bitstream with JTAG: 0.25k over at the middle (tiles 42 of 43, which fits).
  - A with L5 and JTAG: 0.75k over.
- So the shipping configuration cannot carry the trxdbg console, the statistics or `msx_jrd`. Bringing the full bitstream up on the board
  needs a reduced debug variant: the board checks of S4/S7/S15 and risk 7 read over JTAG.
- The N6 question in section 8 should say this, not only "nothing lost for the user".

**I6. The timing risk is in the host, not at 21.477 MHz.**
- The published flat build (`timing.rpt`, Intra Clock Table):
  - `cpu_mmcm` (100 MHz): WNS +0.084 ns, at 40.6 % LUT.
  - `pix_mmcm`: +0.532 ns.
  - `msx_clk` has a 46.6 ns period.
- Every option ends at 81-88 %. The only precedent at 87 % closed with +0.039 ns.
- Fix: name this in section 7, risk 1. The remedy would be a floorplan or host changes, not LUT levers.

## Minor

- **M1. The N1 text is wrong in two places.**
  - The register file stays in flip-flops because of the all-pairs read `DOR`, not because of a second write port (B1).
  - "807 -> 447-454 + 32 LUTRAM, the rest stays" (`msx.md:324`, design `:744`) does not match the report.
    - The register file is 680 (648 + 32) alone, and 423-431 (391-399 + 32) together with N2.
    - TV80's own logic did not stay: -76 LUT and -44 FF.
- **M2. 6.1 (`:522`) compares unlike figures.** It sets the measured N1-N5 (1.2-1.8k OOC) against the N1-N6 estimate (2.0-3.1k). With N6,
  the measurement is 2.1-2.7k flat: the low end of the estimate, not below it.
- **M3. L5 (`:789`): the conclusion holds, the evidence is wrong.**
  - In `msx2_wd_noflash`, `memory_upload` keeps all its FF (2,092) and its LUTRAM (216). So `ram_flash` and the `flash_area` registers stay.
  - `nvram` loses only 26 FF. `fl_map` stays, because it is also loaded from the saved image (`nvram.sv:447`).
  - What goes is the flash write addressing: `fl_we_q`/`fl_addr_q` (28 FF), the four `fl_off`/`fl_chip`/`fl_hit`/`fl_blk` paths
    (`:110-127`) and the `fl_map` set decode (`:278-281`). Vivado books part of it under `memory_upload`, because the comparators read its
    `flash_area` registers.
  - All of it is fed only by the flash engine's write (`msx_system.sv:337-356,463-465`), so it is flash-only.
  - A build without flash types removes more: the ascii16x/kuc mappers, `fl_map` and the NV flash image. So ~1.5k is not optimistic.
    Correct the text.
- **M4. The "minimal lossy sets" (`:804-811`) are not the smallest by count.**
  - `msx1` at the middle: L7 alone (0.86k under).
  - `msx1` at the high end: L5 + L7 (0.88k under) or L3 + L7 (even).
  - Either label the column "fewest without the disk" or list these.
- **M5. E (`:874`) counts L7 twice for the loader.** It uses L7 at 2,139 beside R1, but after R1 L7 is ~2.0k (`:791`). The margins are
  0.93k at the middle and 0.1k at the high end, not 1.1k and 0.24k.
- **M6. R4 (`:831`) does not add up.** "Both FDCs: 4,964 -> 1.9-2.8k" is more than the two single faces together (0.7-1.0k + 1.0-1.5k =
  1.7-2.5k), although both faces share one buffer and one sector service. Either the single faces are optimistic, or "both" is pessimistic
  by at least 0.2-0.3k, in which case B and C are better by that much. Reconcile them.
- **M7. R1 (`:828`), "0.6k-1.2k left", does not say what moves the ROM bytes.** The copy engine of 3.4 is shell logic that the shell table
  does not hold. The app window needs WP3b's new map. Count one of the two.
- **M8. L2 (`:677`): its -4 RAMB18 are gone after N3.** `full_nl` and `msx2_wd_nl` both have 8 RAMB18.
- **M9. N5 (`:664`, `msx.md:324`): the lever does not make units 2-3 "not ready".**
  - It leaves `readyv` as upstream has it (`{4{READYn}}`, `msx/devices/tc8566af.sv:131`).
  - It answers a seek on units 2 and 3 with a seek error (`seek_errv = 1`).
  - Describe it as built. S15 should show that the Panasonic ROM never addresses US 2/3.
- **M10. The N4 TC fix (`:776-779`) leaves one difference to a real drive.** With MF = 0, FORMAT writes MFM. An FM read of a track the
  program has just formatted in FM is then refused, where a real drive reads it. Rare; record it in the TC bench as a known difference.
- **M11. Section 9, WP4 (`:946`): "18 lever variants" is wrong.** There are 15 lever variants. With the 3 bases, `variants.tcl` has 18
  entries, and with `full` the run makes 19 syntheses.
- **M12. Two comments are stale** (Alex's rule: fix them in the same change).
  - `test_vendor.cc:421` says "18 copies". There are 20 copies, 40 files.
  - `variants.tcl:8-9` says "measure/lever/*.sv ... for the levers N1, N2, N4, N5". The two `.v` copies of N3 are missing.
- **M13. The measurement now costs most of every builder run that moves the key.**
  - In run 50237961125, Vivado ran from 06:15 to 07:00.
  - The OOC loop took about 32 min, the flat flow about 6, the host passes about 8.
  - After decision 3, put the loop and the host passes behind an environment switch, or keep them on purpose.
- **M14. The guard "no `measure/` file in the `rtl` list" runs only locally.**
  - It is in `sim/lint.sh` (`:65-66`), which CI does not call (`ci/lint.sh` has no reference to it). `test_vendor.cc` checks the lever
    diffs, but not the list.
  - Today this is harmless, because `msx_top` is outside the flat design. From WP3a on it is not.
  - Fix: add the check to `test_vendor.cc`, which CI runs. `ci/` is upstream's, and the fork does not edit it.

## What holds

- **All 19 OOC rows and the 4 host-switch rows** of 6.5.2 and `msx.md` 5 equal the `=== VARIANT` and `=== HOSTSWITCH` lines of `vivado.log`.
  The flat breakdown equals the post-route hierarchy: `layer2` 631 = `jrd` 226, `pixw` 169, `video` 140, own 47, `regs` 47, clock loads 3.
  So do 14,051 -> 13,236 (815 LUT, 5.8 %), `jtag_dbg` 674 -> 665, and `con_ring` 121 -> 18 with -4 RAMB18.
- **Each lever copy holds its lever and nothing else.**
  - Regenerated diffs equal the committed `.diff` for `tv80_reg`, `msx_cpu`, `fdc`, `IKAOPLL_op` and `jt49_exp`.
  - The TC lever against `rtl/patched/tc8566af.sv` differs only in its header, MF <= 1 (at reset and in 5 command groups), and `hds2`/`hds3`
    replaced by constants.
  - The drop and add lists match their labels; the counts in the log agree.
- **The host-switch passes are sound.**
  - They are synthesis only: `TRX_STOP=synth` returns before `opt_design`.
  - Each pass writes into its own build directory, after `write_bitstream` (log `:52268` comes before `:52312`).
  - Only the defines differ: NO_JTAG_DBG and/or NO_NET (log `:48700`, `:52534`, `:55435`, `:58173`). `core.toml` has `features = "jtag"`
    and `defs = ""`, so nothing else is dropped. The environment is restored afterwards.
- **The published bitstream is unchanged.** `msx.bit` differs from the two earlier entries only at bytes 101-107 (the header date), 240-241
  (USR_ACCESS TIMESTAMP, `blocks/host/pins.xdc:175`) and 1742990-93 (the CRC).
- **Nothing of `measure/` can reach it.**
  - The flat flow reads only `$cdir/*.xdc` at the top level, and the `rtl` list (`sim/lint.sh` step 1 checks that it holds no `measure/`
    path; see M14).
  - `msx_top` is not instantiated in the flat design.
  - The OOC projects are in-memory and closed.
- **N2 keeps the behaviour of every in-scope machine.** MULUB/MULUW are decoded only with `R800_mode` (`tv80_mcode.sv`). `R800_mode` is
  1 only for an R800 or OCM CPU, both out of scope.
- **N4 WD keeps the behaviour.** None of the 258 XMLs names `density`. `deviceParams.json` defaults it to 0 = MFM, and
  `wd2793.sv:24,66,211` wires it to DDEN.
- **The N4 TC gap is confirmed, and the fix fits it.**
  - The lever reads an FM command as MFM and returns the data.
  - Upstream returns the data FM-modulated (`receive.sv`).
  - A real drive gives IC = 01 and MA after two index holes.
  - The two-index timeout exists per command group (`rtl/patched/tc8566af.sv:1236-1256`, `:1877`).
- **The arithmetic is right.** Recomputed: f 0.92/0.96/1.00 with the shell 1,619/2,569/3,519 (gross 2,250..4,150 - 631), and every cell of
  the 6.5.1 table and of "After the measured levers" (e.g. `msx1_nl` -375/1,194/2,762, 80 % +2,370). Also N6 = -1.0k (1,061 x 0.942).
  So are "What step 4 reaches" (R1-R3 5,245 + 350 shell; MSX2/2+ both FDCs 21,648 -> -2.3k/-0.8k/+0.7k; all 252 -1.4k/+0.2k/+1.7k), and
  every fit cell of 6.5.4 apart from M5.
- **The block RAM figures are right.** 43 / 47 / 51 certain (50/52/54 paired); 49 / 47 with N3 (N3 saves 2 tiles, 4 in `full`); `msx1` 28;
  R3 44, R2-R4 42, L7 45, D 44, E 45.
- **R1-R4 are plausible against the measured blocks.**
  - R3 fits the L6 stub (-636 for the whole keyboard; R3 keeps a matrix).
  - R2 removes `nvram` (1,613 + 201) nearly whole.
  - R1's remainder fits a register file over `memory_upload`'s 2,092 FF of tables plus its 216 LUTRAM lookups (M7 aside).
  - R4's faces are new designs and have no anchor in this tree. Only their measurement will tell.

## What Alex should know

- "Fits" in the table means "no bigger than the largest design that ever routed here" (87 %, with 0.04 ns to spare). Only MSX1 with R1-R3 lands under the 80 % line (74 %); B's MSX2/2+ lands at 85 %, C at 88 %.
- B's spare at the middle (0.8k LUT) is about the size of the uncertainty of its four rewrites, none of which exists yet. If they come in at the low end of their estimates, B is even.
- One lever counted as free (N1, the CPU registers) breaks the OUTI/INI flags as measured. Fixed, it saves about 0.1k less. The choice does not hinge on it.
- R1 (+R3) is part of nearly every option. Building and measuring them first, then choosing between A and B, loses no work, as long as the save path waits.
- Without the JTAG debug master (N6) the shipped bitstream has no debug console, and a debug build of the full MSX2/2+ no longer fits.
- The host's 100 MHz logic has 0.08 ns slack at 40 % fill today. At 85 %, timing is a real risk, whatever the MSX's own clock.
- Missing from the table: MSX1 + MSX2/2+ without the 8 TC machines (Panasonic FS-A1F/FM/FX/WX/WSX, Sanyo PHC-70FD/FD2, AX370). That is 244 machines, needs no disk rewrite, and has 1.3k spare at the middle.
- B costs roughly 9-20 agent sessions of rewrites before its MSX2/2+ bitstream can be measured at all.
