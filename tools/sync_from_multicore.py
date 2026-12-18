#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Take the named files of TRX64U-MultiCore at one commit into this repository (T279.1 P-8, D13).

    python3 tools/sync_from_multicore.py <commit> [--multicore <checkout>] [--check]

tools/sync_manifest.toml names the files: the blocks (blocks/<name>/, each with FROM) and the copies outside blocks/ (ci/, tools/, tests/,
docs/upstream/multicore/, the C64U gateware skill), each folder that gets a copy with a FROM of its own. A block file named "<source>=<name>"
is the block source's <source> copied as <name> (the core's boot ROM, host/bootrom_core_pkg.vhd, becomes blocks/host/bootrom_pkg.vhd). The files are read with
`git show <commit>:<path>` from --multicore (a checkout of MultiCore, any branch: the commit must be in it), else from a fresh clone of
the manifest's url. Edits of the manifest are applied in their order; an `old` that is not there exactly once, or a `line_has` that is
not on exactly one line (that line is replaced by `new`), stops the sync.
A file of a block folder that the manifest no longer names is deleted. Prints one line per file: new, changed or same.
--check writes nothing and exits 1 when any file would change (the files equal that commit's plus the edits).
Never copies a file whose path names Gideon's UltiSID, Copper, low-pass filter or sampler (clean room of MultiCore's CLAUDE.md).

Then: commit, let the pipeline run (D15: the sync pull request builds the example with the new SDK pin and runs the emulator tests).
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import trx64cfg  # noqa: E402

DENY = re.compile(r"(?i)ultisid|copper|lp_filter|sampler")


def run(*a, cwd=None, binary=False):
    r = subprocess.run(list(a), cwd=cwd, capture_output=True)
    if r.returncode != 0:
        raise SystemExit("%s: %s" % (" ".join(a), r.stderr.decode(errors="replace").strip()))
    return r.stdout if binary else r.stdout.decode()


class Source:
    def __init__(self, commit, checkout, url):
        self.tmp = None
        if not checkout:
            self.tmp = tempfile.mkdtemp(prefix="mc-sync-")
            checkout = os.path.join(self.tmp, "mc")
            run("git", "clone", "--quiet", "--filter=blob:none", "--no-checkout", url, checkout)
        self.dir = checkout
        self.commit = run("git", "-C", checkout, "rev-parse", "--verify", commit + "^{commit}").strip()

    def read(self, path):
        if DENY.search(path):
            raise SystemExit("refused: %s (clean room: never Gideon's UltiSID, Copper, lp_filter or sampler)" % path)
        return run("git", "-C", self.dir, "show", "%s:%s" % (self.commit, path), binary=True)

    def close(self):
        if self.tmp:
            shutil.rmtree(self.tmp, ignore_errors=True)


def tcl_list(text, var, prefix):
    """The $<var>/... paths of a Tcl list (host/gideon_vhdl.tcl's `set gvhdl [list ...]`), under <prefix>/."""
    return sorted({prefix + "/" + p for p in re.findall(r"\$%s/([A-Za-z0-9_./-]+)" % re.escape(var), text)})


def from_text(src, commit, block_from, what, files, edits):
    lines = ["# FROM (T279.1 P-4, P-8): where the files of this folder come from. Written by tools/sync_from_multicore.py; not edited by hand.",
             'repository = "%s"' % src, 'commit = "%s"' % commit]
    if block_from is not None:
        lines.insert(1, "# A core that needs another version of one of them puts it in cores/<id>/override/<the same path under blocks/>.")
        lines.append('source = "%s"' % block_from)
    lines.append('what = "%s"' % what.replace('"', "'"))
    lines.append("edits = [" + ", ".join('"%s"' % e.replace('"', "'") for e in edits) + "]")
    lines.append("files = [")
    lines += ['  "%s",' % f for f in files]
    lines.append("]")
    return ("\n".join(lines) + "\n").encode()


