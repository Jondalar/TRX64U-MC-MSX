#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP-R1's equivalence bench (docs/specs/msx-architecture.md 9.5): the vendored memory_upload fed the packs against msx_loader fed by app/lib/msxload.cc, per bitstream package.
#   loader.sh [--quick] [--bitstream 1|2] [--group machines|cart|rom|events|smoke]
# Packages: 1 = MSX1 (MSX_V_OPLL1 MSX_V_NO_TC), 2 = MSX2/2+ (MSX_V_OPLL1). The packs come from the pack writer (app/lib/msxpack.cc) over the ROM files of app/tools/s5_oracle.py
# (cbios: the real C-BIOS ROMs; s0, s1, s2: stand-ins of usual, odd and empty sizes); vampier.db is the vendored one. Cases (tb_loader.cpp): every machine of the table with each variant,
# the cartridge matrix (two slots, all 16 types) on small machines, an FDC cartridge in every machine, ROM cartridges by DB entry (every firmware configuration), plain ROMs by header,
# no DB, no firmware pack, too big, no memory, eject, reload, firmware pack replaced, damaged and synthetic packs. Compared: slot table (64 layout_id x firmware_sw), SRAM lookup, io_device,
# I/O windows, expanders, msx_config, the error code, and from the app's result flash_area, machine_id, rom_crc, the firmware switch, main_ram; the image of system memory byte by byte.
# Controls: `tb_loader --control N` changes one thing on the app's side (1-8 a table entry, 9 machine i against j, 10 a stale DB, 11 the other package's device table, 12 a ROM byte);
# this script runs each and requires red. Run from anywhere; needs verilator, python3, a C++ compiler. Heavy: run niced (`nice -n 20`), --quick for a subset.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; CORE="$(cd "$HERE/../.." && pwd)"; ROOT="$(cd "$CORE/../.." && pwd)"
quick=""; only=""; group=""
while [ $# -gt 0 ]; do case "$1" in --quick) quick="--quick";; --bitstream) only="$2"; shift;; --group) group="--group $2"; shift;; *) echo "usage: loader.sh [--quick] [--bitstream 1|2] [--group G]"; exit 2;; esac; shift; done
W="$(mktemp -d "${TMPDIR:-/tmp}/msx-loader.XXXXXX")"; trap 'rm -rf "$W"' EXIT
for v in cbios s0 s1 s2; do python3 -I "$CORE/app/tools/s5_oracle.py" --variant "$v" --out "$W/roms/$v" > "$W/oracle-$v.log" 2>&1 || { tail -5 "$W/oracle-$v.log"; exit 2; }; done
cp "$CORE/app/data/msx_mister/tools/CreateCRC/vampier.db" "$W/roms/vampier.db"
fails=0
for bs in 1 2; do
  [ -z "$only" ] || [ "$only" = "$bs" ] || continue
  "$HERE/build.sh" "$bs" "$W/m$bs" || { echo "FAIL  build of package $bs"; exit 1; }
  if "$W/m$bs/tb_loader" --bitstream "$bs" --roms "$W/roms" $quick $group > "$W/run$bs.log" 2>&1; then echo "pass  package $bs: $(grep -E '^[0-9]+ loads' "$W/run$bs.log" | tail -1)"
  else grep -E '^FAIL' "$W/run$bs.log" | head -20; echo "FAIL  package $bs"; fails=$((fails + 1)); fi
  # the controls (each must turn the bench red), on the smoke group (the 24 C-BIOS machines) and, for the ones that need them, the ROM cases
  for c in 1 2 3 4 5 6 7 8 9 12; do
    if "$W/m$bs/tb_loader" --bitstream "$bs" --roms "$W/roms" --group smoke --control "$c" > /dev/null 2>&1; then echo "FAIL  control $c does not turn package $bs red"; fails=$((fails + 1)); else echo "pass  control $c (package $bs) is red"; fi
  done
  if "$W/m$bs/tb_loader" --bitstream "$bs" --roms "$W/roms" --group rom --quick --control 10 > /dev/null 2>&1; then echo "FAIL  control 10 (stale DB) does not turn package $bs red"; fails=$((fails + 1)); else echo "pass  control 10 (package $bs) is red"; fi
done
# control 11: the other package's device table: the app of package 2 against the model of package 1
"$HERE/build.sh" 1 "$W/m1" > /dev/null 2>&1
if "$W/m1/tb_loader" --bitstream 2 --roms "$W/roms" --group machines --quick > /dev/null 2>&1; then echo "FAIL  control 11: the other package's device table is not noticed"; fails=$((fails + 1)); else echo "pass  control 11 (app of package 2 against the model of package 1) is red"; fi
[ "$fails" = 0 ] || { echo "loader.sh: $fails check(s) FAILED"; exit 1; }
echo "loader.sh: green"
