#!/usr/bin/env python3
"""Vendor MiSTer-devel/MSX_MiSTer into cores/msx/ and prove the tree equals the upstream commit.

  vendor_msx_mister.py sync   --clone DIR   copy the selected files byte for byte, rewrite app/data/MANIFEST.sha256 and the objects file
                                            app/data/upstream-0aac8a5.objects (git's raw commit object and the raw tree objects of every directory
                                            holding a vendored file; the host test chains every file's git blob id to the commit id with them)
  vendor_msx_mister.py verify --clone DIR   the clone is at the commit, its selection equals the manifest, every vendored byte equals the clone's
  vendor_msx_mister.py check                the manifest against the two vendored trees (no clone; what the app's host test does)

DIR is a fresh git clone of MSX_MiSTer, never run or built. Nothing of it is executed; this script only reads bytes.
The selection (what is vendored, what is not) is SELECT/EXCLUDE below; the reasons are in docs/specs/msx-architecture.md 1.1/1.2.
"""
import argparse
import fnmatch
import hashlib
import os
import subprocess
import sys

COMMIT = "0aac8a51d36db9fb8ea3cf8cafa68131946982bb"
HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.dirname(os.path.dirname(HERE))                # cores/msx
MANIFEST = os.path.join(CORE, "app", "data", "MANIFEST.sha256")
OBJECTS = os.path.join(CORE, "app", "data", "upstream-0aac8a5.objects")
RTL_DST = "vendor/msx_mister"                                # in the bitstream key: only compiled RTL
DATA_DST = "app/data/msx_mister"                             # outside the key
ROM_LIKE = (".rom", ".bin", ".dsk", ".cas", ".mx1", ".mx2", ".rbf")

# (destination root, upstream pattern); fnmatch on the repository-relative path, '*' also crosses '/'
SELECT = [
    (RTL_DST, p) for p in [
        "rtl/msx_system.sv", "rtl/msx.sv", "rtl/msx_cpu.sv", "rtl/system_memory.sv", "rtl/memory_upload.sv", "rtl/msx_config.sv",
        "rtl/nvram.sv", "rtl/nvram_hps.sv", "rtl/blockDevMux.sv", "rtl/cfg_report.sv", "rtl/clock.sv", "rtl/package.sv",
        "rtl/lib/crc32.sv", "rtl/lib/reset_sync.sv",
        "rtl/msx/msx_slots.sv", "rtl/msx/devices.sv", "rtl/msx/sound_mix.sv",
        "rtl/msx/msx_slots/subslot.sv", "rtl/msx/msx_slots/mappers.sv", "rtl/msx/msx_slots/mappers/*.sv", "rtl/msx/devices/*.sv",
        "rtl/peripheral/CPU/tv80*.sv",
        "rtl/peripheral/VIDEO/VDP/*.sv", "rtl/peripheral/VIDEO/VDP18/*.sv",
        "rtl/peripheral/SOUND/scc_wave.sv", "rtl/peripheral/SOUND/jt49/hdl/*", "rtl/peripheral/SOUND/jt49/LICENSE",
        "rtl/peripheral/SOUND/ikaopll/src/*", "rtl/peripheral/SOUND/ikaopll/LICENSE",
        "rtl/peripheral/FDC/package.sv", "rtl/peripheral/FDC/WD279x/*.sv", "rtl/peripheral/FDC/TC8566AF/*.sv", "rtl/peripheral/FDC/modem/*.sv",
        "rtl/peripheral/FDD/*.sv",
        "rtl/peripheral/jt8255.v", "rtl/peripheral/keyboard.sv", "rtl/peripheral/ps2mouse.sv", "rtl/peripheral/rtc.sv", "rtl/peripheral/tape.sv",
        "rtl/peripheral/flash.sv", "rtl/peripheral/ddram.sv", "rtl/peripheral/UART/uart_rx.sv", "rtl/peripheral/kbd.mif", "rtl/peripheral/kbd_pc.mif",
    ]
] + [
    (DATA_DST, p) for p in [
        "LICENSE",
        "tools/CreateMSXpack/Computer/*.xml", "tools/CreateMSXpack/Extension/CART_FW_EN.xml", "tools/CreateMSXpack/Extension/CART_FW_JP.xml",
        "tools/CreateMSXpack/createComp.py", "tools/CreateMSXpack/createDev.py", "tools/CreateMSXpack/tools.py", "tools/CreateMSXpack/*.json",
        "tools/CreateMSXpack/ROM/cbios/*.rom",
        "tools/CreateCRC/vampier.db", "tools/CreateCRC/createDB.py", "tools/CreateCRC/romtypes.json", "tools/CreateCRC/mappersOverride.txt",
    ]
]
# taken out of the patterns above: the stubbed modules (1.3), tv80n (names a module that does not exist), the OCM / MIDI / OPM / OPL4 parts (Q2),
# the testbench of IKAOPLL, the Quartus project files
EXCLUDE = [
    "rtl/msx/msx_slots/mappers/mfrsd.sv", "rtl/msx/msx_slots/mappers/yamanooto.sv", "rtl/msx/msx_slots/mappers/ocm_ipl.sv",
    "rtl/msx/msx_slots/mappers/turbor_fdc.sv", "rtl/msx/msx_slots/mappers/dram.sv", "rtl/msx/msx_slots/mappers/eseRam.sv",
    "rtl/msx/devices/opm.sv", "rtl/msx/devices/ym2148.sv", "rtl/msx/devices/msx_midi.sv", "rtl/msx/devices/ocm.sv", "rtl/msx/devices/s1990.sv",
    "rtl/msx/devices/turbor_pcm.sv", "rtl/msx/devices/turbor_pause.sv", "rtl/msx/devices/systimer.sv", "rtl/msx/devices/opl4.sv",
    "rtl/peripheral/CPU/tv80n.sv", "*.qip", "*/tb/*", "*IKAOPLL_tb.sv",
]
# the only ROM-like files that may exist in either tree
ROM_ALLOWED = "tools/CreateMSXpack/ROM/cbios/*.rom"


