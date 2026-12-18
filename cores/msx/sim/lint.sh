#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP2 of the MSX core (docs/specs/msx-architecture.md 9): the RTL of cores/msx/ as `rtl` in core.toml lists it (MSX1, core msx; core.toml's `defs` are the -D flags),
# elaborated by Verilator with layer2_msx (the integrated top: layer2, the machine msx_top and every block) as top; and the same for the list of core msx2 (variant `msx2` of measure/variants.tcl, its defines), steps 4 and 5 and 6.
#   1  every rtl/**/*.diff applied to the vendored file it names (the `--- a/<path under vendor/msx_mister/rtl>` line, patch -F0) gives exactly our copy
#      (app/tests/test_vendor.cc S1.7 is the same check in CI, without `patch`)
#   2  every rtl/gen/*.mem is what app/tools/mif2mem.py makes of its vendored .mif
#   3  `verilator --lint-only -sv --top-module layer2_msx` over the list (the top is layer2_msx, the integrated design, with sim/l2/unisim.v for the primitives): no error and no warning. Four classes are off because the vendored code has them (PINMISSING: unconnected outputs; WIDTHEXPAND,
#      WIDTHTRUNC: widths of constants and indices; MULTIDRIVEN: `initial` beside always_ff); rtl/ files of ours are also checked with -Wall -Wno-fatal
#      and a count printed, none of those four classes may be in a file of ours
#   4  every file of the list defines a module, package or interface that is elaborated under layer2_msx (Verilator --json-only), none is defined twice
#   5  every stub is needed: the list without it does not elaborate and Verilator names the module it misses (so no vendored file defines it); rtl/stub/msx1/ against the
#      msx list, rtl/stub/msx2/ against the msx2 list
#   6  the variants of measure/variants.tcl (`msx2` is the second bitstream's list; build.tcl runs them in Vivado when its `msx_measure` is 1): each one, with its defines,
#      entries left out and files added, elaborates under Verilator as layer2_msx; every entry it leaves out is in the list; the msx2 list passes step 4 (every file
#      reached, each module once) and step 5 (its stubs needed); controls: the same
#      without its stubs (or lever copies) does not elaborate, the four defines reach the package; the lever copy of measure/lever/ (N4 TC + N5, WP-R4b's rule) has its .diff and dated
#      first line (step 1), as do the rtl/patched/*.sv and *.v copies (the no-loss levers N1-N4 WD are patched copies in the `rtl` list), XDC files named by a variant exist, nothing of measure/ is in the rtl list
#   7  controls: a copy with one byte changed, a .mem with one byte changed, a diff that no longer applies, a list without msx_package.sv, a duplicate
#      definition: each must turn its check red
# Needs verilator (5.x), python3, patch. Run from anywhere:  cores/msx/sim/lint.sh
set -uo pipefail
shopt -s nullglob   # a folder without a .v or .xdc (measure/lever/) has no entry, not the pattern
HERE="$(cd "$(dirname "$0")" && pwd)"
CORE="$(cd "$HERE/.." && pwd)"
ROOT="$(cd "$CORE/../.." && pwd)"
V="$CORE/vendor/msx_mister/rtl"
W="$(mktemp -d "${TMPDIR:-/tmp}/msx-lint.XXXXXX")"
trap 'rm -rf "$W"' EXIT
command -v verilator > /dev/null || { echo "lint.sh: no verilator on the PATH"; exit 2; }
command -v patch > /dev/null || { echo "lint.sh: no patch on the PATH"; exit 2; }
fails=0
ok()  { echo "pass  $*"; }
bad() { echo "FAIL  $*"; fails=$((fails + 1)); }
expect_fail() { echo "pass  control: $*"; }

# the integrated top: layer2_msx.v and the primitives it instantiates (sim/l2/unisim.v: MMCM, BUFG, BUFGCE), then the list as tools/build_core.sh hands it to Vivado (cfg rtl)
python3 -I - "$ROOT" > "$W/list" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/tools")
import trx64cfg
print("layer2_msx.v")
print("sim/l2/unisim.v")
for f in trx64cfg.core("msx")["rtl"]:
    print(f)
