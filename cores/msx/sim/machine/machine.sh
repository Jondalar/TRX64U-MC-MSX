#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP6 of the MSX core (docs/specs/msx-architecture.md 9.2, S2): the machine bench. msx_top, the RTL list of core.toml as it is (layer2's own .v files left out, as
# sim/lint.sh does), in Verilator with an ideal memory (tb_machine.cpp: the three system-memory channels answer from a flat array, the DDR2 staging side from
# another; no DDR2, no cache). A machine is loaded the way the vendored loader does it (memory_upload.sv, index 6 and 1 download events) from the pack that the
# app's writer (app/lib/msxpack.cc, WP8) makes: the bench links that very file. Until WP-R1 exists this is the only load path; R1 adds its own (tables written by the
# app), and S2 must then give the same hashes (open: msx.md section 5, WP-R1).
#
#   L1  C-BIOS MSX1, MSX2, MSX2+ (EU) to their logo; the SHA-1 of the whole frame (every pixel of every line that VDP gives DE) after N frames is compared with
#       expected.txt. The logo is static: frames 100 and 110 must be equal (MSX1 holds it from frame 20), and the MSX2 logo is animated before, so its frame 50
#       must differ from frame 100 (the hash tells frames apart). expected/*.png are the pictures the three hashes belong to: look at them, then trust the hash.
#   L2  our Z80 test program (z80gen.py: ROM and expected signature, from an independent model of the Z80, z80model.py) takes C-BIOS's main ROM place in the MSX1
#       pack and runs on the machine; the record it writes into the RAM must equal the expected signature (header and the CRC-32 of every group)
#   L3  controls, on a second model in which one copy of a vendored CPU file differs: DAA adds 7 where it adds 6 (tv80_alu.sv), INI/OUTI set H = 0 (tv80.sv). A short
#       program of the same generator (the groups daa, alu_B, ini_ind, inir_indr, outi_outd, otir_otdr, ctrl_flow) passes on the model as it is and must fail, in exactly the
#       groups of that instruction, on the mutant
#
#   sim/machine/machine.sh [--quick] [--png <dir>] [--update]
#     --quick   what CI runs (app/tests/test_machine.cc): the MSX1 logo at frame 30 (static from frame 20), the short program on the model and the mutant;
#               about 2 minutes. Without it: the three logos at frames 50/100/110 and the whole program; about 6 minutes on a laptop (the three logo runs and the program
#               run side by side when JOBS allows)
#     --png     write the hashed logo frames there as PNG
#     --update  print the lines that expected.txt holds for what was measured (to review and paste), do not compare
# Needs verilator (5.x), a C++ compiler, python3. Cache: build/msx/machine (MSX_MACHINE_CACHE overrides); JOBS: parallel compile and runs.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CORE="$(cd "$HERE/../.." && pwd)"
ROOT="$(cd "$CORE/../.." && pwd)"
CACHE="${MSX_MACHINE_CACHE:-$ROOT/build/msx/machine}"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)}"
quick=0; png=""; update=0
while [ $# -gt 0 ]; do
  case "$1" in
    --quick) quick=1 ;;
    --png) png="$2"; shift ;;
    --update) update=1 ;;
    *) echo "usage: machine.sh [--quick] [--png dir] [--update]"; exit 2 ;;
  esac
  shift
done
command -v verilator > /dev/null || { echo "machine.sh: no verilator on the PATH"; exit 2; }
mkdir -p "$CACHE"
CACHE="$(cd "$CACHE" && pwd)"
V="$CORE/vendor/msx_mister/rtl"
ROMS="$CORE/app/data/msx_mister/tools/CreateMSXpack/ROM/cbios"
DB="$CORE/app/data/msx_mister/tools/CreateCRC/vampier.db"
EXP="$HERE/expected.txt"
fails=0
ok()  { echo "pass  $*"; }
bad() { echo "FAIL  $*"; fails=$((fails + 1)); }
t_start=$SECONDS

# ---- the list, as sim/lint.sh makes it
python3 -I - "$ROOT" > "$CACHE/list" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/tools")
import trx64cfg
for f in trx64cfg.core("msx")["rtl"]:
    if not (f.startswith("rtl/") and f.endswith(".v") and "/" not in f[len("rtl/"):]):
        print(f)
