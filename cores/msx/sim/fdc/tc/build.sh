#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# the bench's model:  build.sh <outdir>   (the vendored TC chain with fdd, and msx_tcface, in one model; heavy: night mode only)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; CORE="$(cd "$HERE/../../.." && pwd)"; V="$CORE/vendor/msx_mister/rtl"
OUT="$1"
verilator --cc --exe --build -j 2 -O3 -sv --top-module tb_tc -Wno-fatal -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN -Wno-UNOPTFLAT --Mdir "$OUT" \
  -CFLAGS "-std=gnu++17 -O2 -DSYSCLK_HZ=21477270ULL" -o tb_tc \
  "$CORE/rtl/msx_package.sv" "$CORE/rtl/patched/fdc_package.sv" "$CORE/rtl/msx_ram.sv" \
  "$V/msx/devices/tc8566af.sv" "$CORE/rtl/patched/tc8566af.sv" "$CORE/rtl/patched/receive.sv" "$CORE/rtl/patched/transmit.sv" \
  "$V"/peripheral/FDC/TC8566AF/{digifilter,headseek,nrdet,seekcont,sftdiv,sftfrac,signext}.sv \
  "$V"/peripheral/FDC/modem/{fmdem,fmmod,mfmdem,mfmmod}.sv \
  "$V"/peripheral/FDD/{fdd,motor,track,track_buffer,clockEnabler}.sv \
  "$CORE/rtl/own/msx_tcface.sv" "$HERE/tb_tc.sv" "$HERE/tb_tc.cpp" > "$OUT.log" 2>&1 || { tail -30 "$OUT.log"; exit 1; }