PY
[ -s "$W/list" ] || { echo "lint.sh: no rtl list"; exit 2; }
sed "s|^|$CORE/|" "$W/list" > "$W/files"
while IFS= read -r f; do [ -f "$f" ] || bad "core.toml rtl names $f, which is not there"; done < "$W/files"

# ---- 1: the diffs
n=0
while IFS= read -r d; do
  copy="${d%.diff}"
  orig="$(sed -n '1s|^--- a/||p' "$d")"
  [ -n "$orig" ] && [ -f "$V/$orig" ] || { bad "$d: no '--- a/<path>' line naming a vendored file"; continue; }
  if patch -s -F0 -o "$W/applied" "$V/$orig" < "$d" > "$W/patch.log" 2>&1 && cmp -s "$W/applied" "$copy"; then
    n=$((n + 1))
  else bad "${d#"$CORE"/}: the diff applied to vendor/msx_mister/rtl/$orig is not ${copy#"$CORE"/}"; fi
done < <(find "$CORE/rtl" "$CORE/measure/lever" -name '*.diff' | sort)
[ "$n" -gt 0 ] && ok "$n diffs reproduce their copies (applied to the vendored files)"
# every patched copy has a diff
for c in "$CORE"/rtl/msx_package.sv "$CORE"/rtl/patched/*.sv "$CORE"/rtl/patched/*.v "$CORE"/measure/lever/*.sv "$CORE"/measure/lever/*.v; do [ -f "$c.diff" ] || bad "${c#"$CORE"/} has no .diff"; done
# every copy (also the measurement levers) carries its dated modification notice as the first line
for c in "$CORE"/rtl/msx_package.sv "$CORE"/rtl/patched/*.sv "$CORE"/rtl/patched/*.v "$CORE"/measure/lever/*.sv "$CORE"/measure/lever/*.v; do
  head -1 "$c" | grep -q -E '^// Modified [0-9]{4}-[0-9]{2}-[0-9]{2} for TRX64U-MC-MSX \((GPL-3\.0 section 5\(a\)|modification notice, [^)]*licence)' || bad "${c#"$CORE"/}: the first line is not the dated modification notice"
done
# nothing of measure/ is in the list the published bitstream is built from
if grep -q -E '^measure/' "$W/list"; then bad "core.toml rtl names a file under measure/ (it would enter the bitstream)"; else ok "no file of measure/ is in the rtl list of core.toml"; fi
printf 'measure/lever/x.sv\n' | grep -q -E '^measure/' && expect_fail "an rtl entry under measure/ is noticed"

# ---- 2: the .mem files
n=0
for m in "$CORE"/rtl/gen/*.mem; do
  b="$(basename "$m" .mem)"
  if python3 -I "$CORE/app/tools/mif2mem.py" --check "$V/peripheral/$b.mif" "$m"; then n=$((n + 1)); else bad "${m#"$CORE"/}"; fi
done
[ "$n" -gt 0 ] && ok "$n .mem files are what mif2mem.py makes of the vendored .mif files"
# every spram of the tree that names a mem_init_file has its .mem (msx_ram.sv refuses any other name by a missing module)
for f in $(grep -rhoE 'mem_init_file *\( *"[^"]+"' "$V" | sed -E 's/.*"([^"]+)"/\1/' | sort -u); do
  [ -f "$CORE/rtl/gen/${f%.mif}.mem" ] || bad "the vendored tree names mem_init_file $f, rtl/gen/${f%.mif}.mem is missing"
done

# ---- 3: the elaboration
# core.toml's `defs`: the MSX1 bitstream's package parameters (the variants below replace them with their own)
DEFS=(); for d in $(python3 -I - "$ROOT" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/tools")
import trx64cfg
print(trx64cfg.core("msx").get("defs", ""))
PY
); do DEFS+=("-D$d"); done
VBASE=(--lint-only -sv --top-module layer2_msx -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN)
VOPT=("${VBASE[@]}" ${DEFS[@]+"${DEFS[@]}"})
mapfile_files() { tr '\n' ' ' < "$W/files"; }
# shellcheck disable=SC2046
if verilator "${VOPT[@]}" $(mapfile_files) > "$W/v.log" 2>&1; then ok "verilator --lint-only, top layer2_msx: no error, no warning ($(wc -l < "$W/files" | tr -d ' ') files)"
else head -40 "$W/v.log"; bad "verilator --lint-only, top layer2_msx"; fi
# shellcheck disable=SC2046
verilator --lint-only -sv --top-module layer2_msx -Wall -Wno-fatal $(mapfile_files) > "$W/vall.log" 2>&1 || true
ours="$(grep -E '^%Warning-(PINMISSING|WIDTHEXPAND|WIDTHTRUNC|MULTIDRIVEN|LATCH|UNOPT|COMBDLY|BLKSEQ|CASEINCOMPLETE|WIDTH)' "$W/vall.log" | grep -E "$CORE/(rtl/(msx_top|msx_ram|stub)|(layer2_msx\.v|rtl/(msx_regs|msx_clk)).*)" | grep -v -E "^%Warning-WIDTH(EXPAND|TRUNC):.*(layer2_msx\.v|rtl/(msx_regs|msx_clk)\.v)" || true)"
if [ -z "$ours" ]; then ok "-Wall: no width, latch, multidriven or missing-pin warning in rtl/msx_top.sv, msx_ram.sv, stub/ (and, but for the widths of constants, layer2_msx.v, msx_regs.v, msx_clk.v)"
else echo "$ours" | head; bad "-Wall warnings of a class that matters in a file of ours"; fi
echo "      (-Wall counts, all files: $(grep -c '^%Warning' "$W/vall.log") warnings, of the vendored code; the classes off above: $(grep -cE '^%Warning-(PINMISSING|WIDTHEXPAND|WIDTHTRUNC|MULTIDRIVEN)' "$W/vall.log"))"

# ---- 3b: the vendored loader behind MSX_UPSTREAM_LOADER (WP6's second mode, the loader bench): the list with msx_loader out and memory_upload and crc32 in elaborates too
{ grep -v -F -x "$CORE/rtl/own/msx_loader.sv" "$W/files"; echo "$CORE/rtl/patched/memory_upload.sv"; echo "$V/lib/crc32.sv"; } > "$W/files_up"
# shellcheck disable=SC2046
if verilator "${VOPT[@]}" -DMSX_UPSTREAM_LOADER $(tr '\n' ' ' < "$W/files_up") > "$W/up.log" 2>&1; then ok "verilator --lint-only with MSX_UPSTREAM_LOADER (memory_upload, crc32 in, msx_loader out)"
else head -20 "$W/up.log"; bad "verilator --lint-only with MSX_UPSTREAM_LOADER"; fi
# control: without the define the same list (memory_upload in, msx_loader out) has no loader, so it must not elaborate
# shellcheck disable=SC2046
if verilator "${VOPT[@]}" $(tr '\n' ' ' < "$W/files_up") > "$W/up2.log" 2>&1; then bad "control: the vendored-loader list elaborates without MSX_UPSTREAM_LOADER"; else expect_fail "the vendored-loader list does not elaborate without MSX_UPSTREAM_LOADER"; fi

# ---- 4: reachable files, single definitions
cat > "$W/reach.py" <<'PY'
import json, os, re, sys, collections
tree = json.load(open(sys.argv[1]))
used = set()
def walk(n):
    if isinstance(n, dict):
        if n.get("type") in ("MODULE", "PACKAGE", "IFACE"):
            used.add(n.get("origName") or n.get("name"))
        for v in n.values():
            walk(v)
    elif isinstance(n, list):
        for v in n:
            walk(v)
walk(tree)
files = open(sys.argv[2]).read().split()
where = collections.defaultdict(list)
for f in files:
    txt = re.sub(r"//[^\n]*|/\*.*?\*/", "", open(f).read(), flags=re.S)
    for m in re.finditer(r"^\s*(?:module|package|interface)\s+(\w+)", txt, re.M):
        where[m.group(1)].append(f)
