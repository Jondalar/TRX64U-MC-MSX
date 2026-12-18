#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP-R3 (docs/specs/msx-architecture.md 9.2): the equivalence bench of the keyboard. MiSTer's peripheral/keyboard.sv fed PS/2 events, beside our
# rtl/own/keyboard.sv fed the app's events (the engine of app/lib/msxkbd.cc and the USB table of app/desc.toml [rawkeys]): the same matrix for every key of both
# layouts, every character of every table, every key of the C64 keyboard. gen.py makes the data, tb_kbd.cpp/tb_kbd.sv are the bench.
# Then three controls that must fail: one entry of the USB table changed, one record of a character table changed, one line of the RTL changed.
# Needs verilator (5.x), a C++ compiler, python3.   cores/msx/sim/kbd/kbd.sh [<cache dir>]      default build/msx/kbd
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CORE="$(cd "$HERE/../.." && pwd)"
ROOT="$(cd "$CORE/../.." && pwd)"
cache="${1:-$ROOT/build/msx/kbd}"; mkdir -p "$cache"; cache="$(cd "$cache" && pwd)"
JOBS="${JOBS:-2}"
command -v verilator > /dev/null || { echo "kbd.sh: no verilator on the PATH"; exit 2; }
V="$CORE/vendor/msx_mister/rtl"
fails=0

build() {   # build <dir> <gen flags> <our keyboard.sv>
  local d="$1"; shift
  rm -rf "$d"; mkdir -p "$d"
  python3 -I "$HERE/gen.py" "$d" ${1:-} > "$d/gen.log"
  sed 's/^module keyboard/module keyboard_ref/' "$V/peripheral/keyboard.sv" > "$d/keyboard_ref.sv"
  verilator --cc --exe --build -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint -Wno-style --top-module tb_kbd -Mdir "$d/obj" \
    -DMSX_KBD_MEM="\"$CORE/rtl/gen/kbd.mem\"" -DMSX_KBD_PC_MEM="\"$CORE/rtl/gen/kbd_pc.mem\"" \
    "$CORE/rtl/patched/fdc_package.sv" "$CORE/rtl/msx_package.sv" "$CORE/rtl/msx_ram.sv" "$d/keyboard_ref.sv" "$2" "$HERE/tb_kbd.sv" "$HERE/tb_kbd.cpp" \
    -CFLAGS "-O2 -DMSXKBD_ENGINE_ONLY -I$d -I$CORE/app/lib -std=gnu++17" "$CORE/app/lib/msxkbd.cc" -j "$JOBS" > "$d/build.log" 2>&1
}

build "$cache/main" "" "$CORE/rtl/own/keyboard.sv" || { tail -20 "$cache/main/build.log"; echo "kbd.sh: the bench does not build"; exit 2; }
if "$cache/main/obj/Vtb_kbd" > "$cache/main/run.log" 2>&1; then sed 's/^/  /' "$cache/main/run.log" | tail -12; echo "pass kbd: ours = MiSTer's keyboard.sv"
else sed 's/^/  /' "$cache/main/run.log" | tail -30; echo "FAIL kbd"; fails=1; fi

# the USB path with the base's rawkeys.cc in the loop (the SDK is the pinned one, tools/sdk_pin.py --fetch)
SDK="$ROOT/.sdk/trx64-sdk-$(sed -n 's/^sdk_version=//p' "$ROOT/sdk.pin")"
if [ -d "$SDK/base" ]; then
  mkdir -p "$cache/rk"; python3 -I "$HERE/gen.py" "$cache/rk" > /dev/null
  if c++ -std=gnu++17 -Wall -I"$cache/rk" -I"$SDK/include" -I"$SDK/base/inc/coreapp/src" -I"$SDK/base/src/coreapp/src" "$HERE/test_rawkeys.cc" -o "$cache/rk/test_rawkeys" > "$cache/rk/build.log" 2>&1; then
    if "$cache/rk/test_rawkeys" > "$cache/rk/run.log" 2>&1; then tail -4 "$cache/rk/run.log" | sed 's/^/  /'; echo "pass kbd: the USB path through the base's rawkeys.cc"
    else tail -20 "$cache/rk/run.log"; echo "FAIL kbd: the USB path"; fails=1; fi
  else tail -20 "$cache/rk/build.log"; echo "FAIL kbd: test_rawkeys.cc does not build"; fails=1; fi
else echo "(no SDK in .sdk/: the USB path test did not run)"; fi

control() {   # control <name> <gen flag> <rtl sed or ''> <what>
  local d="$cache/mut_$1" rtl="$CORE/rtl/own/keyboard.sv"
  if [ -n "$3" ]; then
    mkdir -p "$cache/src_$1"; sed -E "$3" "$rtl" > "$cache/src_$1/keyboard.sv"
    if cmp -s "$rtl" "$cache/src_$1/keyboard.sv"; then echo "FAIL kbd (control $1): the change found nothing to change (vacuous)"; fails=1; return; fi
    rtl="$cache/src_$1/keyboard.sv"
  fi
  build "$d" "$2" "$rtl" || { tail -10 "$d/build.log"; echo "FAIL kbd (control $1): the mutant does not build"; fails=1; return; }
  if "$d/obj/Vtb_kbd" > "$d/run.log" 2>&1; then echo "FAIL kbd (control $1): $4 passes"; fails=1
  else echo "pass kbd (control $1): $4 fails ($(grep -c '^FAIL ' "$d/run.log") shown)"; fi
}
control hid  "--mut-hid" "" "one entry of the USB table changed (the key 1 types 2)"
control chr  "--mut-chr" "" "one record of a character table changed"
control rtl  "" 's/<= ~ps2_key\[9\];/<= ps2_key[9];/' "a key down that clears nothing (the polarity of the matrix)"
[ "$fails" = 0 ] || { echo "kbd: RED"; exit 1; }
echo "kbd: green"
