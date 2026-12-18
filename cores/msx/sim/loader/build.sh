#!/usr/bin/env bash
# the bench's model for one bitstream package:  build.sh <1|2> <outdir>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; CORE="$(cd "$HERE/../.." && pwd)"; V="$CORE/vendor/msx_mister/rtl"
BS="$1"; OUT="$2"
DEFS=(-DMSX_V_OPLL1); [ "$BS" = 1 ] && DEFS+=(-DMSX_V_NO_TC)
verilator --cc --exe --build -j 2 -O3 -sv --top-module tb_loader -Wno-fatal -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN "${DEFS[@]}" --Mdir "$OUT" \
  -CFLAGS "-std=gnu++17 -O2 -I$CORE/app/lib" -o tb_loader \
  "$CORE/rtl/msx_package.sv" "$CORE/rtl/patched/memory_upload.sv" "$V/lib/crc32.sv" "$V/peripheral/ddram.sv" "$CORE/rtl/own/msx_loader.sv" \
  "$HERE/tb_loader.sv" "$HERE/tb_loader.cpp" "$CORE/app/lib/msxload.cc" "$CORE/app/lib/msxpack.cc" > "$OUT.log" 2>&1 || { tail -30 "$OUT.log"; exit 1; }