bad = False
for m, fs in where.items():
    if len(fs) > 1:
        print("FAIL  module %s is defined twice: %s" % (m, ", ".join(fs))); bad = True
for f in files:
    mods = [m for m, fs in where.items() if f in fs]
    if not mods:
        print("FAIL  %s defines no module" % f); bad = True
    elif not any(m in used for m in mods):
        # the one allowed exception: msx_ram.sv defines dpram, which vendored system_memory.sv names in the generate branch that BRAM_WIDTH = 0 leaves untaken (the text-based closure of
        # make_variant.py reaches it too); since msx_vram replaced the last spram nothing elaborates it. Named, not a rule: any other unreached file is red.
        if os.path.basename(f) == "msx_ram.sv" and any("dpram" in re.sub(r"//[^\n]*", "", open(g).read()) for g in files if g != f and g.endswith("system_memory.sv")):
            continue
        print("FAIL  %s: none of its modules (%s) is elaborated under layer2_msx" % (f, " ".join(mods))); bad = True
if bad:
    sys.exit(1)
print("pass  every file of the list defines a module, package or interface elaborated under layer2_msx, each defined once (%d elaborated)" % len(used))
PY
# shellcheck disable=SC2046
verilator --json-only -sv --top-module layer2_msx -Wno-fatal -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN ${DEFS[@]+"${DEFS[@]}"} --Mdir "$W/j" $(mapfile_files) > "$W/j.log" 2>&1 \
  || { tail -5 "$W/j.log"; bad "verilator --json-only"; }