def main(argv):
    if not argv or argv[0].startswith("-"):
        raise SystemExit(__doc__)
    commit, checkout, check = argv[0], None, False
    i = 1
    while i < len(argv):
        if argv[i] == "--multicore" and i + 1 < len(argv):
            checkout = argv[i + 1]
            i += 2
        elif argv[i] == "--check":
            check = True
            i += 1
        else:
            raise SystemExit(__doc__)
    man = trx64cfg.toml_load(os.path.join(HERE, "sync_manifest.toml"))
    src = Source(commit, checkout, man["source"]["url"])
    try:
        plan = {}                   # this repository's path -> bytes
        fromfiles = {}              # folder -> (block source or None, what, [names], [edit names])
        for name, b in man["block"].items():
            files = list(b["files"])
            if "tcl_list" in b:
                files += tcl_list(src.read(b["tcl_list"]).decode(), b["tcl_var"], b["tcl_prefix"])
            folder = "blocks/" + name
            names = []
            for f in files:
                s, _, d = f.partition("=")
                d = d or s
                plan["%s/%s" % (folder, d)] = src.read("%s/%s" % (b["from"], s))
                names.append(d if d == s else "%s (from %s)" % (d, s))
            fromfiles[folder] = [b["from"], b["what"], sorted(names), []]
        for name, c in man["copy"].items():
            for pair in c["files"]:
                s, _, d = pair.partition("=")
                plan[d] = src.read(s)
                folder = os.path.dirname(d)
                fromfiles.setdefault(folder, [None, c["what"], [], []])[2].append("%s (from %s)" % (os.path.basename(d), s))
        for ename, e in man.get("edit", {}).items():
            f = e["file"]
            if f not in plan:
                raise SystemExit("edit %s: %s is not a copied file" % (ename, f))
            t = plan[f].decode()
            if "line_has" in e:
                # the whole line that holds this text (exactly one line); keeps a long or awkward line out of the manifest
                lines = t.splitlines(keepends=True)
                hit = [i for i, ln in enumerate(lines) if e["line_has"] in ln]
                if len(hit) != 1:
                    raise SystemExit("edit %s: %r is on %d lines of %s at %s (the source moved: renew the edit)" % (ename, e["line_has"], len(hit), f, src.commit[:12]))
                lines[hit[0]] = e["new"]
                plan[f] = "".join(lines).encode()
            else:
                n = t.count(e["old"])
                if n != 1:
                    raise SystemExit("edit %s: %r occurs %d times in %s at %s (the source moved: renew the edit)" % (ename, e["old"], n, f, src.commit[:12]))
                plan[f] = t.replace(e["old"], e["new"]).encode()
            folder = os.path.dirname(f) if not f.startswith("blocks/") else "/".join(f.split("/")[:2])
            fromfiles[folder][3].append("%s: %s" % (os.path.relpath(f, folder), ename))
        for folder, (bfrom, what, files, edits) in fromfiles.items():
            plan[folder + "/FROM"] = from_text(man["source"]["repository"], src.commit, bfrom, what, sorted(files), edits)

        # files of a block folder the manifest no longer names
        stale = []
        for name in man["block"]:
            d = os.path.join(ROOT, "blocks", name)
            for dp, _, fs in os.walk(d):
                for f in fs:
                    rel = os.path.relpath(os.path.join(dp, f), ROOT)
                    if rel not in plan:
                        stale.append(rel)
        changed = 0
        for rel in sorted(plan):
            p = os.path.join(ROOT, rel)
            old = open(p, "rb").read() if os.path.exists(p) else None
            state = "new" if old is None else ("same" if old == plan[rel] else "changed")
            if state != "same":
                changed += 1
            print("%-7s %s" % (state, rel))
            if not check and state != "same":
                os.makedirs(os.path.dirname(p), exist_ok=True)
                with open(p, "wb") as fh:
                    fh.write(plan[rel])
                # keep the source's executable bit for scripts
                if rel.endswith((".sh", ".py")):
                    os.chmod(p, 0o755)
        for rel in sorted(stale):
            changed += 1
            print("deleted %s" % rel)
            if not check:
                os.remove(os.path.join(ROOT, rel))
        print("sync: MultiCore %s, %d files, %d to change%s" % (src.commit[:12], len(plan), changed, " (--check: nothing written)" if check else ""))
        return 1 if check and changed else 0
    finally:
        src.close()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