PY
[ -s "$CACHE/list" ] || { echo "machine.sh: no rtl list"; exit 2; }
# The first mode of the bench loads with the vendored memory_upload (the define keeps it when WP-R1's msx_system has both loaders), whose files WP-R1 takes out of the list:
# the bench adds them itself (a file that is in the list already is not added twice)
for extra in rtl/patched/memory_upload.sv vendor/msx_mister/rtl/lib/crc32.sv; do grep -qx "$extra" "$CACHE/list" || echo "$extra" >> "$CACHE/list"; done
sed "s|^|$CORE/|" "$CACHE/list" > "$CACHE/files"

# build_model <dir> <file list>: Verilator, then the C++ of the bench
build_model() {
  local dir="$1" files="$2"
  mkdir -p "$dir"
  # shellcheck disable=SC2046
  verilator --cc --exe --build -j "$JOBS" -sv --top-module msx_top -Wno-fatal -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN \
    -O2 --x-assign fast --x-initial fast -DMSX_UPSTREAM_LOADER \
    "-DMSX_KBD_MEM=\"$CORE/rtl/gen/kbd.mem\"" "-DMSX_KBD_PC_MEM=\"$CORE/rtl/gen/kbd_pc.mem\"" \
    --Mdir "$dir" -CFLAGS "-std=gnu++17 -I$CORE/app/lib -O2" $(cat "$files") "$HERE/tb_machine.cpp" "$CORE/app/lib/msxpack.cc" -o tb_machine > "$dir/build.log" 2>&1 \
    || { tail -20 "$dir/build.log"; return 1; }
}
# run <model dir> <log> args...: tb_machine; the loader's own prints (BLOCK ..., CONFIG ...) are dropped
run() {
  local dir="$1" log="$2"; shift 2
  "$dir/tb_machine" --rom-dir "$ROMS" --db "$DB" "$@" 2> "$log.err" | grep -E '^(loaded|released|frame|signature|table|state|done|error)' > "$log"
}
field() { awk -v k="$1" -v n="$2" '$1 == "frame" && $2 == k { print $n }' "$3"; }

echo "== building the model ($(wc -l < "$CACHE/files" | tr -d ' ') files, $JOBS jobs)"
build_model "$CACHE/obj" "$CACHE/files" && ok "msx_top with ideal memory built (tb_machine)" || { bad "the model does not build"; exit 1; }

# ---- the programs
python3 -I "$HERE/z80gen.py" --rom "$CACHE/z80.rom" --sig "$CACHE/z80.sig" || { bad "z80gen.py"; exit 1; }
SHORT="daa,alu_B,ini_ind,inir_indr,outi_outd,otir_otdr,ctrl_flow"
python3 -I "$HERE/z80gen.py" --groups "$SHORT" --rom "$CACHE/z80s.rom" --sig "$CACHE/z80s.sig" || { bad "z80gen.py --groups"; exit 1; }
exp() { awk -v k="$1" '$1 == k { $1 = ""; sub(/^ /, ""); print }' "$EXP"; }
sig_line() { sed -n '1s/^signature //p' "$1"; }

# ---- L1, L2: runs side by side
LOGO_HASH="50,100,110"
declare -a pids=()
if [ -n "$png" ]; then mkdir -p "$png/msx1" "$png/msx2" "$png/msx2plus"; fi
if [ "$quick" = 1 ]; then
  run "$CACHE/obj" "$CACHE/logo1" --machine "C-BIOS/MSX - C-BIOS EU" --frames 30 --hash 30 ${png:+--ppm "$png/msx1"} &
  pids+=($!)
else
  run "$CACHE/obj" "$CACHE/logo1" --machine "C-BIOS/MSX - C-BIOS EU" --frames 110 --hash "$LOGO_HASH" ${png:+--ppm "$png/msx1"} &
  pids+=($!)
  run "$CACHE/obj" "$CACHE/logo2" --machine "C-BIOS/MSX2 - C-BIOS EU" --frames 110 --hash "$LOGO_HASH" ${png:+--ppm "$png/msx2"} &
  pids+=($!)
  run "$CACHE/obj" "$CACHE/logo3" --machine "C-BIOS/MSX2+ - C-BIOS EU" --frames 110 --hash "$LOGO_HASH" ${png:+--ppm "$png/msx2plus"} &
  pids+=($!)
