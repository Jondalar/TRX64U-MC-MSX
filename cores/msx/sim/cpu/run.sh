#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP5 (docs/specs/msx-architecture.md 6.5.2, 9): the patched CPU against the vendored one, every clock.
#   ref   the vendored TV80a, TV80, TV80_mcode, TV80_Reg (R800_MULU 1, as msx_cpu instantiates it), TV80 with the X/Y correction of IN r,(C), LD A,I, LD A,R (ref_fix.py)
#   n1    the patched tv80.sv and tv80_reg.sv (N1 fixed: the register file as a RAM, a second RAM set for the M1 copy), R800_MULU 1
#   n1n2  the same with R800_MULU 0 (N2; msx_cpu ties R800_mode to 0, the bench does too)
#   ctl   the control: n1 with the M1 copy tied to 0 (what the lever run measured: DOR = '0); it must NOT equal ref
# Every image (sim/cpu/gen_prog.py: a directed part, a sweep over a slice of the opcode tables, random bytes) runs with random WAIT, INT, NMI and port data
# (tb_cpu.sv). ref and the candidates must print the same hash at every checkpoint; the coverage lines must show that the sweep ran what it claims.
# +r800=1 runs n1 against ref with R800_mode set (N1 does not depend on it). Needs verilator 5.x and python3. Run from anywhere:  cores/msx/sim/cpu/run.sh [cycles]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CORE="$(cd "$HERE/../.." && pwd)"
V="$CORE/vendor/msx_mister/rtl/peripheral/CPU"
P="$CORE/rtl/patched"
CYCS="${1:-1500000}"      # clocks of a sweep image (directed part + slice + the final EI / HALT loop with interrupts)
CYCW=600000               # clocks of the directed-only and the random-byte images
W="$(mktemp -d "${TMPDIR:-/tmp}/msx-cpu.XXXXXX")"
trap 'rm -rf "$W"' EXIT
command -v verilator > /dev/null || { echo "cpu/run.sh: no verilator on the PATH"; exit 2; }
fails=0
ok()  { echo "pass  $*"; }
bad() { echo "FAIL  $*"; fails=$((fails + 1)); }

mkdir -p "$W/ctl"
cp "$P/tv80_reg.sv" "$W/ctl/tv80_reg.sv"
python3 -I - "$W/ctl/tv80_reg.sv" <<'PY' || { echo "cpu/run.sh: the control could not be made"; exit 2; }
import re, sys
p = sys.argv[1]
t = open(p).read()
n = 0
for k in range(3):
    t, c = re.subn(r"assign DOS%d = \{CopyH\[AddrS%d\], CopyL\[AddrS%d\]\};" % (k, k, k), "assign DOS%d = 16'd0;" % k, t)
    n += c
if n != 3:
    raise SystemExit("the M1 copy reads of tv80_reg.sv are not as the control expects")
open(p, "w").write(t)
PY

build() {   # build <name> <MULU> <files...>
  local name="$1" mulu="$2"; shift 2
  verilator --binary --timing -sv --top-module tb -GMULU="$mulu" -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN -Wno-PINMISSING \
    --Mdir "$W/$name" -o "sim_$name" "$@" "$HERE/tb_cpu.sv" > "$W/$name.build.log" 2>&1 || { tail -20 "$W/$name.build.log"; bad "verilator build of $name"; return 1; }
}
mkdir -p "$W/reffix"; python3 -I "$HERE/ref_fix.py" "$V/tv80.sv" "$W/reffix/tv80.sv" || exit 2
build ref  1 "$V/tv80a.sv" "$V/tv80_alu.sv" "$W/reffix/tv80.sv" "$V/tv80_mcode.sv" "$V/tv80_reg.sv" || exit 1
build n1   1 "$V/tv80a.sv" "$V/tv80_alu.sv" "$P/tv80.sv" "$P/tv80_mcode.sv" "$P/tv80_reg.sv" || exit 1
build n1n2 0 "$V/tv80a.sv" "$V/tv80_alu.sv" "$P/tv80.sv" "$P/tv80_mcode.sv" "$P/tv80_reg.sv" || exit 1
build ctl  1 "$V/tv80a.sv" "$V/tv80_alu.sv" "$P/tv80.sv" "$P/tv80_mcode.sv" "$W/ctl/tv80_reg.sv" || exit 1

