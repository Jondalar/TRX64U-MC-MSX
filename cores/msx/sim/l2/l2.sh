#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Made from the example core's file (cores/example/sim/l2/l2.sh). Owned by this core, yours to change; it is not part of the host contract.
#
# The layer2 bench of this core (tb_l2.cpp): its board top and RTL as tools/build_core.sh stages them for Vivado (overrides applied), against the
# host's side as blocks/host/top.v gives it, with core.toml's `defs` (MSX_V_MEASURE: msx_top out of the flat flow, as the bitstream has it). The sections
# of tb_l2.cpp: base (the picture, the frame buffers, JTAG, Freeze: the example's), regs (STATUS, VARIANT, INVAL, LEDs, reserved offsets), gate (the gate
# under the halt, STATUS b1), loader (the loader bus), load (STATUS b3), sw (the status word's commit), key (KEY, RAWKEY), freq (the machine clock's
# frequency, a second of simulated time). Then the layer2 without the define must elaborate (msx_top connected), and the controls that must fail,
# each a copy of one staged file with one change, run on the sections that see it:
#   halt     app_pause in the machine's halt line (the line is the host's: c64_halt_req carries the app's stop): the machine is held, black and silent
#   cols     the frame writer's COLS no longer the descriptor's w: the rows are not the rows the host reads (noise on HDMI, a right picture in the DDR2)
#   odd      a COLS the writer cannot lay out (w + 1, not a multiple of 8): the elaboration must refuse it with the writer's own message
#   b1       STATUS b1 taken straight from the halt line, not from the gate's acknowledge: the base's freeze would open the menu on a running machine
#   nohold   the gate ignores the reset and load holds (a freeze would stop a machine that is being reset or loaded)
#   nohalt   the gate ignores the halt (the freeze never stops the machine)
#   ldopen   the loader page forwards without CTRL b2 (a stray write reaches a running machine)
#   swmerge  a commit while one is in flight is dropped, not merged
#   swgated  the status word taken on the gated clock (a bare toggle into a clock that stands under the freeze)
#   ld4096   STATUS b3 after 2,048 advanced clocks, not 4,096 (the Matsushita SRAM needs the longer fill)
#   ldfall   STATUS b3 falls after one advanced clock with the hold low, not two (sram_init is still high)
#   room     RAWKEY's room bit at 9 events, not 8 (the base would overfill the queue)
#   order    RAWKEY's queue repeats an event instead of taking the next
#   mmcm     the MMCM's multiplier 47.00, not 47.25 (the machine clock off by half a percent)
#   held     HELD counts the clocks the gate passed, not those it shut
#   pins     the msx_top instance without one of the bundle's ports (the lint of layer2 without the define)
# What it compiles: layer2_<id>.v (as staged), the files of the core's `rtl` list in core.toml, and unisim.v; nothing of blocks/. A core whose RTL
# instantiates a module of a block (or any other file) names the extra source files in L2_EXTRA_SRC (space separated), e.g.
# L2_EXTRA_SRC="build/<id>/stage/host/some_module.v" cores/<id>/sim/l2/l2.sh. The controls and the checks take the picture's width and the buffers
# from app/desc.toml [video] and app/gateware.toml, so a core of another size keeps real controls.
# The model runs with stage/host as its working directory, as Vivado runs, so a relative $readmemh path of the core's RTL means the same in both
# (verilator and L2_EXTRA_SRC still resolve from the caller's directory).
# Needs verilator (5.x), a C++ compiler and perl-free sed (BSD or GNU); nothing else. The id is the folder's: cores/<id>/sim/l2/l2.sh.
#
#   cores/<id>/sim/l2/l2.sh [<cache dir>]       default build/<id>/l2
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../../.." && pwd)"
id="$(basename "$(cd "$HERE/../.." && pwd)")"
cache="${1:-$ROOT/build/$id/l2}"; mkdir -p "$cache"; cache="$(cd "$cache" && pwd)"
JOBS="${JOBS:-2}"
# L2_ONLY=a,b runs only those sections of the main bench, L2_CONTROLS="x y" only those controls (quick forms; both unset: everything)
command -v verilator > /dev/null || { echo "l2.sh: no verilator on the PATH"; exit 2; }