fi
if [ "$quick" = 1 ]; then
  run "$CACHE/obj" "$CACHE/z80" --machine "C-BIOS/MSX - C-BIOS EU" --rom cbios_main_msx1_eu.rom="$CACHE/z80s.rom" --sig --max-clk 120000000 &
else
  run "$CACHE/obj" "$CACHE/z80" --machine "C-BIOS/MSX - C-BIOS EU" --rom cbios_main_msx1_eu.rom="$CACHE/z80.rom" --sig --max-clk 400000000 &
  pids+=($!)
  run "$CACHE/obj" "$CACHE/z80_2" --machine "C-BIOS/MSX2 - C-BIOS EU" --rom cbios_main_msx2_eu.rom="$CACHE/z80.rom" --sig --max-clk 400000000 &
  pids+=($!)
  run "$CACHE/obj" "$CACHE/z80_3" --machine "C-BIOS/MSX2+ - C-BIOS EU" --rom "cbios_main_msx2+_eu.rom=$CACHE/z80.rom" --sig --max-clk 400000000 &
fi
pids+=($!)

# ---- L3: the mutant model, built while the runs go
mkdir -p "$CACHE/mut"
python3 -I - "$CACHE/files" "$CACHE/mut" <<'PY' || bad "a mutation does not apply (the RTL changed under the control)"
import sys, os
files = open(sys.argv[1]).read().split()
out = sys.argv[2]
muts = [("tv80_alu.sv", "DAA_Q = DAA_Q + 9'd6;", "DAA_Q = DAA_Q + 9'd7;"),
        ("tv80.sv", "bio_F[Flag_H] = bio_k[8];", "bio_F[Flag_H] = 1'b0;")]
new = list(files)
for name, a, b in muts:
    hit = [i for i, f in enumerate(files) if os.path.basename(f) == name and a in open(f).read()]
    if len(hit) != 1:
        sys.exit("%s: %d files hold %r" % (name, len(hit), a))
    p = os.path.join(out, name)
    txt = open(files[hit[0]]).read()
    assert txt.count(a) == 1
    open(p, "w").write(txt.replace(a, b))
    new[hit[0]] = p
open(os.path.join(out, "files"), "w").write("\n".join(new) + "\n")
PY
if [ -s "$CACHE/mut/files" ] && build_model "$CACHE/mutobj" "$CACHE/mut/files"; then ok "the mutant model built (DAA adds 7; INI/OUTI clear H)"; else bad "the mutant model does not build"; fi
run "$CACHE/mutobj" "$CACHE/mut_short" --machine "C-BIOS/MSX - C-BIOS EU" --rom cbios_main_msx1_eu.rom="$CACHE/z80s.rom" --sig --max-clk 120000000 || true
run "$CACHE/obj" "$CACHE/good_short" --machine "C-BIOS/MSX - C-BIOS EU" --rom cbios_main_msx1_eu.rom="$CACHE/z80s.rom" --sig --max-clk 120000000 || true

