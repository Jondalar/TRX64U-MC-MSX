#!/usr/bin/env python3
"""Test of vendor_msx_mister.py, on a temporary copy of the core (the real tree is never touched).
  python3 -I cores/msx/app/tools/test_vendor_msx_mister.py [--clone DIR]     DIR: a clone of MSX_MiSTer at the commit (enables the verify cases)
  T1 check is green on the copy          T2 one flipped byte of a vendored file: check red
  T3 an unlisted file: check red         T4 a ROM-like file: check red
  with --clone: T5 verify green          T6 one flipped byte in the vendored copy: verify red
                T7 a clone with a changed file is refused
                T8 vendored byte flipped AND the manifest rewritten to match: check is green (it only compares with the manifest), verify is red
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.dirname(os.path.dirname(HERE))
fails = 0


def run(tool, *args):
    r = subprocess.run([sys.executable, "-I", tool, *args], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def expect(name, ok):
    global fails
    print("%s %s" % ("ok  " if ok else "FAIL", name))
    fails += not ok


def flip(path):
    with open(path, "r+b") as f:
        f.seek(os.path.getsize(path) // 2)
        b = f.read(1)
        f.seek(-1, 1)
        f.write(bytes([b[0] ^ 1]))


def fresh(tmp, name):
    root = os.path.join(tmp, name, "cores", "msx")
    os.makedirs(os.path.join(root, "app"))
    shutil.copytree(os.path.join(CORE, "app", "tools"), os.path.join(root, "app", "tools"))
    shutil.copytree(os.path.join(CORE, "app", "data"), os.path.join(root, "app", "data"))
    shutil.copytree(os.path.join(CORE, "vendor"), os.path.join(root, "vendor"))
    return root, os.path.join(root, "app", "tools", "vendor_msx_mister.py")


def main():
    clone = sys.argv[sys.argv.index("--clone") + 1] if "--clone" in sys.argv else None
    with tempfile.TemporaryDirectory() as tmp:
        root, tool = fresh(tmp, "a")
        expect("T1 check green", run(tool, "check")[0] == 0)
        victim = os.path.join(root, "vendor/msx_mister/rtl/msx.sv")
        if clone:
            expect("T5 verify green", run(tool, "verify", "--clone", clone)[0] == 0)
        flip(victim)
        rc, out = run(tool, "check")
        expect("T2 one flipped byte: check red and names the file", rc != 0 and "changed: vendor/msx_mister/rtl/msx.sv" in out)
        if clone:
            expect("T6 one flipped byte: verify red", run(tool, "verify", "--clone", clone)[0] != 0)
        root, tool = fresh(tmp, "b")
        open(os.path.join(root, "vendor/msx_mister/rtl/stray.sv"), "w").write("module x; endmodule\n")
        rc, out = run(tool, "check")
        expect("T3 unlisted file: check red", rc != 0 and "unlisted: vendor/msx_mister/rtl/stray.sv" in out)
        root, tool = fresh(tmp, "c")
        open(os.path.join(root, "app/data/msx_mister/tools/CreateMSXpack/ROM/ocm_iplrom.rom"), "wb").write(b"\0" * 16)
        rc, out = run(tool, "check")
        expect("T4 ROM-like file: check red", rc != 0 and "ROM-like" in out)
        if clone:
            root, tool = fresh(tmp, "d")
            c2 = os.path.join(tmp, "clone")
            shutil.copytree(clone, c2)
            flip(os.path.join(c2, "rtl/msx.sv"))
            subprocess.run(["git", "-C", c2, "update-index", "--refresh"], capture_output=True)
            rc, out = run(tool, "verify", "--clone", c2)
            expect("T7 changed clone: verify red", rc != 0)
            root, tool = fresh(tmp, "e")
            v = os.path.join(root, "vendor/msx_mister/rtl/msx.sv")
            flip(v)
            import hashlib
            mf = os.path.join(root, "app/data/MANIFEST.sha256")
            data = open(v, "rb").read()
            lines = open(mf).read().split("\n")
            for i, ln in enumerate(lines):
                if ln.endswith(" vendor/msx_mister/rtl/msx.sv"):
                    lines[i] = "%s %d vendor/msx_mister/rtl/msx.sv" % (hashlib.sha256(data).hexdigest(), len(data))
            open(mf, "w").write("\n".join(lines))
            expect("T8a rewritten manifest: check green", run(tool, "check")[0] == 0)
            rc, out = run(tool, "verify", "--clone", clone)
            expect("T8b rewritten manifest: verify red, upstream differs", rc != 0 and "differs from upstream" in out)
    print("test_vendor_msx_mister: %s" % ("RED" if fails else "green"))
    sys.exit(1 if fails else 0)


main()
