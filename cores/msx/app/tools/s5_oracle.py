#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""The oracle of S5 (app/tests/test_pack.cc): the vendored createComp.py and createDev.py write the packs the pack writer must equal byte for byte.

  python3 -I s5_oracle.py --variant NAME --out DIR [--pack-dir DIR] [--scope] [--drop-extra DEVICE ...] [--drop-block]

DIR must be empty or new. It gets: roms/ (the ROM files of the variant), index.txt ("<SHA1 of the definition> <size> <path>" per file the writer is
offered), packs/<Vendor>/<Name>.msx (the pack createComp.py wrote) or .fail (it wrote none) with .missing (the ROMs it named, as it prints them), fw/EN.msx and
fw/JP.msx (createDev.py), fw/EN.missing, fw/JP.missing (the firmware ROMs not offered: "<name> <SHA1>").
With --scope (S5.6, Q2's scope rule): the same packs are also written from the definitions as vendored, without the Q2 strip (unstripped/<id>.msx,
fw/EN.unstripped.msx, fw/JP.unstripped.msx), and scope.txt lists per machine what the strip took out of its pack: "<id> TAB <record hex> ...", 8-byte
records; "UNALIGNED <id>" when the difference is not made of whole records. --drop-extra DEVICE strips that device as well (a control: it must show in scope.txt); --drop-block also takes the ROM and mapper of the block the out device sits in.

Variants. Real ROMs exist only for C-BIOS (no other ROM is in the tree, none is made here); every other ROM of a definition is a generated stand-in whose bytes
come from a hash chain, and whose SHA1 is written into a copy of the definition (the oracle matches ROMs by SHA1), so the oracle and the writer see the same
machine with different ROM sizes:
  cbios    the machines that need only C-BIOS ROMs, with the real files; firmware ROMs: none
  s0       every machine, stand-ins of the usual sizes (multiples of 16 KiB, mirrored ones small); firmware ROMs: all
  s1       every machine, stand-ins of odd sizes (1 byte .. 128 KiB, not multiples of 16 KiB); firmware ROMs: the first by SHA1 (Game Master 2) only
  s2       every machine, more odd sizes and some empty files; firmware ROMs: none
  s0miss   s0 with every third ROM not offered; firmware ROMs: the second by SHA1 (FM-PAC EN) only
  short    like s0, but a ROM whose definition gives a size is shorter than skip + size, by one byte or by more than a block (packs: .short names those ROMs, .broken marks a pack whose
           ROM record promises other bytes than follow; firmware ROMs: all)
