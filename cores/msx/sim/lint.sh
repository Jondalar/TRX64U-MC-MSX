#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# WP2 of the MSX core (docs/specs/msx-architecture.md 9): the RTL of cores/msx/ as `rtl` in core.toml lists it, elaborated by Verilator with msx_top as top.
#   1  every rtl/**/*.diff applied to the vendored file it names (the `--- a/<path under vendor/msx_mister/rtl>` line) gives exactly our copy
#   2  every rtl/gen/*.mem is what app/tools/mif2mem.py makes of its vendored .mif
#   3  `verilator --lint-only -sv --top-module msx_top` over the list (the example's own layer2 files, the .v files straight under rtl/, are the layer2's:
#      not in it): no error and no warning. Four classes are off because the vendored code has them (PINMISSING: unconnected outputs; WIDTHEXPAND,
#      WIDTHTRUNC: widths of constants and indices; MULTIDRIVEN: `initial` beside always_ff); rtl/ files of ours are also checked with -Wall -Wno-fatal
#      and a count printed, none of those four classes may be in a file of ours
#   4  every file of the list defines a module, package or interface that is elaborated under msx_top (Verilator --json-only), none is defined twice
#   5  every stub is needed: the list without it does not elaborate and Verilator names the module it misses (so no vendored file defines it)
#   6  msx_ram.sv's dpram_dif elaborates (it is instantiated by nothing in the vendored tree), the 1:1 and a 2:1 geometry, and a geometry it does not
#      build is refused
#   7  controls: a copy with one byte changed, a .mem with one byte changed, a diff that no longer applies, a list without msx_package.sv, a duplicate
#      definition: each must turn its check red
# Needs verilator (5.x), python3, patch. Run from anywhere:  cores/msx/sim/lint.sh
set -uo pipefail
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

# the list, as tools/build_core.sh hands it to Vivado (cfg rtl), minus the layer2's own files
python3 -I - "$ROOT" > "$W/list" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/tools")
import trx64cfg
for f in trx64cfg.core("msx")["rtl"]:
    if not (f.startswith("rtl/") and f.endswith(".v") and "/" not in f[len("rtl/"):]):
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
  if patch -s -o "$W/applied" "$V/$orig" < "$d" > "$W/patch.log" 2>&1 && cmp -s "$W/applied" "$copy"; then
    n=$((n + 1))
  else bad "${d#"$CORE"/}: the diff applied to vendor/msx_mister/rtl/$orig is not ${copy#"$CORE"/}"; fi
