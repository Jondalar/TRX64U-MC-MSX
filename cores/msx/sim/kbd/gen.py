#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# WP-R3 equivalence bench, the data side: writes build/data.inc for tb_kbd.cpp from the vendored tables and from our own files, each from its source:
#   machines.inc            the 2 positional layouts and the 29 character tables (as the pack writer sends them to the machine)
#   rtl/gen/kbd_pc.mem      the PC layout ROM (made by mif2mem.py from the vendored kbd_pc.mif, checked by sim/lint.sh)
#   app/desc.toml [rawkeys] our USB table (the only thing of ours it reads; the rest is the engine itself, compiled into the bench)
# and from this file: the HID usage -> PS/2 set 2 code table (USB HID usage tables 1.3, section 10; IBM set 2), which is the one fact the
# vendored side and our side have no common source for. The reach map (character -> a PS/2 key, shift state and PC layout that types it) is decoded
# here from the ROM with the rules of keyboard.sv S_SLOT/S_KEY; the vendored RTL then decides what the matrix is, so a wrong decode shows as a
# mismatch, not as a pass.
#   gen.py <out dir> [--mut-hid] [--mut-chr]       the controls change one entry of our table / of the character table our side gets
import re, sys, tomllib, os
HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.dirname(os.path.dirname(HERE))
out_dir = sys.argv[1]
mut_hid = "--mut-hid" in sys.argv
mut_chr = "--mut-chr" in sys.argv

s = open(CORE + "/app/lib/machines.inc").read()
i = s.index("k_kbd_layout[][512]"); j = s.index("k_kbd_chars[]")
blk = s[i:j]
L = [[int(x, 0) for x in a.replace("\n", " ").split(",") if x.strip()] for a in re.findall(r"\{([^{}]*)\}", blk[blk.index("= {") + 3:])]
assert len(L) == 2 and all(len(a) == 512 for a in L)
chars = bytes(int(x, 0) for x in re.search(r"k_kbd_chars\[\] = \{([^}]*)\}", s).group(1).replace("\n", " ").split(",") if x.strip())
offs = [int(x) for x in re.search(r"k_kbd_chars_off\[\] = \{([^}]*)\}", s).group(1).split(",")]
tables = [chars[offs[n]:offs[n + 1]] for n in range(len(offs) - 1)]
pc = [int(x, 16) for x in open(CORE + "/rtl/gen/kbd_pc.mem").read().split()]
assert len(pc) == 4096

desc = tomllib.load(open(CORE + "/app/desc.toml", "rb"))["rawkeys"]
hid, mod = list(desc["hid"]), list(desc["mod"])
if mut_hid:
    hid[0x1E] = hid[0x1F]                       # the key 1 types 2
ours = list(tables)                             # what our side gets: the table, and in the control one record's position changed
if mut_chr:
    t = bytearray(tables[0]); t[(16 + 1) * 2] ^= 1          # the position of the first record
    ours[0] = bytes(t)

# HID usage -> PS/2 set 2, 9 bits (bit 8 = E0); Pause is the 10 bit 377h that hps_io makes of the whole sequence
E = 0x100
H = {}
for u, p in zip(range(4, 30), [0x1C, 0x32, 0x21, 0x23, 0x24, 0x2B, 0x34, 0x33, 0x43, 0x3B, 0x42, 0x4B, 0x3A, 0x31, 0x44, 0x4D, 0x15, 0x2D, 0x1B, 0x2C, 0x3C, 0x2A, 0x1D, 0x22, 0x35, 0x1A]): H[u] = p
for k, p in enumerate([0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45]): H[0x1E + k] = p
H.update({0x28: 0x5A, 0x29: 0x76, 0x2A: 0x66, 0x2B: 0x0D, 0x2C: 0x29, 0x2D: 0x4E, 0x2E: 0x55, 0x2F: 0x54, 0x30: 0x5B, 0x31: 0x5D, 0x32: 0x5D, 0x33: 0x4C, 0x34: 0x52, 0x35: 0x0E, 0x36: 0x41, 0x37: 0x49, 0x38: 0x4A, 0x39: 0x58})
for k, p in enumerate([0x05, 0x06, 0x04, 0x0C, 0x03, 0x0B, 0x83, 0x0A, 0x01, 0x09, 0x78, 0x07]): H[0x3A + k] = p
H.update({0x46: E | 0x7C, 0x48: 0x377, 0x49: E | 0x70, 0x4A: E | 0x6C, 0x4B: E | 0x7D, 0x4C: E | 0x71, 0x4D: E | 0x69, 0x4E: E | 0x7A, 0x4F: E | 0x74, 0x50: E | 0x6B, 0x51: E | 0x72, 0x52: E | 0x75,
          0x53: 0x77, 0x54: E | 0x4A, 0x55: 0x7C, 0x56: 0x7B, 0x57: 0x79, 0x58: E | 0x5A, 0x59: 0x69, 0x5A: 0x72, 0x5B: 0x7A, 0x5C: 0x6B, 0x5D: 0x73, 0x5E: 0x74, 0x5F: 0x6C, 0x60: 0x75, 0x61: 0x7D, 0x62: 0x70, 0x63: 0x71, 0x64: 0x61,
          0x65: E | 0x2F, 0x87: 0x51, 0x88: 0x13, 0x89: 0x6A, 0x8A: 0x64, 0x8B: 0x67})