python3 -I "$W/reach.py" "$W/j/Vlayer2_msx.tree.json" "$W/files" msx || fails=$((fails + 1))

# ---- 5: every stub is needed
for s in "$CORE"/rtl/stub/*.sv "$CORE"/rtl/stub/msx1/*.sv; do
  m="$(basename "$s" .sv)"
  grep -v -x -F "$s" "$W/files" | tr '\n' ' ' > "$W/files_wo"
  # shellcheck disable=SC2046
  if verilator "${VOPT[@]}" $(cat "$W/files_wo") > "$W/wo.log" 2>&1; then bad "the list without stub/$m.sv elaborates: the stub replaces nothing"
  elif grep -q "Cannot find file containing module: '$m'" "$W/wo.log"; then :
  else head -5 "$W/wo.log"; bad "the list without stub/$m.sv fails, but not for the missing module $m"; fi
done
ok "each of $(ls "$CORE"/rtl/stub/*.sv "$CORE"/rtl/stub/msx1/*.sv | wc -l | tr -d ' ') stubs of the msx list is the module Verilator misses without it"

# ---- 6: the measurement variants
python3 -I - "$CORE" "$W/files" > "$W/variants" <<'PY' || bad "measure/variants.tcl cannot be read"
import re, sys
core, files = sys.argv[1], sys.argv[2]
txt = open(core + "/measure/variants.tcl").read()
txt = "\n".join(l for l in txt.split("\n") if not l.lstrip().startswith("#"))
for m in re.finditer(r"^variant\s+(\S+)\s+\{([^}]*)\}\s+\{([^}]*)\}\s+\{([^}]*)\}(?:\s+\{([^}]*)\})?", txt, re.M):
    name, defs, drop, add, xdc = m.group(1), m.group(2).split(), m.group(3).split(), m.group(4).split(), (m.group(5) or "").split()
    print("%s|%s|%s|%s|%s" % (name, " ".join(defs), " ".join(drop), " ".join(add), " ".join(xdc)))
PY
[ -s "$W/variants" ] || bad "measure/variants.tcl has no variant"
used=""; usedx=""
xdc_ok() { [ -f "$CORE/$1" ] && grep -q set_property "$CORE/$1"; }
while IFS='|' read -r vn vdefs vdrop vadd vxdc; do
  [ -n "$vn" ] || continue
  : > "$W/vfiles"
  for f in $vdrop; do grep -q -x -F "$CORE/$f" "$W/files" || bad "variant $vn leaves out $f, which is not in the rtl list"; done
  while IFS= read -r f; do
    skip=0; for d in $vdrop; do [ "$f" = "$CORE/$d" ] && skip=1; done
    [ "$skip" = 1 ] || echo "$f" >> "$W/vfiles"
  done < "$W/files"
  for f in $vadd; do [ -f "$CORE/$f" ] && echo "$CORE/$f" >> "$W/vfiles" || bad "variant $vn adds $f, which is not there"; used="$used $f"; done
  for x in $vxdc; do xdc_ok "$x" && usedx="$usedx $x" || bad "variant $vn names the XDC $x, which is not there or sets no property"; done
  dflags=(); for d in $vdefs; do dflags+=("-D$d"); done
  # shellcheck disable=SC2046
  if verilator "${VOPT[@]}" ${dflags[@]+"${dflags[@]}"} $(tr '\n' ' ' < "$W/vfiles") > "$W/var-$vn.log" 2>&1; then ok "variant $vn elaborates (defines: ${vdefs:-none}; $(echo $vdrop | wc -w | tr -d ' ') left out, $(echo $vadd | wc -w | tr -d ' ') stubs)"
  else head -20 "$W/var-$vn.log"; bad "variant $vn does not elaborate"; fi
  if [ "$vn" = msx2 ]; then
    # the second bitstream's list: its files all reached, each module once, its stubs needed
    # shellcheck disable=SC2046
    verilator --json-only -sv --top-module layer2_msx -Wno-fatal -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN ${dflags[@]+"${dflags[@]}"} --Mdir "$W/j2" $(tr '\n' ' ' < "$W/vfiles") > "$W/j2.log" 2>&1 \
      || { tail -5 "$W/j2.log"; bad "verilator --json-only, list msx2"; }
    python3 -I "$W/reach.py" "$W/j2/Vlayer2_msx.tree.json" "$W/vfiles" msx2 || fails=$((fails + 1))
    for s in "$CORE"/rtl/stub/*.sv "$CORE"/rtl/stub/msx2/*.sv; do
      m="$(basename "$s" .sv)"
      grep -v -x -F "$s" "$W/vfiles" | tr '\n' ' ' > "$W/files_wo2"
      # shellcheck disable=SC2046
      if verilator "${VBASE[@]}" ${dflags[@]+"${dflags[@]}"} $(cat "$W/files_wo2") > "$W/wo2.log" 2>&1; then bad "msx2 list without stub/$m.sv elaborates: the stub replaces nothing"
      elif grep -q "Cannot find file containing module: '$m'" "$W/wo2.log"; then :
      else head -5 "$W/wo2.log"; bad "msx2 list without stub/$m.sv fails, but not for the missing module $m"; fi
    done
    ok "msx2 list: each stub (rtl/stub/*.sv, rtl/stub/msx2/*.sv) is the module Verilator misses without it"
  fi
  if [ -n "$vadd" ]; then
    grep -v -F -x -f <(for f in $vadd; do echo "$CORE/$f"; done) "$W/vfiles" > "$W/vfiles_nostub"
    # shellcheck disable=SC2046
    if verilator "${VOPT[@]}" ${dflags[@]+"${dflags[@]}"} $(tr '\n' ' ' < "$W/vfiles_nostub") > "$W/varns-$vn.log" 2>&1; then bad "control: variant $vn without its stubs elaborates"
    else expect_fail "variant $vn without its stubs does not elaborate"; fi
  fi
done < "$W/variants"
xdc_ok measure/lever/not_there.xdc && bad "control: a missing XDC passes" || expect_fail "a variant naming a missing XDC is noticed"
for x in "$CORE"/measure/lever/*.xdc; do case " $usedx " in *" measure/lever/$(basename "$x") "*) ;; *) bad "measure/lever/$(basename "$x") is used by no variant";; esac; done
for s in "$CORE"/measure/lever/*.sv "$CORE"/measure/lever/*.v; do case " $used " in *" measure/lever/$(basename "$s") "*) ;; *) bad "measure/lever/$(basename "$s") is used by no variant";; esac; done
# the defines reach the package: preprocessed with them N_OPLL is 1, N_TC8566AF 0, N_SCC 1, without them 2, 1 and 2
pk() { verilator -E -sv "$@" "$CORE/rtl/msx_package.sv" 2> /dev/null | grep -E 'localparam int (N_(OPLL|SCC|TC8566AF)|VRAM_AW) ' | sed -E 's/.*(N_)?(VRAM_AW|OPLL|SCC|TC8566AF) *= *([0-9]+).*/\2=\3/' | tr '\n' ' '; }
if [ "$(pk -DMSX_V_OPLL1 -DMSX_V_NO_TC -DMSX_V_SCC1 -DMSX_V_VRAM16)" = "VRAM_AW=14 OPLL=1 SCC=1 TC8566AF=0 " ] && [ "$(pk)" = "VRAM_AW=16 OPLL=2 SCC=2 TC8566AF=1 " ]; then ok "MSX_V_OPLL1 sets N_OPLL 1, MSX_V_NO_TC N_TC8566AF 0, MSX_V_SCC1 N_SCC 1, MSX_V_VRAM16 VRAM_AW 14 (without them 2, 1, 2 and 16)"
else bad "the variant defines do not set N_OPLL / N_SCC / N_TC8566AF in rtl/msx_package.sv ($(pk -DMSX_V_OPLL1 -DMSX_V_NO_TC -DMSX_V_SCC1) / $(pk))"; fi

