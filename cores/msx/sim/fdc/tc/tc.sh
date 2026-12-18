#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# WP-R4b's equivalence bench (docs/specs/msx-architecture.md 9.2): the vendored TC chain (dev_TC8566AF + tc8566af + fdd on a model of the HPS sector protocol) against msx_tcface on a model of
# the sector window, one script of a Z80's accesses (read id, read, read deleted, read a track, scan, write, format, seek, recalibrate, sense, specify, invalid; errors, overrun and underrun, TC,
# MT, both sides, write protect, not ready), then the FM and unit 2 / 3 answers of B against the rule of 6.5.3 (N4 TC, N5). Compared: every data and result byte, the status at the ends of the
# commands, the time from the last command byte to the end of the execution (--tol, ms) and the two images at the end.
# Controls: `tb_tc --control N` breaks one thing in B (1 a flipped byte in every sector it loads, 2 its stores dropped, 3 TC never reaches it, 4 its image starts one byte different); each must turn the run red.
#   tc.sh [--quick] [--tol MS]
# NIGHT MODE ONLY (a Verilator build of both chains, each run minutes long). Needs verilator, a C++ compiler.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(mktemp -d "${TMPDIR:-/tmp}/msx-tc.XXXXXX")"; trap 'rm -rf "$W"' EXIT
args=("$@"); fails=0
"$HERE/build.sh" "$W/m" || { echo "FAIL  build"; exit 1; }
if "$W/m/tb_tc" "${args[@]}" > "$W/run.log" 2>&1; then grep -E '^(pass|tb_tc)' "$W/run.log"; else grep -E '^(FAIL|pass|tb_tc)' "$W/run.log" | head -40; echo "FAIL  the run is red"; fails=$((fails + 1)); fi
for c in 1 2 3 4; do
  if "$W/m/tb_tc" "${args[@]}" --control "$c" > /dev/null 2>&1; then echo "FAIL  control $c does not turn the bench red"; fails=$((fails + 1)); else echo "pass  control $c is red"; fi
done
[ "$fails" = 0 ] || { echo "tc.sh: $fails check(s) FAILED"; exit 1; }
echo "tc.sh: green"