nice -n 20 "$ROOT/tools/build_core.sh" "$id" --stage-only > "$cache/stage.log" 2>&1 || { tail -5 "$cache/stage.log"; echo "l2.sh: no stage"; exit 2; }
stage="$ROOT/build/$id/stage"
rtl=()
while IFS= read -r f; do rtl+=("$stage/cores/$id/$f"); done < <(python3 -I -c '
import sys, tomllib
for f in tomllib.load(open(sys.argv[1], "rb"))["rtl"]: print(f)' "$stage/cores/$id/core.toml")

# the defines of core.toml (the flat build's TRX_DEFS: MSX_V_MEASURE leaves msx_top out of layer2, as the bitstream has it), as -D flags
defs=()
while IFS= read -r d; do [ -n "$d" ] && defs+=("-D$d"); done < <(python3 -I -c '
import sys, tomllib
for d in tomllib.load(open(sys.argv[1], "rb")).get("defs", "").split(): print(d)' "$stage/cores/$id/core.toml")

# the register offsets in the window 0x101A0000, from the core's TOML A
python3 -I - "$ROOT/cores/$id/app/gateware.toml" > "$cache/regs.h" <<'PY'
import sys, tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
print("// generated by l2.sh from app/gateware.toml")
for b in d["block"]:
    for p in b.get("property", []):
        print(f'#define R_{b["name"].upper()}_{p["name"].upper()} 0x{b["address"] - 0x101A0000 + p["offset"]:03X}u')
PY
printf '#pragma once\n#include "Vlayer2_%s.h"\n#include "Vlayer2_%s___024root.h"\n#define VTOP Vlayer2_%s\n#define ROOT(sig) (t->rootp->layer2_%s__DOT__##sig)\n' "$id" "$id" "$id" "$id" > "$cache/l2top.h"
# the picture as the host's layer takes it, from the core's descriptor: size, buffers (fb_base and fb_stride name a register state of gateware.toml
# as "block.property.state", or are numbers)
python3 -I - "$ROOT/cores/$id/app/desc.toml" "$ROOT/cores/$id/app/gateware.toml" >> "$cache/l2top.h" <<'PY'
import sys, tomllib
v = tomllib.load(open(sys.argv[1], "rb"))["video"]
g = tomllib.load(open(sys.argv[2], "rb"))
def num(x):
    if isinstance(x, int):
        return x
    b, p, s = x.split(".")
    for blk in g["block"]:
        for prop in blk.get("property", []):
            if blk["name"] == b and prop["name"] == p:
                for st in prop.get("state", []):
                    if st["name"] == s:
                        return st["value"]
    sys.exit("l2.sh: %s is no state of gateware.toml" % x)
print("#define FB_W %du\n#define FB_H %du" % (v["w"], v["h"]))
print("#define DESC_FB_BASE 0x%08Xu\n#define DESC_FB_STRIDE 0x%08Xu" % (num(v["fb_base"]), num(v["fb_stride"])))
PY
w="$(sed -n 's/^#define FB_W \([0-9]*\)u/\1/p' "$cache/l2top.h")"
wbad=$(( w >= 16 ? w - 8 : w + 8 )); wodd=$(( w + 1 ))

build() {   # build <obj dir> <layer2 file> [<mutated file> <the staged file it replaces>]
  local list=("${rtl[@]}") f
  if [ $# -ge 4 ]; then
    list=()
    for f in "${rtl[@]}"; do if [ "$f" = "$4" ]; then list+=("$3"); else list+=("$f"); fi; done
  fi
  nice -n 20 verilator --cc --exe --build -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint -Wno-style --public-flat-rw --top-module "layer2_$id" \
    ${defs[@]+"${defs[@]}"} -Mdir "$1" "$2" "${list[@]}" ${L2_EXTRA_SRC:-} "$HERE/unisim.v" "$HERE/tb_l2.cpp" -CFLAGS "-O2 -I$cache" -j "$JOBS" > "$1.log" 2>&1
}
fails=0
build "$cache/obj" "$stage/cores/$id/layer2_$id.v" || { tail -20 "$cache/obj.log"; echo "l2.sh: the bench does not build"; exit 2; }
if (cd "$stage/host" && nice -n 20 "$cache/obj/Vlayer2_$id" ${L2_ONLY:+--only "$L2_ONLY"}) > "$cache/run.log" 2>&1; then
  sed 's/^/  /' "$cache/run.log"; echo "pass l2 $id: the board top runs, draws, freezes, holds, loads, takes keys and its status word, counts its clock"
else
  sed 's/^/  /' "$cache/run.log"; echo "FAIL l2 $id"; fails=1
fi

# the layer2 with core.toml's defines left out (WP-M1's flat flow): msx_top connected, every port of the bundle and of msx_top matched in name and width
l2lint() {   # l2lint <layer2 file>: 0 when no port and width warning is in it
  verilator --lint-only -sv -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-UNDRIVEN -Wno-PINCONNECTEMPTY -Wno-PROCASSINIT \
    --top-module "layer2_$id" "$1" "${rtl[@]}" "$HERE/unisim.v" > "$cache/l2lint.log" 2>&1 || return 2
  ! grep -E "^%Warning-(PINMISSING|PINNOCONNECT|WIDTH[A-Z]*):.*layer2_$id\.v:" "$cache/l2lint.log"
}
if l2lint "$stage/cores/$id/layer2_$id.v"; then echo "pass l2 $id: layer2 without core.toml's defines elaborates, msx_top connected with no port or width warning"
else tail -10 "$cache/l2lint.log"; echo "FAIL l2 $id: layer2 without the defines (msx_top connected)"; fails=1; fi

# a control: one staged file with one change (sed expression); `run` must fail the bench on the sections named, `build` must fail the elaboration,
# `lint` must fail the lint of the layer2 without the defines
control() {   # control <name> <file under the staged core folder> <run|build|lint> <sections or -> <sed expression> <what it is>
  if [ -n "${L2_CONTROLS:-}" ] && ! [[ " $L2_CONTROLS " == *" $1 "* ]]; then return; fi
  local d="$cache/mut_$1" src="$stage/cores/$id/$2" base onlyarg=()
  base="$(basename "$2")"
  [ "$4" != "-" ] && onlyarg=(--only "$4")
  rm -rf "$d"; mkdir -p "$d"
  sed -E "$5" "$src" > "$d/$base"
  if cmp -s "$src" "$d/$base"; then
    echo "FAIL l2 $id (control $1): the change found nothing to change (the control is vacuous)"; fails=1; return
  fi
  if [ "$3" = lint ]; then
    if l2lint "$d/$base"; then echo "FAIL l2 $id (control $1): $6 passes the lint"; fails=1
    else echo "pass l2 $id (control $1): $6 fails the lint"; fi
    return
  fi
  local l2f="$stage/cores/$id/layer2_$id.v"
  local brc=0
  if [ "$2" = "layer2_$id.v" ]; then l2f="$d/$base"; build "$d/obj" "$l2f" || brc=1; else build "$d/obj" "$l2f" "$d/$base" "$src" || brc=1; fi
  if [ "$brc" -ne 0 ]; then
    if [ "$3" = build ]; then
      if grep -q "_COLS_is_not_supported" "$d/obj.log"; then echo "pass l2 $id (control $1): $6 is refused at elaboration by the writer"
      else tail -20 "$d/obj.log"; echo "FAIL l2 $id (control $1): the mutant failed to build, but not with the writer's message"; fails=1; fi
    else tail -20 "$d/obj.log"; echo "FAIL l2 $id (control $1): the mutant does not build"; fails=1; fi
    return
  fi
  if [ "$3" = build ]; then echo "FAIL l2 $id (control $1): $6 builds"; fails=1; return; fi
  if (cd "$stage/host" && nice -n 20 "$d/obj/Vlayer2_$id" ${onlyarg[@]+"${onlyarg[@]}"}) > "$d/run.log" 2>&1; then
    echo "FAIL l2 $id (control $1): $6 passes"; fails=1
  else
    echo "pass l2 $id (control $1): $6 fails ($(grep -c '^FAIL ' "$d/run.log") checks)"
  fi
}
L2="layer2_$id.v"
control halt "$L2" run base 's/^( *wire +halt = [^;]*);/\1 | app_pause;/' "app_pause in the halt line"
control cols "$L2" run base "s/\\.COLS\\($w\\)/.COLS($wbad)/" "a frame writer with COLS $wbad for a picture of w $w"
control odd "$L2" build - "s/\\.COLS\\($w\\)/.COLS($wodd)/" "a COLS of $wodd"
control b1 "$L2" run gate 's/^( *wire +held = )[^;]*;/\1halt_q;/' "STATUS b1 taken straight from the halt line"
control nohold rtl/msx_clk.v run gate 's/halt_f & ~hold_f & ~dev_win/halt_f \& ~dev_win/' "a gate that ignores the holds"
control nohalt rtl/msx_clk.v run gate 's/ & ~\(halt_f & ~hold_f & ~dev_win\)//' "a gate that ignores the halt"
control ldopen rtl/msx_regs.v run loader "s/(page == 4'h1) && ctrl_r\\[2\\]/\\1/" "a loader page forwarded without the load hold"
control swmerge rtl/msx_regs.v run sw 's/if \(sw_commit\) sw_pend/if (sw_commit \&\& !sw_busy) sw_pend/' "a commit in flight dropped"
control swgated rtl/msx_clk.v run sw '/reg +sack/,/assign sw_ack_tgl/ s/posedge msx_free/posedge msx_clk/' "the status word taken on the gated clock"
control ld4096 rtl/msx_clk.v run load "s/lc == 13'd4095/lc == 13'd2047/" "STATUS b3 after 2,048 clocks"
control ldfall rtl/msx_clk.v run load "s/if \\(lo == 2'd1\\) ld_done/if (lo == 2'd0) ld_done/" "STATUS b3 falling one clock after the hold"
control room rtl/msx_regs.v run key "s/rk_cnt <= 5'd8/rk_cnt <= 5'd9/" "RAWKEY's room at 9 events"
control order rtl/msx_regs.v run key "s/if \\(kx_raw\\) rk_rp <= rk_rp \\+ 4'd1;/if (kx_raw) rk_rp <= rk_rp;/" "RAWKEY's queue repeating an event"
control mmcm rtl/msx_clk.v run freq 's/CLKFBOUT_MULT_F\(47\.25\)/CLKFBOUT_MULT_F(47.00)/' "an MMCM multiplier of 47.00"
control held rtl/msx_clk.v run freq 's/if \(!run\) hcnt/if (run) hcnt/' "HELD counting the passed clocks"
control pins "$L2" lint - 's/\.load_hold\(m_load_hold\),//' "the msx_top instance without its load_hold port"
exit $fails