for p in "${pids[@]}"; do wait "$p" || true; done
if [ -n "$png" ]; then
  # shellcheck disable=SC2046
  python3 -I "$HERE/ppm2png.py" $(ls "$png"/*/frame_*.ppm) && rm -f "$png"/*/frame_*.ppm && echo "      pictures: $png/{msx1,msx2,msx2plus}/frame_<n>.png"
fi

# ---- L1 results
check_logo() {   # <name> <log> <frame list for the comparison> <expected key>
  local name="$1" log="$2" key="$3"
  if ! grep -q '^done' "$log" || grep -q '^error' "$log"; then grep -E '^error' "$log" | head -3; bad "$name: the run did not finish"; return; fi
  local pk; pk="$(sed -n 's/^loaded machine .* pack \([0-9]*\) bytes sha1 \(.*\)$/\1 \2/p' "$log" | head -1)"
  local h dims
  if [ "$quick" = 1 ]; then h="$(field 30 4 "$log")"; dims="$(field 30 3 "$log")"; else h="$(field 100 4 "$log")"; dims="$(field 100 3 "$log")"; fi
  if [ "$update" = 1 ]; then echo "logo_$key $dims $h"; echo "pack_$key $pk"; return; fi
  [ "$(exp "logo_$key")" = "$dims $h" ] && ok "$name: the frame is $dims, SHA-1 $h" || bad "$name: frame $dims SHA-1 $h, expected $(exp "logo_$key")"
  [ "$(exp "pack_$key")" = "$pk" ] && ok "$name: the pack of the writer is $pk" || bad "$name: pack $pk, expected $(exp "pack_$key")"
  if [ "$quick" = 0 ]; then
    [ "$(field 100 4 "$log")" = "$(field 110 4 "$log")" ] && ok "$name: the logo is static (frames 100 and 110 are one frame)" || bad "$name: frames 100 and 110 differ"
    [ "$key" = msx1 ] || { [ "$(field 50 4 "$log")" != "$(field 100 4 "$log")" ] && ok "$name: frame 50 differs from frame 100 (the hash tells the animation apart)" || bad "$name: frames 50 and 100 are equal"; }
  fi
}
echo "== L1 C-BIOS to the logo"
check_logo "MSX1" "$CACHE/logo1" msx1
if [ "$quick" = 0 ]; then
  check_logo "MSX2" "$CACHE/logo2" msx2
  check_logo "MSX2+" "$CACHE/logo3" msx2plus
  if [ "$update" = 0 ]; then
    [ "$(field 100 4 "$CACHE/logo2")" = "$(field 100 4 "$CACHE/logo3")" ] && echo "note  the MSX2 and MSX2+ logo frames are the same picture (cbios_logo_msx2.rom and cbios_logo_msx2+.rom draw it alike); the packs, ROMs and start-up frames differ"
  fi
fi

# ---- L2 results
echo "== L2 the Z80 test program"
check_z80() {   # <name> <log>
  local name="$1" zl="$2" zk zexp
  if ! grep -q '^signature' "$zl"; then grep -E '^error' "$zl" | head -3; bad "$name: the program wrote no record"; return; fi
  if [ "$quick" = 1 ]; then zk=z80_short; zexp="$CACHE/z80s.sig"; else zk=z80; zexp="$CACHE/z80.sig"; fi
  if [ "$update" = 1 ]; then echo "$zk $(sig_line "$zexp")"; return; fi
  [ "$(exp "$zk")" = "$(sig_line "$zexp")" ] && ok "$name: the program is the one expected.txt pins (signature of the model: $(sig_line "$zexp"))" || bad "$name: z80gen.py now makes signature $(sig_line "$zexp"), expected.txt pins $(exp "$zk"): a changed program is a decision, then --update"
  if [ "$quick" = 1 ]; then python3 -I "$HERE/z80gen.py" --groups "$SHORT" --check "$zl"; else python3 -I "$HERE/z80gen.py" --check "$zl"; fi && ok "$name: the machine's record equals the model's" || bad "$name: the machine's record differs from the model's"
  echo "      run: $(awk '/^done/ { printf "%d clocks, %.1f s of machine time", $5, $5 / 21477270 }' "$zl")"
}
check_z80 "MSX1" "$CACHE/z80"
if [ "$quick" = 0 ]; then check_z80 "MSX2" "$CACHE/z80_2"; check_z80 "MSX2+" "$CACHE/z80_3"; fi

# ---- L3 results
echo "== L3 controls"
if [ "$update" = 0 ]; then
  python3 -I "$HERE/z80gen.py" --groups "$SHORT" --check "$CACHE/good_short" > /dev/null && ok "the short program passes on the model as it is" || bad "the short program fails on the unmutated model"
  out="$(python3 -I "$HERE/z80gen.py" --groups "$SHORT" --check "$CACHE/mut_short")"
  echo "$out" | sed 's/^FAIL  /      the mutant fails: /'
  if echo "$out" | grep -q '^FAIL  groups that differ: daa, ini_ind, inir_indr, outi_outd, otir_otdr$'; then
    ok "control: DAA wrong fails daa, INI/OUTI with H = 0 fail ini_ind, inir_indr, outi_outd, otir_otdr, and nothing else"
  else bad "the mutant is not caught in exactly those groups"; fi
fi
echo "== $(( SECONDS - t_start )) s, $fails failure(s)"
[ "$fails" -eq 0 ]
