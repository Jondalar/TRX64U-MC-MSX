# SPDX-License-Identifier: GPL-3.0-or-later
"""Loads the vendored MSX_MiSTer pack tools (tools/CreateMSXpack/createComp.py, createDev.py) as modules, for mkmachines.py (build time) and
s5_oracle.py (the S5 test). Nothing of the vendored tree is edited or run as a script.

`python3 -I` drops the script's folder from sys.path, and createComp.py:8 / createDev.py:6 do `from tools import ...`: so the folder of the
tools goes onto sys.path here, explicitly, and the files run through runpy (run_name is not "__main__": no command line, no side effect).
The tools read their JSON tables from the current directory: `load()` changes into a work directory (a fresh one outside the vendored tree) that
holds copies of the six tables, and the caller passes every other path as an argument. No network, no subprocess."""
import contextlib
import io
import logging
import os
import runpy
import shutil
import sys
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True        # the tools' folder is the vendored tree: nothing is written into it

HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.dirname(os.path.dirname(HERE))
PACK_DIR = os.path.join(CORE, "app", "data", "msx_mister", "tools", "CreateMSXpack")
TABLES = ("block.json", "conf.json", "cart_device.json", "mapper.json", "device.json", "deviceParams.json")

sys.path.insert(0, HERE)
import msxscope  # noqa: E402


def createdev_path(pack_dir):
    """createDev.py at its vendored path (WP1 fix, being added by another Coder). Until it is there: $MSX_CREATEDEV, a file read from a clone of MSX_MiSTer at
    0aac8a51d36db9fb8ea3cf8cafa68131946982bb (tools/CreateMSXpack/createDev.py)."""
    p = os.path.join(pack_dir, "createDev.py")
    if os.path.isfile(p):
        return p
    p = os.environ.get("MSX_CREATEDEV", "")
    if os.path.isfile(p):
        return p
    sys.exit("msxoracle: createDev.py is neither in %s nor named by $MSX_CREATEDEV" % pack_dir)


class Tools:
    """createComp (cc) and createDev (cd) as module namespaces, and the constants (tools.load_constants()) read in the work directory."""

    def __init__(self, workdir, pack_dir=PACK_DIR):
        os.makedirs(workdir, exist_ok=True)
        for t in TABLES:
            shutil.copyfile(os.path.join(pack_dir, t), os.path.join(workdir, t))
        self.workdir = os.path.abspath(workdir)
        self.pack_dir = pack_dir
        old = os.getcwd()
        os.chdir(self.workdir)
        sys.path.insert(0, pack_dir)
        try:
            # a "tools" module of another folder (the repository's tools/) must not shadow the vendored one
            sys.modules.pop("tools", None)
            self.cc = runpy.run_path(os.path.join(pack_dir, "createComp.py"), run_name="oracle_createComp")
            self.cd = runpy.run_path(createdev_path(pack_dir), run_name="oracle_createDev")
            self.constants = self.cc["load_constants"]()
        finally:
            sys.path.remove(pack_dir)
            os.chdir(old)
        logging.getLogger("oracle_createDev").setLevel(logging.CRITICAL)
        logging.disable(logging.CRITICAL)

    @contextlib.contextmanager
    def cwd(self):
        old = os.getcwd()
        os.chdir(self.workdir)
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                yield
        finally:
            os.chdir(old)


def machine_files(pack_dir=PACK_DIR):
    """[(id, xml path)] of Computer/: id = 'Vendor/Stem' as createComp names its output; C-BIOS first (Q3), then by id."""
    base = os.path.join(pack_dir, "Computer")
    out = []
    for d, _, fs in os.walk(base):
        for f in fs:
            if f.endswith(".xml"):
                rel = os.path.relpath(os.path.join(d, f), base).replace(os.sep, "/")[:-4]
                out.append((rel, os.path.join(d, f)))
    out.sort(key=lambda t: (not t[0].startswith("C-BIOS/"), t[0]))
    return out


def device_names(root):
    return {(e.text or "").strip() for e in root.iter("device")}


def machine_is_out(root):
    return bool(device_names(root) & set(msxscope.MACHINES_OUT_BY_DEVICE))


def strip_devices_out(root):
    """Q2: the out devices leave the definition before anything reads it (the oracle gets the same stripped XML)."""
    for parent in list(root.iter()):
        for ch in list(parent):
            if ch.tag == "device" and (ch.text or "").strip() in msxscope.DEVICES_OUT:
                parent.remove(ch)
    return root


def load_machine(path):
    root = ET.parse(path).getroot()
    return root


def fw_files(pack_dir=PACK_DIR):
    return {"EN": os.path.join(pack_dir, "Extension", "CART_FW_EN.xml"), "JP": os.path.join(pack_dir, "Extension", "CART_FW_JP.xml")}


def strip_firmware_out(root):
    """Decision 1 (msxscope.FIRMWARE_OUT): a configuration that is out is not in the pack at all."""
    for fw in list(root):
        if fw.tag == "fw" and fw.get("name") in msxscope.FIRMWARE_OUT:
            root.remove(fw)
    return root