# ---- 7: controls
cp "$CORE/rtl/msx_package.sv" "$W/pkg_changed.sv"; printf ' ' >> "$W/pkg_changed.sv"
patch -s -F0 -o "$W/applied" "$V/package.sv" < "$CORE/rtl/msx_package.sv.diff" && ! cmp -s "$W/applied" "$W/pkg_changed.sv" \
  && expect_fail "a copy with one byte added no longer equals the diff applied" || bad "control: a changed copy is not noticed"
sed 's/^+    localparam int BRAM_WIDTH = 0;/+    localparam int BRAM_WIDTH = 1;/' "$CORE/rtl/msx_package.sv.diff" > "$W/diff_bad"
cmp -s "$W/diff_bad" "$CORE/rtl/msx_package.sv.diff" && bad "control: the changed diff is the diff (the control is vacuous)"
if patch -s -F0 -o "$W/applied2" "$V/package.sv" < "$W/diff_bad" > /dev/null 2>&1 && cmp -s "$W/applied2" "$CORE/rtl/msx_package.sv"; then bad "control: a diff with one changed line still reproduces the copy"
else expect_fail "a diff with one changed line does not reproduce the copy"; fi
cp "$CORE/rtl/gen/kbd.mem" "$W/kbd_changed.mem"; printf '00\n' >> "$W/kbd_changed.mem"
python3 -I "$CORE/app/tools/mif2mem.py" --check "$V/peripheral/kbd.mif" "$W/kbd_changed.mem" 2> /dev/null \
  && bad "control: a changed .mem is not noticed" || expect_fail "a .mem with a line added is not what mif2mem.py makes"