done < <(find "$CORE/rtl" -name '*.diff' | sort)
[ "$n" -gt 0 ] && ok "$n diffs reproduce their copies (applied to the vendored files)"
# every patched copy has a diff
for c in "$CORE"/rtl/msx_package.sv "$CORE"/rtl/patched/*.sv; do [ -f "$c.diff" ] || bad "${c#"$CORE"/} has no .diff"; done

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
VOPT=(--lint-only -sv --top-module msx_top -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN)
mapfile_files() { tr '\n' ' ' < "$W/files"; }
# shellcheck disable=SC2046
if verilator "${VOPT[@]}" $(mapfile_files) > "$W/v.log" 2>&1; then ok "verilator --lint-only, top msx_top: no error, no warning ($(wc -l < "$W/files" | tr -d ' ') files)"
else head -40 "$W/v.log"; bad "verilator --lint-only, top msx_top"; fi
# shellcheck disable=SC2046
verilator --lint-only -sv --top-module msx_top -Wall -Wno-fatal $(mapfile_files) > "$W/vall.log" 2>&1 || true
ours="$(grep -E '^%Warning-(PINMISSING|WIDTHEXPAND|WIDTHTRUNC|MULTIDRIVEN|LATCH|UNOPT|COMBDLY|BLKSEQ|CASEINCOMPLETE|WIDTH)' "$W/vall.log" | grep -E "$CORE/rtl/(msx_top|msx_ram|stub)" || true)"
if [ -z "$ours" ]; then ok "-Wall: no width, latch, multidriven or missing-pin warning in rtl/msx_top.sv, msx_ram.sv, stub/"
else echo "$ours" | head; bad "-Wall warnings of a class that matters in a file of ours"; fi
echo "      (-Wall counts, all files: $(grep -c '^%Warning' "$W/vall.log") warnings, of the vendored code; the classes off above: $(grep -cE '^%Warning-(PINMISSING|WIDTHEXPAND|WIDTHTRUNC|MULTIDRIVEN)' "$W/vall.log"))"

# ---- 4: reachable files, single definitions
# shellcheck disable=SC2046
verilator --json-only -sv --top-module msx_top -Wno-fatal -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --Mdir "$W/j" $(mapfile_files) > "$W/j.log" 2>&1 \
  || { tail -5 "$W/j.log"; bad "verilator --json-only"; }
python3 -I - "$W/j/Vmsx_top.tree.json" "$W/files" <<'PY' || fails=$((fails + 1))
import json, re, sys, collections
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
        print("FAIL  %s: none of its modules (%s) is elaborated under msx_top" % (f, " ".join(mods))); bad = True
if bad:
    sys.exit(1)
print("pass  every file of the list defines a module, package or interface elaborated under msx_top, each defined once (%d elaborated)" % len(used))
PY

# ---- 5: every stub is needed
for s in "$CORE"/rtl/stub/*.sv; do
  m="$(basename "$s" .sv)"
  grep -v -x -F "$s" "$W/files" | tr '\n' ' ' > "$W/files_wo"
  # shellcheck disable=SC2046
  if verilator "${VOPT[@]}" $(cat "$W/files_wo") > "$W/wo.log" 2>&1; then bad "the list without stub/$m.sv elaborates: the stub replaces nothing"
  elif grep -q "Cannot find file containing module: '$m'" "$W/wo.log"; then :
  else head -5 "$W/wo.log"; bad "the list without stub/$m.sv fails, but not for the missing module $m"; fi
done
ok "each of $(ls "$CORE"/rtl/stub/*.sv | wc -l | tr -d ' ') stubs is the module Verilator misses without it"

# ---- 6: dpram_dif
if verilator --lint-only -sv --top-module dpram_dif "$CORE/rtl/msx_ram.sv" > "$W/d1.log" 2>&1 \
   && verilator --lint-only -sv --top-module dpram_dif -Gaddr_width_a=8 -Gdata_width_a=16 -Gaddr_width_b=9 -Gdata_width_b=8 "$CORE/rtl/msx_ram.sv" > "$W/d2.log" 2>&1; then
  ok "dpram_dif elaborates (8 x 8 / 8 x 8 and 256 x 16 / 512 x 8)"
else cat "$W/d1.log" "$W/d2.log" | head -20; bad "dpram_dif"; fi
if verilator --lint-only -sv --top-module dpram_dif -Gaddr_width_b=7 "$CORE/rtl/msx_ram.sv" > "$W/d3.log" 2>&1; then bad "dpram_dif accepts two sizes that are not the same memory"
else grep -q msx_ram_dpram_dif_geometry "$W/d3.log" && expect_fail "dpram_dif refuses a geometry it does not build" || bad "dpram_dif geometry control fails for another reason"; fi

# ---- 7: controls
cp "$CORE/rtl/msx_package.sv" "$W/pkg_changed.sv"; printf ' ' >> "$W/pkg_changed.sv"
patch -s -o "$W/applied" "$V/package.sv" < "$CORE/rtl/msx_package.sv.diff" && ! cmp -s "$W/applied" "$W/pkg_changed.sv" \
  && expect_fail "a copy with one byte added no longer equals the diff applied" || bad "control: a changed copy is not noticed"
sed 's/^+    localparam int BRAM_WIDTH = 0;/+    localparam int BRAM_WIDTH = 1;/' "$CORE/rtl/msx_package.sv.diff" > "$W/diff_bad"
cmp -s "$W/diff_bad" "$CORE/rtl/msx_package.sv.diff" && bad "control: the changed diff is the diff (the control is vacuous)"
if patch -s -o "$W/applied2" "$V/package.sv" < "$W/diff_bad" > /dev/null 2>&1 && cmp -s "$W/applied2" "$CORE/rtl/msx_package.sv"; then bad "control: a diff with one changed line still reproduces the copy"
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

[ "$fails" = 0 ] || { echo "lint.sh: $fails check(s) FAILED"; exit 1; }
echo "lint.sh: green"
