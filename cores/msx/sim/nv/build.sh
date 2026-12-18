#!/usr/bin/env bash
# the bench's model:  build.sh <outdir>   (heavy: night mode only)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; CORE="$(cd "$HERE/../.." && pwd)"; V="$CORE/vendor/msx_mister/rtl"; OUT="$1"
verilator --cc --exe --build -j 2 -O3 -sv --top-module tb_nv -Wno-fatal -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --Mdir "$OUT" \
  -CFLAGS "-std=gnu++17 -O2 -I$HERE" -o tb_nv \
  "$CORE/rtl/msx_package.sv" "$V/peripheral/rtc.sv" "$V/msx/devices/rtc.sv" "$V/msx/devices/matsushita.sv" "$V/msx/devices/s1985.sv" "$CORE/rtl/msx_ram.sv" \
  "$CORE/rtl/patched/nvram.sv" "$V/nvram_hps.sv" "$CORE/rtl/own/msx_devram.sv" "$HERE/nv_devs.sv" "$HERE/tb_nv.sv" "$HERE/tb_nv.cpp" "$HERE/nv_app.cc" > "$OUT.log" 2>&1 || { tail -30 "$OUT.log"; exit 1; }