run() {     # run <name> <image> <seed> <extra plusargs...>  -> $W/<name>.<tag>.out
  local name="$1" img="$2" seed="$3" tag="$4"; shift 4
  "$W/$name/sim_$name" +hex="$img" +seed="$seed" +cycles="$CYC" "$@" > "$W/$name.$tag.out" 2>&1
}
first_diff() {  # first_diff <image> <seed> <name> <extra>: the first clock where the trace of ref and <name> differ
  local img="$1" seed="$2" name="$3"; shift 3
  run ref "$img" "$seed" trc +trace="$W/ref.trace" "$@"; run "$name" "$img" "$seed" trc +trace="$W/$name.trace" "$@"
  cmp -s "$W/ref.trace" "$W/$name.trace" && echo "      (the traces are equal)" || diff "$W/ref.trace" "$W/$name.trace" | head -4
}

# what the levers remove is dead for the machines in scope; from the code (the bench above proves the rest):
#  N1 drops TV80_Reg's DIR load (DIRSet): msx_cpu raises it only as swap = r800_sel != r800_active, and r800_sel is the S1990 stub's r800
grep -q "assign r800 = 1'b0;" "$CORE/rtl/stub/dev_s1990.sv" && grep -q "\.r800_sel  (turbor_r800)" "$CORE/vendor/msx_mister/rtl/msx.sv" && grep -q "r800_active <= r800_sel" "$CORE/vendor/msx_mister/rtl/msx_cpu.sv" \
  && ok "N1: DIRSet never fires (swap needs r800_sel != r800_active, r800_sel is the S1990 stub's constant 0, r800_active starts 0 and follows r800_sel)" || bad "N1: the S1990 stub or the swap logic is not as the lever assumes"