# the report's modifier byte: L CTRL, L SHIFT, L ALT, L GUI, R CTRL, R SHIFT, R ALT, R GUI
M = [0x14, 0x12, 0x11, E | 0x1F, E | 0x14, 0x59, E | 0x11, E | 0x27]
# what vendored and ours deliberately do differently, and the keypad keys ours adds (usage -> the PS/2 key whose cell it takes)
JIS_ONLY = {0x65, 0x8A, 0x8B}                   # usages with a cell on the JIS layout only; ours has it on both (a 50on machine reads no row 11)
JIS_ONLY_MOD = {3, 7}                           # the GUI keys
KEYPAD = {0x59: 0x16, 0x5A: 0x1E, 0x5B: 0x26, 0x5C: 0x25, 0x5D: 0x2E, 0x5E: 0x36, 0x5F: 0x3D, 0x60: 0x3E, 0x61: 0x46, 0x62: 0x45,
          0x58: 0x5A, 0x63: 0x49, 0x56: 0x4E, 0x54: 0x4A}


# the C64 keys (col * 8 + row) -> the PC key at the same place, PS/2 set 2: the reference the by-position mode is checked against (by sim/kbd/kbd.sh)
C64PC = {0: 0x66, 1: 0x5A, 2: 0x174, 3: 0x58, 4: 0x05, 5: 0x04, 6: 0x03, 7: 0x172,
         8: 0x26, 9: 0x1D, 10: 0x1C, 11: 0x25, 12: 0x1A, 13: 0x1B, 14: 0x24,
         16: 0x2E, 17: 0x2D, 18: 0x23, 19: 0x36, 20: 0x21, 21: 0x2B, 22: 0x2C, 23: 0x22,
         24: 0x3D, 25: 0x35, 26: 0x34, 27: 0x3E, 28: 0x32, 29: 0x33, 30: 0x3C, 31: 0x2A,
         32: 0x46, 33: 0x43, 34: 0x3B, 35: 0x45, 36: 0x3A, 37: 0x42, 38: 0x44, 39: 0x31,
         40: 0x4E, 41: 0x4D, 42: 0x4B, 43: 0x55, 44: 0x49, 45: 0x4C, 46: 0x54, 47: 0x41,
         48: 0x5D, 49: 0x5B, 50: 0x52, 51: 0x16C, 53: 0x0E, 54: 0x51, 55: 0x4A,
         56: 0x16, 57: 0x76, 59: 0x1E, 60: 0x29, 62: 0x15, 63: 0x17C}
C64SHIFT = {0: 0x170, 2: 0x16B, 3: 0x171, 4: 0x06, 5: 0x0C, 6: 0x78, 7: 0x175}   # the key with the C64 SHIFT: the PC key it stands for

def _lg(sv):
    return [(ord(sv[0]) if sv else 0, ord(sv[1]) if len(sv) > 1 else 0)]
_LEG = {8: "3#", 9: "wW", 10: "aA", 11: "4$", 12: "zZ", 13: "sS", 14: "eE", 16: "5%", 17: "rR", 18: "dD", 19: "6&", 20: "cC", 21: "fF", 22: "tT", 23: "xX",
        24: "7'", 25: "yY", 26: "gG", 27: "8(", 28: "bB", 29: "hH", 30: "uU", 31: "vV", 32: "9)", 33: "iI", 34: "jJ", 35: "0\0", 36: "mM", 37: "kK", 38: "oO", 39: "nN",
        40: "+\0", 41: "pP", 42: "lL", 43: "-\0", 44: ".>", 45: ":[", 46: "@\0", 47: ",<", 49: "*\0", 50: ";]", 53: "=\0", 54: "^\0", 55: "/?",
        56: "1!", 59: "2\"", 62: "qQ"}