grep -v -F "msx_package.sv" "$W/files" | tr '\n' ' ' > "$W/files_nopkg"
# shellcheck disable=SC2046
if verilator "${VOPT[@]}" $(cat "$W/files_nopkg") > "$W/nopkg.log" 2>&1; then bad "control: the list without msx_package.sv elaborates"
else expect_fail "the list without msx_package.sv does not elaborate"; fi
{ cat "$W/files"; echo "$CORE/rtl/stub/dev_opm.sv"; } > "$W/files_dup"
# shellcheck disable=SC2046
if verilator "${VOPT[@]}" $(tr '\n' ' ' < "$W/files_dup") > "$W/dup.log" 2>&1; then bad "control: a stub listed twice elaborates"
else expect_fail "a module defined twice does not elaborate"; fi

# ---- 8: ddram gets the registered core reset of msx_system, as upstream's MSX.sv gives it (not the async input)
ddram_reset() { awk '/^ *ddram +ddram *\(/{on=1} on && /\.reset\(/{print; exit}' "$1" | sed -E 's/.*\.reset\(([^)]*)\).*/\1/'; }
[ "$(ddram_reset "$CORE/rtl/msx_top.sv")" = "reset" ] && ok "ddram.reset is the core reset (msx_system's), as in upstream" || bad "ddram.reset in rtl/msx_top.sv is not 'reset'"
sed 's/^\( *\)\.reset(reset),\( *\)$/\1.reset(rst_core_async),\2/' "$CORE/rtl/msx_top.sv" > "$W/top_mut.sv"
[ "$(ddram_reset "$W/top_mut.sv")" = "reset" ] && bad "control: ddram.reset check is vacuous" || expect_fail "ddram.reset on rst_core_async is noticed"

[ "$fails" = 0 ] || { echo "lint.sh: $fails check(s) FAILED"; exit 1; }
echo "lint.sh: green"