The createComp.py / createDev.py run in this process through msxoracle.py (no subprocess, no network); the working directory is a fresh one inside DIR."""
import argparse
import copy
import hashlib
import os
import shutil
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import msxoracle  # noqa: E402
import msxscope  # noqa: E402

CHOICES1 = [1, 4096, 8192, 12288, 16384, 16385, 24576, 32768, 40000, 65536, 131072]
CHOICES2 = [0, 16384, 100, 20000, 49152, 8192, 65535, 70000, 32768, 1024]


def conv(cc, v):
    return None if v is None else cc["convert_to_int"](v)


LISTED = set()      # SHA1s that sit in a block with several ROMs (createComp.py's ROM_LIST)
SIZED = set()       # SHA1s that some definition gives a size (the "short" variant makes those files too short)


def collect(roots, cc):
    """sha1 -> (minimum size, mirrored somewhere) over memory ROMs and device ROMs"""
    need = {}
    for root in roots:
        for blk in root.iter("block"):
            mem = [m for m in blk.findall("memory") if (m.text or "").strip() == "ROM" and "SHA1" in m.attrib]
            if len(mem) > 1:
                LISTED.update(m.attrib["SHA1"].lower() for m in mem)

    def add(sha1, skip, size, mirror):
        sha1 = sha1.lower()
        lo = (skip + size) if size else (skip + 1 if skip else 0)
        if size:
            SIZED.add(sha1)
        old = need.get(sha1, (0, False))
        need[sha1] = (max(old[0], lo), old[1] or mirror)

    for root in roots:
        for el in root.iter("memory"):
            if (el.text or "").strip() == "ROM" and "SHA1" in el.attrib:
                a = el.attrib
                add(a["SHA1"], conv(cc, a.get("skip")) or 0, conv(cc, a.get("size")), a.get("mirror") == "1")
        for el in root.iter("device"):
            if "ROM_SHA1" in el.attrib:
                a = el.attrib
                add(a["ROM_SHA1"], conv(cc, a.get("rom_skip")) or 0, conv(cc, a.get("rom_size")), False)
    return need


def collect_fw(root, cc):
    need = {}
    for blk in root.iter("block"):
        s, f = blk.find("SHA1"), blk.find("filename")
        if s is not None:
            a = s.attrib
            skip, size = conv(cc, a.get("skip")) or 0, conv(cc, a.get("size"))
            if size:
                SIZED.add(s.text.strip().lower())
            need[s.text.strip().lower()] = ((skip + size) if size else (skip + 1 if skip else 0), False, f.text.strip() if f is not None else "?")
    return need


def pick_size(variant, sha1, lo, mirror):
    h = int(sha1[:8], 16)
    if variant == "short" and sha1 in SIZED:
        return lo - 1 if h % 2 else max(lo - 16385, 0)        # one byte short (the pack stays whole) or a block and a byte short (it does not)
    if variant in ("s0", "s0miss", "short"):
        n = 8192 * (1 + (h >> 3) % 2) if mirror else 16384 * (1 + h % 4)
        return n if n >= lo else (lo + 16383) // 16384 * 16384
    if variant == "s1":
        n = CHOICES1[(h >> 2) % len(CHOICES1)]
        return n if n >= lo else lo + h % 7
    if sha1 in LISTED and h % 2 == 0 and not lo:
        return 0                                  # an empty ROM inside a list: createComp.py divides by zero and writes no pack
    n = CHOICES2[(h >> 4) % len(CHOICES2)]
    return n if (n >= lo and (n or not lo)) else max(lo, 1)


def standin(seed, size):
    out = bytearray()
    ctr = 0
    while len(out) < size:
        out += hashlib.sha256(seed + ctr.to_bytes(4, "big")).digest()
        ctr += 1
    return bytes(out[:size])


def rewrite(root, mapping):
    for el in root.iter("memory"):
        if "SHA1" in el.attrib and el.attrib["SHA1"].lower() in mapping:
            el.attrib["SHA1"] = mapping[el.attrib["SHA1"].lower()]
    for el in root.iter("device"):
        if "ROM_SHA1" in el.attrib and el.attrib["ROM_SHA1"].lower() in mapping:
            el.attrib["ROM_SHA1"] = mapping[el.attrib["ROM_SHA1"].lower()]
    for el in root.iter("SHA1"):
        if el.text and el.text.strip().lower() in mapping:
            el.text = mapping[el.text.strip().lower()]


def short_refs(root, sizes, cc):
    """The ROMs of a definition whose offered file is shorter than skip + size, as the message the writer gives (read from the XML, before the SHA1s are rewritten)."""
    out = []

    def chk(sha1, skip, size, name):
        sha1 = sha1.lower()
        if size and sha1 in sizes and sizes[sha1] < skip + size:
            m = "ROM file %s has %d bytes, its definition needs %d (skip + size)" % (name, sizes[sha1], skip + size)
            if m not in out:
                out.append(m)

    for el in root.iter("memory"):
        if (el.text or "").strip() == "ROM" and "SHA1" in el.attrib:
            a = el.attrib
            chk(a["SHA1"], conv(cc, a.get("skip")) or 0, conv(cc, a.get("size")), a.get("filename", "?"))
    for el in root.iter("device"):
        if "ROM_SHA1" in el.attrib:
            a = el.attrib
            chk(a["ROM_SHA1"], conv(cc, a.get("rom_skip")) or 0, conv(cc, a.get("rom_size")), (el.text or "").strip() + " ROM")
    return out


def watch(cc, state):
    """Wraps createComp.py's block record writer: a ROM record promises blocks x 16 KiB; the next record must start that far on (state["broken"] otherwise).
    The last ROM record of a pack is not judged."""
    g = cc["create_msx_conf"].__globals__
    orig = g.get("_s5_orig") or g["add_block_type_to_file"]
    g["_s5_orig"] = orig

    def wrapped(address, typ, params, outfile, constants):
        pos = outfile.tell()
        pend = state["pend"]
        if pend and pos - pend[1] != pend[0]:
            state["broken"] = True
        state["pend"] = None
        promise = (params[0] | params[1] << 8) * 16384
        orig(address, typ, params, outfile, constants)
        if typ == "ROM":
            state["pend"] = (promise, outfile.tell())

    g["add_block_type_to_file"] = wrapped


def first_diff(a, i, b, j):
    while a[i:i + 4096] == b[j:j + 4096] and i < len(a) and j < len(b):
        i += 4096
        j += 4096
    while i < len(a) and j < len(b) and a[i] == b[j]:
        i += 1
        j += 1
    return i, j


def dropped(stripped, full):
    """The records `full` has and `stripped` lacks, as a list of 8-byte records (hex), or None when the difference is not whole records."""
    out = []
    i = j = 0
    while True:
        i, j = first_diff(stripped, i, full, j)
        if i >= len(stripped) and j >= len(full):
            return out
        i &= ~7
        j &= ~7
        k = 8
        while True:
            if j + k > len(full):
                return None
            if full[j + k:j + k + 256] == stripped[i:i + 256] and (i + 256 <= len(stripped) or len(full) - j - k == len(stripped) - i):
                break
            k += 8
        out.extend(full[j + n:j + n + 8].hex() for n in range(0, k, 8))
        j += k


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--variant", required=True, choices=["cbios", "s0", "s1", "s2", "s0miss", "short"])
    ap.add_argument("--scope", action="store_true")
    ap.add_argument("--drop-extra", action="append", default=[])
    ap.add_argument("--drop-block", action="store_true")
    ap.add_argument("--out", required=True)
    ap.add_argument("--pack-dir", default=msxoracle.PACK_DIR)
    a = ap.parse_args()
    out = os.path.abspath(a.out)
    if os.path.exists(out) and os.listdir(out):
        sys.exit("s5_oracle: %s is not empty" % out)
    work = os.path.join(out, "work")
    t = msxoracle.Tools(work, a.pack_dir)
    cc = t.cc
    v = a.variant

    machines = []
    for mid, path in msxoracle.machine_files(a.pack_dir):
        root = msxoracle.load_machine(path)
        if msxoracle.machine_is_out(root):
            continue
        orig = copy.deepcopy(root)
        machines.append((mid, msxoracle.strip_devices_out(root, msxscope.DEVICES_OUT + tuple(a.drop_extra), a.drop_block), orig))
    need = collect([r for _, r, _ in machines] + ([o for _, _, o in machines] if a.scope else []), cc)

    cbios_dir = os.path.join(a.pack_dir, "ROM", "cbios")
    real = {}
    if v == "cbios":
        for f in sorted(os.listdir(cbios_dir)):
            real[hashlib.sha1(open(os.path.join(cbios_dir, f), "rb").read()).hexdigest()] = os.path.join(cbios_dir, f)
        machines = [(m, r, o) for m, r, o in machines if all(s in real for s in collect([r], cc))]
        rom_dirs = [cbios_dir]
    else:
        rom_dirs = [os.path.join(out, "roms")]
    index, mapping, sizes = [], {}, {}
    os.makedirs(os.path.join(out, "roms"), exist_ok=True)

    fwroots = {}
    for region, path in msxoracle.fw_files(a.pack_dir).items():
        fwroots[region] = msxoracle.strip_firmware_out(ET.parse(path).getroot())
    fwneed = {}
    for r in fwroots.values():
        fwneed.update(collect_fw(r, cc))
    fw_order = sorted(fwneed)
    fw_present = {"cbios": set(), "s0": set(fw_order), "short": set(fw_order), "s1": set(fw_order[:1]), "s2": set(), "s0miss": set(fw_order[1:2])}[v]

    if v == "cbios":
        for s, p in real.items():
            index.append((s, os.path.getsize(p), p))
            sizes[s] = os.path.getsize(p)
    else:
        for i, sha1 in enumerate(sorted(set(need) | set(fwneed))):
            lo, mirror = need.get(sha1, (0, False))[0], need.get(sha1, (0, False))[1]
            if sha1 in fwneed:
                lo = max(lo, fwneed[sha1][0])
            if sha1 in fwneed and sha1 not in fw_present:
                continue
            if sha1 not in fwneed and v == "s0miss" and i % 3 == 0:
                continue
            data = standin(("%s:%s" % (v, sha1)).encode(), pick_size(v, sha1, lo, mirror))
            p = os.path.join(out, "roms", sha1 + ".rom")
            with open(p, "wb") as f:
                f.write(data)
            mapping[sha1] = hashlib.sha1(data).hexdigest()
            sizes[sha1] = len(data)
            index.append((sha1, len(data), p))
    with open(os.path.join(out, "index.txt"), "w") as f:
        for sha1, size, p in sorted(index):
            f.write("%s %d %s\n" % (sha1, size, p))

    files = t.cc["find_files_with_sha1"](rom_dirs)
    xmldir = os.path.join(work, "xml")
    packs = os.path.join(out, "packs")
    n_ok = n_fail = 0
    scope = []
    for mid, root, orig in machines:
        shorts = short_refs(root, sizes, cc) if v == "short" else []
        rewrite(root, mapping)
        vendor, _, stem = mid.rpartition("/")
        os.makedirs(os.path.join(xmldir, vendor), exist_ok=True)
        ET.ElementTree(root).write(os.path.join(xmldir, mid + ".xml"), encoding="utf-8", xml_declaration=True)
        state = {"pend": None, "broken": False}
        watch(cc, state)
        with t.cwd():
            res = cc["create_msx_conf"](stem, vendor, files, t.constants, os.path.join(work, "packs"), xmldir)
        dst = os.path.join(packs, mid)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if res["written"]:
            shutil.copyfile(res["written"], dst + ".msx")
            n_ok += 1
        else:
            with open(dst + ".fail", "w") as f:
                f.write(res.get("error", "") + "\n")
            n_fail += 1
        if res["missing"]:
            with open(dst + ".missing", "w") as f:
                f.write("\n".join(res["missing"]) + "\n")
        if shorts:
            with open(dst + ".short", "w") as f:
                f.write("\n".join(shorts) + "\n")
        if state["broken"]:
            open(dst + ".broken", "w").close()
        if a.scope and res["written"]:
            rewrite(orig, mapping)
            uxml = os.path.join(work, "uxml")
            os.makedirs(os.path.join(uxml, vendor), exist_ok=True)
            ET.ElementTree(orig).write(os.path.join(uxml, mid + ".xml"), encoding="utf-8", xml_declaration=True)
            with t.cwd():
                ures = cc["create_msx_conf"](stem, vendor, files, t.constants, os.path.join(work, "upacks"), uxml)
            if not ures["written"]:
                scope.append("UNALIGNED %s (no pack from the vendored definition)" % mid)
                continue
            sp, fp = open(res["written"], "rb").read(), open(ures["written"], "rb").read()
            os.makedirs(os.path.dirname(os.path.join(out, "unstripped", mid)), exist_ok=True)
            shutil.copyfile(ures["written"], os.path.join(out, "unstripped", mid + ".msx"))
            if sp != fp:
                recs = dropped(sp, fp)
                scope.append("UNALIGNED %s" % mid if recs is None else "%s\t%s" % (mid, " ".join(recs)))

    # firmware packs
    fwdir = os.path.join(out, "fw")
    os.makedirs(fwdir, exist_ok=True)
    fwxml = os.path.join(work, "fwxml")
    os.makedirs(fwxml, exist_ok=True)
    cd = t.cd
    # run_path hands back a copy of the module's globals: the functions read the original, which is their __globals__
    cd["create_fw_conf"].__globals__["XML_DIR"] = fwxml
    cd["create_fw_conf"].__globals__["DIR_SAVE"] = fwdir
    fwfiles = cd["find_files_with_sha1"](rom_dirs)
    for region in ("EN", "JP"):
        root = fwroots[region]
        missing = []
        for blk in root.iter("block"):
            s, f = blk.find("SHA1"), blk.find("filename")
            if s is not None:
                sha1 = s.text.strip().lower()
                if sha1 not in fw_present and (sha1, f.text.strip()) not in missing:
                    missing.append((sha1, f.text.strip()))
        rewrite(root, mapping)
        ET.ElementTree(root).write(os.path.join(fwxml, "CART_FW_%s.xml" % region), encoding="utf-8", xml_declaration=True)
        with t.cwd():
            cd["create_fw_conf"]("CART_FW_%s" % region, ".", fwfiles, t.constants)
        os.replace(os.path.join(fwdir, "CART_FW_%s.msx" % region), os.path.join(fwdir, region + ".msx"))
        if a.scope:
            full = ET.parse(msxoracle.fw_files(a.pack_dir)[region]).getroot()
            rewrite(full, mapping)
            ET.ElementTree(full).write(os.path.join(fwxml, "CART_FW_%s_U.xml" % region), encoding="utf-8", xml_declaration=True)
            with t.cwd():
                cd["create_fw_conf"]("CART_FW_%s_U" % region, ".", fwfiles, t.constants)
            os.replace(os.path.join(fwdir, "CART_FW_%s_U.msx" % region), os.path.join(fwdir, region + ".unstripped.msx"))
        with open(os.path.join(fwdir, region + ".missing"), "w") as f:
            for sha1, name in missing:
                f.write("%s %s\n" % (name, sha1))
    if a.scope:
        with open(os.path.join(out, "scope.txt"), "w") as f:
            f.write("".join(l + "\n" for l in scope))
    shutil.rmtree(work)
    print("s5_oracle %s: %d packs written, %d not written, firmware EN %d bytes, JP %d bytes" % (
        v, n_ok, n_fail, os.path.getsize(os.path.join(fwdir, "EN.msx")), os.path.getsize(os.path.join(fwdir, "JP.msx"))))


if __name__ == "__main__":
    main()