C64CHR = [(0, 0)] * 64
C64CHR = [list(_lg(_LEG[i])[0]) if i in _LEG else [0, 0] for i in range(64)]
C64CHR[48] = [0xA3, 0]

# the reach map: character -> (PC layout, PS/2 code, shift, altgr), by the rules of keyboard.sv
reach = {}
for P in range(1, 17):
    dirw = pc[2 * (P - 1)], pc[2 * (P - 1) + 1]
    b = dirw[0] & 0xFFF
    if b == 0:
        continue
    lay_altgr = (dirw[1] >> 15) & 1
    for code in list(range(0x80)) + [0x14A]:
        c7 = 0x7F if code & 0x100 else code & 0x7F
        sl = pc[32 + c7]
        if sl & 0x8000:
            continue
        for sh in (0, 1):
            for ag in ((0, 1) if lay_altgr else (0,)):
                a = b + ((0x100 | (sl & 0xF)) if sl & 0x40 else ((ag << 7) | (sh << 6) | (sl & 0x3F)))
                ch = pc[a]
                if ch == 0 or (ch >> 4) == 0xFFF:
                    continue
                reach.setdefault(ch, (P, code, sh, ag))

def arr(name, vals, typ="int"):
    return "static const %s %s[] = {%s};\n" % (typ, name, ",".join(str(v) for v in vals))

os.makedirs(out_dir, exist_ok=True)
with open(out_dir + "/data.inc", "w") as f:
    f.write("// generated by sim/kbd/gen.py\n")
    for n in range(2): f.write(arr("k_layout%d" % n, L[n], "unsigned char"))
    f.write(arr("k_hid", hid)); f.write(arr("k_mod", mod))
    f.write("static const int k_nhid = %d;\n" % len(hid))
    f.write("static const int k_ntab = %d;\n" % len(tables))
    for n, t in enumerate(tables): f.write(arr("k_tab%d" % n, list(t), "unsigned char"))
    for n, t in enumerate(ours): f.write(arr("k_our%d" % n, list(t), "unsigned char"))
    f.write("static const unsigned char *k_ours[] = {%s};\n" % ",".join("k_our%d" % n for n in range(len(ours))))
    f.write("static const unsigned char *k_tabs[] = {%s};\nstatic const int k_tablen[] = {%s};\n" % (",".join("k_tab%d" % n for n in range(len(tables))), ",".join(str(len(t)) for t in tables)))
    f.write("static const int k_hid2ps2[][2] = {%s};\n" % ",".join("{%d,%d}" % (u, p) for u, p in sorted(H.items())))
    f.write("static const int k_nhid2ps2 = %d;\n" % len(H))
    f.write("static const int k_modps2[8] = {%s};\n" % ",".join(str(m) for m in M))
    f.write(arr("k_jisonly", sorted(JIS_ONLY))); f.write("static const int k_njisonly = %d;\n" % len(JIS_ONLY))
    f.write("static const int k_keypad[][2] = {%s};\n" % ",".join("{%d,%d}" % (u, p) for u, p in sorted(KEYPAD.items())))
    f.write("static const int k_nkeypad = %d;\n" % len(KEYPAD))
    f.write("static const int k_reach[][5] = {%s};\n" % ",".join("{%d,%d,%d,%d,%d}" % (c, *v) for c, v in sorted(reach.items())))
    f.write("static const int k_nreach = %d;\n" % len(reach))
    f.write("static const int k_c64pc[][2] = {%s};\nstatic const int k_nc64pc = %d;\n" % (",".join("{%d,%d}" % kv for kv in sorted(C64PC.items())), len(C64PC)))
    f.write("static const int k_c64sh[][2] = {%s};\nstatic const int k_nc64sh = %d;\n" % (",".join("{%d,%d}" % kv for kv in sorted(C64SHIFT.items())), len(C64SHIFT)))
    f.write("static const unsigned short k_c64chr[64][2] = {%s};\n" % ",".join("{%d,%d}" % tuple(c) for c in C64CHR))
print("gen.py: %d tables, %d reachable characters, hid %d entries" % (len(tables), len(reach), len(hid)))