def match(path, pat):
    return fnmatch.fnmatchcase(path, pat)


def die(msg):
    sys.exit("vendor_msx_mister: " + msg)


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def git(clone, *args):
    r = subprocess.run(["git", "-C", clone, "-c", "core.fsmonitor=false", *args], capture_output=True, text=True)
    if r.returncode != 0:
        die("git %s failed: %s" % (" ".join(args), r.stderr.strip()))
    return r.stdout


def upstream_files(clone):
    """the files of the commit, from the clone's tree object, never from a directory walk of the working copy"""
    if git(clone, "rev-parse", "HEAD").strip() != COMMIT:
        die("the clone is not at %s" % COMMIT)
    if git(clone, "status", "--porcelain", "--ignored").strip():
        die("the clone's working copy is not clean (changed, untracked or ignored files)")
    return git(clone, "ls-tree", "-r", "--name-only", "-z", COMMIT).split("\0")[:-1]


def selection(files):
    """[(upstream path, destination path relative to cores/msx)] in a fixed order; a pattern that matches nothing is an error"""
    out = {}
    for root, pat in SELECT:
        hit = [f for f in files if match(f, pat) and not any(match(f, e) for e in EXCLUDE)]
        if not hit:
            die("pattern %s matches nothing in the commit" % pat)
        for f in hit:
            dst = "%s/%s" % (root, f)
            if out.setdefault(f, dst) != dst:
                die("%s selected twice" % f)
    for f, dst in out.items():
        if f.lower().endswith(ROM_LIKE) and not match(f, ROM_ALLOWED):
            die("ROM-like file selected: %s" % f)
    return sorted(out.items(), key=lambda t: t[1])


def git_raw(clone, *args):
    r = subprocess.run(["git", "-C", clone, "-c", "core.fsmonitor=false", *args], capture_output=True)
    if r.returncode != 0:
        die("git %s failed: %s" % (" ".join(args), r.stderr.decode(errors="replace").strip()))
    return r.stdout


def objects_bytes(clone, sel):
    """'commit <size> .\n<raw>\n' then 'tree <size> <dir>\n<raw>\n' for the root and every directory above a vendored file, sorted"""
    dirs = {""}
    for src, _ in sel:
        parts = src.split("/")[:-1]
        for i in range(1, len(parts) + 1):
            dirs.add("/".join(parts[:i]))
    out = []
    raw = git_raw(clone, "cat-file", "commit", COMMIT)
    out.append(b"commit %d .\n" % len(raw) + raw + b"\n")
    for d in sorted(dirs):
        raw = git_raw(clone, "cat-file", "tree", COMMIT + ":" + d if d else COMMIT + "^{tree}")
        out.append(b"tree %d %s\n" % (len(raw), (d or ".").encode()) + raw + b"\n")
    return b"".join(out)


def read_manifest():
    with open(MANIFEST, encoding="utf-8") as f:
        lines = f.read().split("\n")
    if not lines[0].startswith("# upstream MiSTer-devel/MSX_MiSTer commit "):
        die("MANIFEST.sha256 line 1 is not the commit line")
    commit = lines[0].split()[-1]
    rows = []
    for ln in lines[1:]:
        if not ln or ln.startswith("#"):
            continue
        h, size, path = ln.split(" ", 2)
        rows.append((h, int(size), path))
    return commit, rows


