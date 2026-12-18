#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP-R4a equivalence bench (9.2): the vendored WD2793 + fdd (the patched N4 copies, MFM) against msx_wdface + msx_secbuf, every command, both drives, every style.
#   cores/msx/sim/fdc/run.sh [styles...]      default: all of 0..6 (style 0 runs every case, the others the register-level ones). NIGHT MODE ONLY: it runs Verilator
#   models of ~200 M clocks. Needs verilator 5.x and python3. Controls (must FAIL): the new side with another image, and two different cases against each other.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; CORE="$(cd "$HERE/../.." && pwd)"; V="$CORE/vendor/msx_mister/rtl"; P="$CORE/rtl/patched"
W="$(mktemp -d "${TMPDIR:-/tmp}/msx-fdc.XXXXXX")"; trap 'rm -rf "$W"' EXIT
STYLES="${*:-0 1 2 3 4 5 6}"
fails=0; ok() { echo "pass  $*"; }; bad() { echo "FAIL  $*"; fails=$((fails + 1)); }
cases="$(python3 -I "$HERE/gen.py" "$W/c")"
M="$V/peripheral/FDD"; D="$V/peripheral/FDC"
verilator --binary --timing -O1 -sv --top-module tb_fdc -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN -Wno-PINMISSING -Wno-TIMESCALEMOD \
  --Mdir "$W/obj" -o sim_fdc \
  "$P/fdc_package.sv" "$CORE/rtl/msx_package.sv" "$CORE/rtl/msx_ram.sv" \
  "$D/modem/mfmdem.sv" "$D/modem/fmdem.sv" "$D/modem/mfmmod.sv" "$D/modem/fmmod.sv" \
  "$P/wd279x_demodulator.sv" "$P/wd279x_modulator.sv" "$D/WD279x/wd279x.sv" "$D/WD279x/wd279x_command_I.sv" "$D/WD279x/wd279x_command_II.sv" "$D/WD279x/wd279x_command_III.sv" "$D/WD279x/wd279x_command_IV.sv" \
  "$M/clockEnabler.sv" "$M/motor.sv" "$M/track.sv" "$P/transmit.sv" "$P/receive.sv" "$M/track_buffer.sv" "$M/fdd.sv" "$V/msx/devices/wd2793.sv" \
  "$CORE/rtl/own/msx_secbuf.sv" "$CORE/rtl/own/msx_wdface.sv" "$HERE/tb_fdc.sv" > "$W/build.log" 2>&1 || { tail -30 "$W/build.log"; echo "fdc/run.sh: the build failed"; exit 2; }
run() {  # run <kind> <style> <case> <ro>
  "$W/obj/sim_fdc" +kind="$1" +style="$2" +ro="$4" +script="$W/c/$3.txt" +log="$W/$1.$2.$3.$4.log" +img="$W/c/img.hex" +dump="$W/$1.$2.$3.$4.img" > "$W/$1.$2.$3.$4.out" 2>&1
}
for s in $STYLES; do
  list="$cases"; [ "$s" != 0 ] && list="restore seek readsec writesec readaddr force notready"
  for c in $list; do
    run 0 "$s" "$c" 0; run 1 "$s" "$c" 0
    if python3 -I "$HERE/compare.py" "$W/0.$s.$c.0.log" "$W/1.$s.$c.0.log" "$W/0.$s.$c.0.img" "$W/1.$s.$c.0.img"; then ok "style $s: $c"; else bad "style $s: $c"; fi
  done
done
# write protect: a write ends with status bit 6 on both sides, the image untouched
run 0 0 writesec 1; run 1 0 writesec 1
python3 -I "$HERE/compare.py" "$W/0.0.writesec.1.log" "$W/1.0.writesec.1.log" "$W/0.0.writesec.1.img" "$W/1.0.writesec.1.img" && ok "read only: writesec" || bad "read only: writesec"
# controls: they must fail
if python3 -I "$HERE/compare.py" "$W/0.0.readsec.0.log" "$W/1.0.readsec.0.log" "$W/0.0.writesec.0.img" "$W/1.0.readsec.0.img" > /dev/null; then bad "control: a differing image passed"; else ok "control: a differing image fails"; fi
if python3 -I "$HERE/compare.py" "$W/0.0.readsec.0.log" "$W/1.0.readaddr.0.log" > /dev/null; then bad "control: another case passed"; else ok "control: another case fails"; fi
[ "$fails" -eq 0 ] && echo "fdc/run.sh: all pass" || echo "fdc/run.sh: $fails FAIL"
exit "$fails"