#  N4 WD ties the WD2793's density pin to MFM: no machine definition or extension of the pack names a density
if grep -rqs 'density' "$CORE/app/data/msx_mister/tools/CreateMSXpack/Computer" "$CORE/app/data/msx_mister/tools/CreateMSXpack/Extension"; then bad "N4: a machine definition sets a density"
else ok "N4: no machine definition or extension of the pack sets a density (the device parameter defaults to 0 = MFM)"; fi
total=0
for slice in 0 1 2 3 4; do
  for seed in 1 2; do
    img="$W/img_${slice}_${seed}.hex"
    case "$slice" in 3|4) CYC=$CYCW;; *) CYC=$CYCS;; esac
    python3 -I "$HERE/gen_prog.py" "$slice" "$seed" "$img" || { bad "gen_prog.py $slice $seed"; continue; }
    tag="s${slice}_${seed}"
    run ref "$img" "$seed" "$tag"
    refsum="$(grep -E '^(CK|END) ' "$W/ref.$tag.out")"
    [ -n "$refsum" ] || { bad "ref slice $slice seed $seed printed no checkpoint"; tail -5 "$W/ref.$tag.out"; continue; }
    for cand in n1 n1n2; do
      run "$cand" "$img" "$seed" "$tag"
      if [ "$(grep -E '^(CK|END) ' "$W/$cand.$tag.out")" = "$refsum" ]; then total=$((total + 1))
      else bad "$cand differs from ref: slice $slice seed $seed"; first_diff "$img" "$seed" "$cand"; fi
    done
    # N1 in R800 mode (the register file does not depend on it); N2 is not in this pair (it ties R800_mode to 0)
    run ref "$img" "$seed" "${tag}_r8" +r800=1; run n1 "$img" "$seed" "${tag}_r8" +r800=1
    if [ "$(grep -E '^(CK|END) ' "$W/ref.${tag}_r8.out")" = "$(grep -E '^(CK|END) ' "$W/n1.${tag}_r8.out")" ]; then total=$((total + 1))
    else bad "n1 differs from ref with R800_mode: slice $slice seed $seed"; fi
    # the control must differ (only where the image does block I/O or MEMPTR users, which every slice does in its directed part)
    run ctl "$img" "$seed" "$tag"
    if [ "$(grep -E '^(CK|END) ' "$W/ctl.$tag.out")" = "$refsum" ]; then bad "control: the M1 copy tied to 0 equals ref on slice $slice seed $seed"
    else ok "control: the M1 copy tied to 0 differs from ref on slice $slice seed $seed"; fi
    # the flags, B, HL and MEMPTR of every block I/O instruction of the patched CPU (n1n2: the CPU of the build) against a model of openMSX's CPUCore; the control must fail it
    run n1n2 "$img" "$seed" "${tag}_bio" +bio=1; run ctl "$img" "$seed" "${tag}_bio" +bio=1
    anyop=""; [ "$slice" = 4 ] && anyop="--any"
    if python3 -I "$HERE/bio_check.py" "$W/n1n2.${tag}_bio.out" $anyop > "$W/bio.txt" 2>&1; then ok "slice $slice seed $seed: $(cat "$W/bio.txt")"; else cat "$W/bio.txt"; bad "slice $slice seed $seed: block I/O against openMSX"; fi
    if [ "$slice" = 4 ]; then :      # random bytes may hold no block I/O at all: no control there
    elif python3 -I "$HERE/bio_check.py" "$W/ctl.${tag}_bio.out" $anyop > "$W/bio_ctl.txt" 2>&1; then bad "control: the M1 copy tied to 0 passes the block I/O check (slice $slice seed $seed)"
    else ok "control: the M1 copy tied to 0 fails the block I/O check (slice $slice seed $seed): $(tail -1 "$W/bio_ctl.txt")"; fi
    case "$slice" in 0|1|2)   # the OUTI / JR NZ loop of the directed part ends with the patched CPU and never with the control: the sweep behind it runs only with the first
      rb="$(grep -E '^COV ' "$W/n1n2.$tag.out" | awk '{s = 0; for (i = 3; i <= NF; i += 2) s += $i; print s}')"; cb="$(grep -E '^COV ' "$W/ctl.$tag.out" | awk '{s = 0; for (i = 3; i <= NF; i += 2) s += $i; print s}')"
      if [ "$rb" -gt 400 ] && [ "$cb" -lt 100 ]; then ok "an OUTI / JR NZ loop ends: the patched CPU reaches the sweep behind it ($rb opcodes run), the control stays in the loop ($cb)"
      else bad "the OUTI / JR NZ loop: patched CPU $rb opcodes run, control $cb"; fi;; esac
    for f in COV EVT; do grep -E "^$f " "$W/ref.$tag.out" | sed "s/^/      slice $slice seed $seed  /"; done
  done
done
ok "$total candidate runs print the same hash as the vendored CPU at every checkpoint ($CYCS clocks each for the sweeps, $CYCW for the directed and the random images)"
# the union over the slices is what counts; the best single slice shown for the record
covmax() { cat "$W"/ref.s*.out | grep -E '^COV ' | awk -v k="$1" '{for (i = 2; i < NF; i += 2) if ($i == k && $(i + 1) > m) m = $(i + 1)} END {print m + 0}'; }
cb=$(covmax cb); ed=$(covmax ed); dd=$(covmax dd); fd=$(covmax fd); base=$(covmax base); ddcb=$(covmax ddcb); fdcb=$(covmax fdcb)
echo "      coverage (best slice): base $base cb $cb ed $ed dd $dd fd $fd ddcb $ddcb fdcb $fdcb"
if [ "$cb" -ge 256 ] && [ "$ddcb" -ge 256 ] && [ "$fdcb" -ge 256 ] && [ "$ed" -ge 256 ] && [ "$base" -ge 240 ] && [ "$dd" -ge 240 ] && [ "$fd" -ge 240 ]; then
  ok "the sweep runs every CB, ED, DDCB and FDCB opcode and nearly every base, DD and FD opcode"
else bad "the coverage of the sweep is short of the tables"; fi
if [ "$fails" -eq 0 ]; then echo "cpu/run.sh: green"; else echo "cpu/run.sh: $fails check(s) FAILED"; exit 1; fi
