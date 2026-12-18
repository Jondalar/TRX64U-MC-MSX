#!/usr/bin/env python3
"""Makes what measure/prestate/ holds: the design as it was before the state ports (WP19 and its merge), for the measuring passes of build.tcl.
  python3 -I cores/msx/measure/prestate/make.py <repository root> <commit before the state merge, 24ad2f8>
Nothing here is in a `rtl` list or in a bitstream. Writes: old/<path> (the versions of the files that block 11 changed, from git), msx.rtl and msx2.rtl (the
`rtl` lists of the commit's cores/msx and cores/msx2, each entry as build.tcl reads it from a core folder beside cores/msx), msx.defs, msx2.defs,
layer2_msx_pre.v / layer2_msx2_pre.v (the commit's layer2 with the module renamed) and msx.xdc / msx2.xdc."""
import os, re, subprocess, sys

root, commit = sys.argv[1], sys.argv[2]
here = os.path.join(root, "cores", "msx", "measure", "prestate")


def git(*a):
    return subprocess.run(["git", "-C", root, *a], check=True, capture_output=True).stdout


def toml_rtl(text):
    m = re.search(r"^rtl\s*=\s*\[(.*?)^\]", text, re.S | re.M)
    return re.findall(r'"([^"]+)"', re.sub(r"#[^\n]*", "", m.group(1)))


def toml_defs(text):
    return re.search(r'^defs\s*=\s*"([^"]*)"', text, re.M).group(1)


changed = [l.split("\t")[1] for l in git("diff", "--name-status", commit, "HEAD", "--", "cores/msx").decode().splitlines() if l.startswith("M\t")]
modified = {c[len("cores/msx/"):] for c in changed if not c.startswith(("cores/msx/app/", "cores/msx/sim/"))}
for rel in sorted(modified):
    if rel in ("core.toml", "layer2_msx.v", "msx.xdc", "measure/variants.tcl", "rtl/FROM"):
        continue
    dst = os.path.join(here, "old", rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    open(dst, "wb").write(git("show", "%s:cores/msx/%s" % (commit, rel)))
for core in ("msx", "msx2"):
    toml = git("show", "%s:cores/%s/core.toml" % (commit, core)).decode()
    out = []
    for e in toml_rtl(toml):
        out.append(("../msx/measure/prestate/old/" + e) if e in modified else ("../msx/" + e))
    open(os.path.join(here, core + ".rtl"), "w").write("\n".join(out) + "\n")
    open(os.path.join(here, core + ".defs"), "w").write(toml_defs(toml) + "\n")
    l2 = git("show", "%s:cores/%s/layer2_%s.v" % (commit, core, core)).decode()
    l2, n = re.subn(r"\bmodule layer2_%s " % core, "module layer2_%s_pre " % core, l2)
    assert n == 1, core
    open(os.path.join(here, "layer2_%s_pre.v" % core), "w").write(l2)
    xdc = git("show", "%s:cores/%s/msx.xdc" % (commit, core)).decode()
    open(os.path.join(here, core + ".xdc"), "w").write(xdc)
print("modified files (old versions kept): %d" % len(modified))