def walk(dst):
    base = os.path.join(CORE, dst)
    for d, dirs, fs in os.walk(base):
        dirs[:] = [x for x in dirs if x != "__pycache__"]       # git-ignored; made by running a vendored script
        for n in fs:
            yield os.path.relpath(os.path.join(d, n), CORE).replace(os.sep, "/")


def cmd_sync(clone):
    sel = selection(upstream_files(clone))
    for dst in (RTL_DST, DATA_DST):
        p = os.path.join(CORE, dst)
        for rel in (list(walk(dst)) if os.path.isdir(p) else []):
            os.remove(os.path.join(CORE, rel))
    rows = []
    for src, dst in sel:
        to = os.path.join(CORE, dst)
        os.makedirs(os.path.dirname(to), exist_ok=True)
        with open(os.path.join(clone, src), "rb") as f:
            data = f.read()
        with open(to, "wb") as f:
            f.write(data)
        rows.append((hashlib.sha256(data).hexdigest(), len(data), dst))
    with open(MANIFEST, "w", encoding="utf-8", newline="\n") as f:
        f.write("# upstream MiSTer-devel/MSX_MiSTer commit %s\n" % COMMIT)
        f.write("# sha256 size path (relative to cores/msx/); every vendored file of vendor/msx_mister/ and app/data/msx_mister/\n")
        for h, n, p in rows:
            f.write("%s %d %s\n" % (h, n, p))
    with open(OBJECTS, "wb") as f:
        f.write(objects_bytes(clone, sel))
    paths = "\n".join(sorted(r[2] for r in rows))
    print("synced %d files, %d bytes; the host test pins PATHS_SHA256 = %s" % (len(rows), sum(r[1] for r in rows), hashlib.sha256(paths.encode()).hexdigest()))


def cmd_check():
    commit, rows = read_manifest()
    if commit != COMMIT:
        die("manifest commit %s != %s" % (commit, COMMIT))
    listed = {p for _, _, p in rows}
    bad = 0
    for h, n, p in rows:
        fp = os.path.join(CORE, p)
        if not os.path.isfile(fp):
            print("missing: " + p); bad += 1
        elif os.path.getsize(fp) != n or sha(fp) != h:
            print("changed: " + p); bad += 1
    for dst in (RTL_DST, DATA_DST):
        for rel in walk(dst):
            if rel not in listed:
                print("unlisted: " + rel); bad += 1
            if rel.lower().endswith(ROM_LIKE) and not match(rel.split(DATA_DST + "/", 1)[-1], ROM_ALLOWED):
                print("ROM-like: " + rel); bad += 1
    for rel in listed:
        if rel.lower().endswith(ROM_LIKE) and not match(rel.split(DATA_DST + "/", 1)[-1], ROM_ALLOWED):
            print("ROM-like: " + rel); bad += 1
    if bad:
        sys.exit("vendor check RED: %d problems" % bad)
    print("vendor check: %d files, manifest equals the trees" % len(rows))


def cmd_verify(clone):
    cmd_check()
    commit, rows = read_manifest()
    sel = selection(upstream_files(clone))
    if [(d, ) for _, d in sel] != [(p,) for _, _, p in rows]:
        die("the selection of the commit differs from the manifest's file list")
    bad = 0
    with open(OBJECTS, "rb") as f:
        if f.read() != objects_bytes(clone, sel):
            print("objects file differs from the clone's git objects"); bad += 1
    for (src, dst), (h, n, _) in zip(sel, rows):
        with open(os.path.join(clone, src), "rb") as f:
            data = f.read()
        if hashlib.sha256(data).hexdigest() != h or len(data) != n:
            print("manifest differs from upstream: " + src); bad += 1
        with open(os.path.join(CORE, dst), "rb") as f:
            if f.read() != data:
                print("vendored copy differs from upstream: " + dst); bad += 1
    if bad:
        sys.exit("vendor verify RED: %d problems" % bad)
    print("vendor verify: the tree equals %s (%d files)" % (COMMIT[:8], len(rows)))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["sync", "verify", "check"])
    ap.add_argument("--clone")
    a = ap.parse_args()
    if a.cmd != "check" and not a.clone:
        die("--clone DIR is required")
    {"sync": lambda: cmd_sync(a.clone), "verify": lambda: cmd_verify(a.clone), "check": cmd_check}[a.cmd]()


if __name__ == "__main__":
    main()
