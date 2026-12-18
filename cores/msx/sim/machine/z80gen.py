# SPDX-License-Identifier: GPL-3.0-or-later
"""The Z80 test program of the machine bench (WP6, docs/specs/msx-architecture.md 9.2) and its expected signature.

    python3 -I z80gen.py --rom out.rom --sig out.sig [--list out.lst] [--stats]

The ROM (32 KiB) takes the place of C-BIOS's main ROM in the MSX1 pack (tb_machine --rom cbios_main_msx1_eu.rom=out.rom): the CPU starts at 0000h with it.
It switches page 3 to the RAM, then runs groups of tests. A group is a list of instructions (as bytes) and a number of vectors per instruction; a vector is a
machine state (registers, a memory operand) made by a small generator (an additive lagged Fibonacci generator with a bias towards 00 01 7F 80 FF 0F F0 FE),
loaded, one instruction executed from RAM, the state saved, and the bytes the group names folded into the group's CRC-32. The expected CRC of every group is what the
reference model (z80model.py) computes for the same vectors; the program compares them and writes the record

    +0  4 bytes  the magic "Z", "8", "0", "T" (built by code, written last)     +4  status: 0 = every group matches, else 1 + the first group that does not
    +5  number of groups     +6  vectors run (16 bit)     +8  CRC-32 of the table of measured group CRCs     +12  4 bytes 0
    +16 the measured group CRCs, 4 bytes each

into the RAM. tb_machine --sig finds the record and prints it; sim/machine/machine.sh compares the 16 bytes and the table with the expected ones this program prints.
Groups of two kinds: vector groups (above) and script groups (control flow, interrupt-flag and R/I register behaviour: straight-line code that folds one byte per case).
"""
import argparse
import sys
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from z80asm import assemble
from z80model import Z80, S, Z, Y, H, X, PV, N, C

CUR = 0xC400            # the 16-byte state of a vector; the memory operand is its first two bytes
BUF1, BUF2 = 0xC5C0, 0xC5D0     # low byte 0xC0: OUTI's k = data + L carries for most data (a window of 16 bytes each)
INSB = 0xC900
RING = 0xC800
REC = 0xC100
STK = 0xFE00            # stack of the script groups
FIELDS = ["m0", "m1", "IYl", "IYh", "IXl", "IXh", "L", "H", "E", "D", "C", "B", "F", "A", "SPl", "SPh"]
PAIRS = {"M": ["m0", "m1"], "IY": ["IYl", "IYh"], "IX": ["IXl", "IXh"], "HL": ["L", "H"], "DE": ["E", "D"], "BC": ["C", "B"], "AF": ["F", "A"], "SP": ["SPl", "SPh"]}
EDGE = [0x00, 0x01, 0x7F, 0x80, 0xFF, 0x0F, 0xF0, 0xFE]
SH_BC, SH_DE, SH_HL, SH_AF = 0x1234, 0x5678, 0x9ABC, 0xDEF0


def mask_of(spec):
    names = []
    for tok in spec.replace(",", " ").split():
        names += PAIRS.get(tok, [tok])
    for n in names:
        assert n in FIELDS, n
    return sum(1 << FIELDS.index(n) for n in set(names))


def base_state(**kw):
    st = {"m0": 0xA5, "m1": 0x5A, "IY": 0x1357, "IX": 0x2468, "HL": 0x9ABC, "DE": 0x5678, "BC": 0x1234, "AF": 0x4A21, "SP": 0x3C3C}
    st.update(kw)
    out = [0] * 16
    for k, v in st.items():
        if k in PAIRS:
            lo, hi = PAIRS[k]
            out[FIELDS.index(lo)] = v & 255
            out[FIELDS.index(hi)] = v >> 8
        else:
            out[FIELDS.index(k)] = v & 255
    return out


# The vectors per instruction below are written for a long run; the program that is built uses VEC_SCALE of them (at least one), so that the whole run is
# about 50 million machine clocks (see sim/machine/machine.sh for the time it takes). z80gen.py --scale 1 builds the long one.
VEC_SCALE = 0.4


class Group:
    def __init__(self, name, insns, nvec, fill="AF", fold="AF", kind=0, base=None, flags=0, fmask=0xFF):
        nvec = max(1, int(round(nvec * VEC_SCALE)))
        self.name, self.insns, self.nvec, self.kind = name, [bytes(i) for i in insns], nvec, kind
        self.fill, self.fold, self.fmask, self.flags = mask_of(fill), mask_of(fold), fmask, flags
        self.base = base_state(**(base or {}))
        self.script = None


class Script:
    def __init__(self, name, asm, expect):
        self.name, self.asm, self.expect = name, asm, expect       # expect: the bytes the code folds, in order


# ---- the instruction lists ----
R = ["B", "C", "D", "E", "H", "L", "(HL)", "A"]
K1 = dict(HL=CUR, IX=CUR - 5, IY=CUR + 3, BC=CUR, DE=CUR + 1)
IMMS = [0x00, 0x01, 0x7F, 0x80, 0xFF, 0x55]


def build_groups():
    G = []
    # 8-bit ALU, one group per source register (the registers filled are A, F and that one)
    for r in (0, 1, 2, 3, 4, 5, 7):
        G.append(Group("alu_" + R[r], [[0x80 | op << 3 | r] for op in range(8)], 12, fill="AF " + R[r], fold="AF"))
    G.append(Group("alu_(HL)", [[0x80 | op << 3 | 6] for op in range(8)], 12, fill="AF M", fold="AF M", kind=0, base=K1))
    G.append(Group("alu_n", [[0xC6 | op << 3, n] for op in range(8) for n in IMMS], 6, fill="AF", fold="AF"))
    G.append(Group("alu_(IX+5)", [[0xDD, 0x80 | op << 3 | 6, 5] for op in range(8)], 8, fill="AF M", fold="AF M", base=K1))
    G.append(Group("alu_(IY-3)", [[0xFD, 0x80 | op << 3 | 6, 0xFD] for op in range(8)], 8, fill="AF M", fold="AF M", base=K1))
    # INC / DEC r
    G.append(Group("incdec_r", [[0x04 | y << 3 | d] for y in (0, 1, 2, 3, 4, 5, 7) for d in (0, 1)], 10, fill="AF BC DE HL", fold="AF BC DE HL"))
    G.append(Group("incdec_(HL)", [[0x34], [0x35], [0xDD, 0x34, 5], [0xDD, 0x35, 5], [0xFD, 0x34, 0xFD], [0xFD, 0x35, 0xFD]], 12, fill="AF M", fold="AF M", base=K1))
    # misc accumulator and flag instructions; SCF/CCF take F3/F5 from the previous instruction's flag write on a real Z80 (Q): masked
    G.append(Group("daa", [[0x27]], 40, fill="AF", fold="AF"))
    G.append(Group("acc_ops", [[0x07], [0x0F], [0x17], [0x1F], [0x2F], [0xED, 0x44], [0xED, 0x4C], [0xED, 0x54], [0xED, 0x5C], [0xED, 0x64], [0xED, 0x6C], [0xED, 0x74], [0xED, 0x7C]], 24, fill="AF", fold="AF"))
    G.append(Group("scf_ccf", [[0x37], [0x3F]], 16, fill="AF", fold="AF", fmask=0xD7))
    # 8-bit loads
    G.append(Group("ld_r_r", [[0x40 | d << 3 | s] for d in (0, 1, 2, 3, 4, 5, 7) for s in (0, 1, 2, 3, 4, 5, 7)], 2, fill="BC DE HL A", fold="BC DE HL A"))
    G.append(Group("ld_r_n", [[0x06 | d << 3, n] for d in (0, 1, 2, 3, 4, 5, 7) for n in (0x00, 0x80, 0xFF)], 1, fill="BC DE HL A", fold="BC DE HL A"))
    G.append(Group("ld_mem", [[0x46 | d << 3] for d in (0, 1, 2, 3, 4, 5, 7)] + [[0x70 | s] for s in (0, 1, 2, 3, 4, 5, 7)] + [[0x36, 0x99], [0x0A], [0x1A], [0x02], [0x12], [0x3A, CUR & 255, CUR >> 8], [0x32, (CUR + 1) & 255, (CUR + 1) >> 8],
                                                                                                                    [0x3A, (CUR + 1) & 255, (CUR + 1) >> 8], [0x32, CUR & 255, CUR >> 8]], 4, fill="AF M", fold="AF BC DE HL M", base=dict(K1, BC=CUR, DE=CUR + 1)))
    ixmem = []
    for pre, d in ((0xDD, 5), (0xFD, 0xFD)):
        for r in (0, 1, 2, 3, 4, 5, 7):
            ixmem.append([pre, 0x46 | r << 3, d])
            ixmem.append([pre, 0x70 | r, d])
        ixmem.append([pre, 0x36, d, 0x66])
    G.append(Group("ld_(IXY+d)", ixmem, 3, fill="AF BC DE HL M", fold="AF BC DE HL M", base=K1))
    # undocumented: the halves of IX and IY
    und = []
    for pre in (0xDD, 0xFD):
        for d in (4, 5):
            for s in (0, 1, 2, 3, 4, 5, 7):
                und.append([pre, 0x40 | d << 3 | s])
                und.append([pre, 0x40 | s << 3 | d])
            und.append([pre, 0x06 | d << 3, 0x3C])
            und.append([pre, 0x04 | d << 3])
            und.append([pre, 0x05 | d << 3])
        for op in range(8):
            for s in (4, 5):
                und.append([pre, 0x80 | op << 3 | s])
    G.append(Group("undoc_ixy_halves", und, 4, fill="AF BC DE IX IY", fold="AF BC DE IX IY"))
    # 16-bit loads
    G.append(Group("ld_rr_nn", [[0x01 | p << 4, 0x34, 0x12] for p in range(4)] + [[0xDD, 0x21, 0xCD, 0xAB], [0xFD, 0x21, 0xCD, 0xAB], [0xF9], [0xDD, 0xF9], [0xFD, 0xF9]], 2, fill="BC DE HL IX IY SP", fold="BC DE HL IX IY SP"))
    nnl, nnh = CUR & 255, CUR >> 8
    G.append(Group("ld_rr_(nn)", [[0x2A, nnl, nnh], [0x22, nnl, nnh], [0xDD, 0x2A, nnl, nnh], [0xDD, 0x22, nnl, nnh], [0xFD, 0x2A, nnl, nnh], [0xFD, 0x22, nnl, nnh]]
                   + [[0xED, 0x4B | p << 4, nnl, nnh] for p in range(4)] + [[0xED, 0x43 | p << 4, nnl, nnh] for p in range(4)], 6, fill="BC DE HL IX IY M", fold="BC DE HL IX IY M SP",
                   base=dict(SP=0x3C3C)))
    # stack
    G.append(Group("push", [[0xC5], [0xD5], [0xE5], [0xF5], [0xDD, 0xE5], [0xFD, 0xE5]], 8, fill="BC DE HL AF IX IY", fold="SP M", base=dict(SP=CUR + 2)))
    G.append(Group("pop", [[0xC1], [0xD1], [0xE1], [0xF1], [0xDD, 0xE1], [0xFD, 0xE1]], 8, fill="M", fold="BC DE HL AF IX IY SP", base=dict(SP=CUR)))
    G.append(Group("ex_sp", [[0xE3], [0xDD, 0xE3], [0xFD, 0xE3]], 8, fill="M HL IX IY", fold="M HL IX IY SP", base=dict(SP=CUR)))
    G.append(Group("ex_de_hl_af", [[0xEB], [0x08], [0x08, 0x08], [0x08, 0xEB]], 8, fill="BC DE HL AF", fold="BC DE HL AF"))
    # EXX in pairs (a single EXX would leave the harness's own registers swapped); the shadow set is made visible by pushing it
    G.append(Group("exx", [[0xD9, 0x03, 0x13, 0x23, 0xD9], [0xD9, 0xC5, 0xD9], [0xD9, 0xD5, 0xD9], [0xD9, 0xE5, 0xD9], [0xD9, 0xD9]], 8, fill="BC DE HL AF", fold="BC DE HL AF M SP", base=dict(SP=CUR + 2)))
    # 16-bit arithmetic
    G.append(Group("add16", [[0x09 | p << 4] for p in range(4)] + [[0xDD, 0x09 | p << 4] for p in (0, 1, 2, 3)] + [[0xFD, 0x09 | p << 4] for p in (0, 1, 2, 3)], 12, fill="BC DE HL IX IY SP F", fold="HL IX IY F"))
    G.append(Group("adc_sbc16", [[0xED, 0x4A | p << 4] for p in range(4)] + [[0xED, 0x42 | p << 4] for p in range(4)], 16, fill="BC DE HL SP F", fold="HL F"))
    G.append(Group("incdec16", [[0x03 | p << 4] for p in range(4)] + [[0x0B | p << 4] for p in range(4)] + [[0xDD, 0x23], [0xDD, 0x2B], [0xFD, 0x23], [0xFD, 0x2B]], 4, fill="BC DE HL IX IY SP", fold="BC DE HL IX IY SP"))
    # CB: rotate and shift, BIT/RES/SET on registers
    for r in (0, 1, 2, 3, 4, 5, 7):
        G.append(Group("cb_rot_" + R[r], [[0xCB, y << 3 | r] for y in range(8)], 12, fill="AF " + R[r], fold="AF " + R[r]))
    G.append(Group("cb_bit_res_set", [[0xCB, 0x40 | y << 3 | r] for y in range(8) for r in (0, 1, 2, 3, 4, 5, 7)] + [[0xCB, 0x80 | y << 3 | r] for y in range(8) for r in (0, 1, 2, 3, 4, 5, 7)] + [[0xCB, 0xC0 | y << 3 | r] for y in range(8) for r in (0, 1, 2, 3, 4, 5, 7)], 2,
                   fill="AF BC DE HL", fold="AF BC DE HL"))
    cbmem = []
    for y in range(8):
        cbmem.append([0xCB, y << 3 | 6])
    for y in range(8):
        cbmem.append([0xCB, 0x80 | y << 3 | 6])
        cbmem.append([0xCB, 0xC0 | y << 3 | 6])
    G.append(Group("cb_(HL)", cbmem, 8, fill="AF M", fold="AF M", base=K1))
    G.append(Group("cb_bit_(HL)", [[0xCB, 0x40 | y << 3 | 6] for y in range(8)], 8, fill="AF M", fold="AF M", base=K1, fmask=0xD7))
    for pre, d, nm in ((0xDD, 5, "IX"), (0xFD, 0xFD, "IY")):
        G.append(Group("cb_(%s+d)" % nm, [[pre, 0xCB, d, y << 3 | 6] for y in range(8)] + [[pre, 0xCB, d, 0x80 | y << 3 | 6] for y in range(8)] + [[pre, 0xCB, d, 0xC0 | y << 3 | 6] for y in range(8)]
                       + [[pre, 0xCB, d, 0x40 | y << 3 | 6] for y in range(8)], 6, fill="AF M", fold="AF M", base=K1))
        # undocumented: the result is also copied into a register (the register is also part of the fold)
        for z in (0, 1, 2, 3, 4, 5, 7):
            G.append(Group("ddcb_copy_%s_%s" % (nm, R[z]), [[pre, 0xCB, d, y << 3 | z] for y in range(8)] + [[pre, 0xCB, d, 0x80 | y << 3 | z] for y in range(0, 8, 3)] + [[pre, 0xCB, d, 0xC0 | y << 3 | z] for y in range(1, 8, 3)], 3,
                           fill="AF M " + R[z], fold="AF M " + R[z], base=K1))
    # ED: RRD, RLD, LD A,I / LD I,A
    G.append(Group("rrd_rld", [[0xED, 0x67], [0xED, 0x6F]], 16, fill="AF M", fold="AF M", base=K1))
    # block transfer and compare; BC runs 1..4, HL and DE land inside two 16-byte buffers (pointer low bits from the vector, the rest from the base)
    blk = dict(HL=BUF1 + 8, DE=BUF2 + 8, BC=1)
    G.append(Group("ldi_ldd", [[0xED, 0xA0], [0xED, 0xA8]], 12, fill="L E C AF", fold="AF BC DE HL", kind=2, base=blk, flags=4 | 8))
    G.append(Group("ldir_lddr", [[0xED, 0xB0], [0xED, 0xB8]], 12, fill="L E C AF", fold="AF BC DE HL", kind=2, base=blk, flags=4 | 8))
    G.append(Group("cpi_cpd", [[0xED, 0xA1], [0xED, 0xA9]], 16, fill="L E C AF", fold="AF BC HL", kind=5, base=blk, flags=4))
    G.append(Group("cpir_cpdr", [[0xED, 0xB1], [0xED, 0xB9]], 16, fill="L E C AF", fold="AF BC HL", kind=5, base=blk, flags=4))
    # block I/O on the PSG (ports A0 register, A1 write, A2 read; register 0 is a plain 8-bit register of the PSG): IN reads what the vector put into register 0,
    # OUT leaves the last byte written there (read back into the second byte of the state)
    inb = dict(HL=BUF2 + 8, BC=0x00A2)
    outb = dict(HL=BUF1 + 8, BC=0x00A1)
    G.append(Group("ini_ind", [[0xED, 0xA2], [0xED, 0xAA]], 24, fill="L B AF M", fold="AF BC HL M", kind=3, base=inb, flags=1 | 4 | 8))
    G.append(Group("inir_indr", [[0xED, 0xB2], [0xED, 0xBA]], 16, fill="L B AF M", fold="AF BC HL M", kind=4, base=inb, flags=1 | 4 | 8))
    G.append(Group("outi_outd", [[0xED, 0xA3], [0xED, 0xAB]], 24, fill="L B AF M", fold="AF BC HL M", kind=3, base=outb, flags=1 | 2 | 4))
    G.append(Group("otir_otdr", [[0xED, 0xB3], [0xED, 0xBB]], 16, fill="L B AF M", fold="AF BC HL M", kind=4, base=outb, flags=1 | 2 | 4))
    # IN r,(C): all flags compared, F3 and F5 from the data read as on a Z80 (rtl/patched/tv80.sv sets them; the vendored TV80 did not)
    G.append(Group("in_r_(c)", [[0xED, 0x40 | y << 3] for y in range(8)], 8, fill="AF B M", fold="AF BC DE HL M", base=dict(BC=0x00A2), flags=1))
    G.append(Group("out_(c)_r", [[0xED, 0x41 | y << 3] for y in range(8) if y != 6], 6, fill="AF B DE HL M", fold="M", base=dict(BC=0x00A1), flags=1 | 2))
    G.append(Group("in_a_n", [[0xDB, 0xA2]], 12, fill="AF M", fold="AF M", flags=1))
    G.append(Group("out_n_a", [[0xD3, 0xA1]], 12, fill="AF M", fold="AF M", flags=1 | 2))
    return G


def build_scripts():
    """Control flow and the interrupt/R/I registers: straight-line code, one folded byte per case, the expected bytes from the conditions' definition."""
    S_ = []
    asm = []
    exp = []
    CCN = ["nz", "z", "nc", "c", "po", "pe", "p", "m"]
    flagsv = [0x00, 0xFF, 0x01, 0x04, 0x40, 0x80]

    def cond(cc, f):
        return [not f & Z, bool(f & Z), not f & C, bool(f & C), not f & PV, bool(f & PV), not f & S, bool(f & S)][cc]

    k = 0
    # JP cc, JR cc, CALL cc, RET cc
    for cc in range(8):
        for f in flagsv:
            k += 1
            asm.append("""
                ld hl,%d
                push hl
                pop af
                ld e,0
                jp %s,jt%d
                jr je%d
jt%d:           ld e,1
je%d:           ld a,e
                call fold_a""" % (f << 0, CCN[cc], k, k, k, k))
            exp.append(1 if cond(cc, f) else 0)
    for cc in range(4):
        for f in flagsv:
            k += 1
            asm.append("""
                ld hl,%d
                push hl
                pop af
                ld e,0
                jr %s,jt%d
                jr je%d
jt%d:           ld e,1
je%d:           ld a,e
                call fold_a""" % (f, CCN[cc], k, k, k, k))
            exp.append(1 if cond(cc, f) else 0)
    for cc in range(8):
        for f in flagsv:
            k += 1
            asm.append("""
                ld sp,STK
                ld hl,%d
                push hl
                pop af
                ld e,0
                call %s,cs%d
                jr ce%d
cs%d:           ld e,1
                ret
ce%d:           ld a,e
                call fold_a
                ld hl,0
                add hl,sp
                ld a,l
                call fold_a""" % (f, CCN[cc], k, k, k, k))
            exp += [1 if cond(cc, f) else 0, STK & 255]
    for cc in range(8):
        for f in flagsv:
            k += 1
            asm.append("""
                ld sp,STK
                ld hl,rt%d
                push hl
                ld hl,%d
                push hl
                pop af
                ld e,0
                ret %s
                pop hl
                jr rj%d
rt%d:           ld e,1
rj%d:           ld a,e
                call fold_a
                ld hl,0
                add hl,sp
                ld a,l
                call fold_a""" % (k, f, CCN[cc], k, k, k))
            exp += [1 if cond(cc, f) else 0, STK & 255]
    # DJNZ: B = 1 (not taken), 2, 5, 0 (256 times); counts the passes
    for b in (1, 2, 5, 0):
        k += 1
        asm.append("""
                ld b,%d
                ld e,0
dj%d:           inc e
                djnz dj%d
                ld a,e
                call fold_a
                ld a,b
                call fold_a""" % (b, k, k))
        exp += [(b if b else 256) & 255, 0]
    # JR e forward and backward, JP nn, JP (HL), JP (IX), JP (IY), CALL nn + RET, RST p, RETI, RETN
    k += 1
    asm.append("""
                ld e,0
                jr jf%d
                ld e,9
jf%d:           inc e
                ld a,e
                call fold_a
                ld e,0
                ld b,3
jb%d:           inc e
                dec b
                jr nz,jb%d
                ld a,e
                call fold_a""" % (k, k, k, k))
    exp += [1, 3]
    k += 1
    asm.append("""
                ld e,0
                jp jpn%d
                ld e,9
jpn%d:          inc e
                ld hl,jph%d
                jp (hl)
                ld e,9
jph%d:          inc e
                ld ix,jpx%d
                jp (ix)
                ld e,9
jpx%d:          inc e
                ld iy,jpy%d
                jp (iy)
                ld e,9
jpy%d:          inc e
                ld a,e
                call fold_a""" % ((k,) * 8))
    exp += [4]
    k += 1
    asm.append("""
                ld sp,STK
                call cn%d
                ld a,e
                call fold_a
                jr cd%d
cn%d:           ld e,0x33
                ret
cd%d:           ld hl,0
                add hl,sp
                ld a,l
                call fold_a""" % ((k,) * 4))
    exp += [0x33, STK & 255]
    for p in range(8, 0x40, 8):
        asm.append("""
                ld sp,STK
                rst 0x%02X
                call fold_a
                ld hl,0
                add hl,sp
                ld a,l
                call fold_a""" % p)
        exp += [p, STK & 255]
    for nm, ops in (("reti", "0xED,0x4D"), ("retn", "0xED,0x45")):
        k += 1
        asm.append("""
                ld sp,STK
                ld hl,rr%d
                push hl
                ld e,0
                db %s
                ld e,9
rr%d:           inc e
                ld a,e
                call fold_a
                ld hl,0
                add hl,sp
                ld a,l
                call fold_a""" % (k, ops, k))
        exp += [1, STK & 255]
    S_.append(Script("ctrl_flow", "\n".join(asm), exp))

    # I register, the interrupt flip-flops (LD A,I copies IFF2 into P/V), R
    asm, exp = [], []
    for iv in (0x00, 0x80, 0x5A, 0xFF):
        for ei in (0, 1):
            k += 1
            asm.append("""
                ld a,%d
                ld i,a
                ld a,0x33
                xor a
                %s
                ld a,i
                di
                push af
                pop hl
                ld a,l
                call fold_a
                ld a,h
                call fold_a""" % (iv, "ei" if ei else "di"))
            a = iv
            f = (a & (S | 0x28)) | (Z if a == 0 else 0) | (PV if ei else 0)      # LD A,I: S, Z, F3, F5 of A, H = N = 0, P/V = IFF2, C kept (a CPU that does not set F3/F5 fails here)
            exp += [f, a]
    asm.append("""
                im 0
                im 1
                im 2
                im 1
                nop
                ld a,0x42
                call fold_a""")
    exp += [0x42]
    for rv, want in ((0x00, 2), (0x80, 0x82), (0x7E, 0x00), (0xFE, 0x80)):
        asm.append("""
                ld a,%d
                ld r,a
                ld a,r
                push af
                pop hl
                call fold_a
                ld a,l
                and 0xFE
                call fold_a""" % rv)
        exp += [want, (want & (S | 0x28)) | (Z if want == 0 else 0)]      # LD A,R: S, Z, F3, F5 of A, H = N = 0, P/V = IFF2 (di here), C kept: masked
    S_.append(Script("ireg_iff_r", "\n".join(asm), exp))
    return S_


# ---- model side
class Watch(Z80):
    """The model with the memory the vectors may touch: any other access is a bug of the group (the machine would hit a real hole)."""
    def __init__(self):
        super().__init__()
        self.allowed = [(CUR - 2, CUR + 20), (BUF1, BUF1 + 32), (INSB, INSB + 16)]

    def chk(self, a, what):
        a &= 0xFFFF
        if not any(lo <= a < hi for lo, hi in self.allowed):
            raise AssertionError("%s outside the test memory: %04X" % (what, a))

    def rd(self, a):
        self.chk(a, "read")
        return super().rd(a)

    def wr(self, a, v):
        self.chk(a, "write")
        super().wr(a, v)


class Crc:
    T = []
    for i in range(256):
        c = i
        for _ in range(8):
            c = (c >> 1) ^ (0xEDB88320 if c & 1 else 0)
        T.append(c)

    def __init__(self):
        self.v = 0xFFFFFFFF

    def add(self, b):
        self.v = (self.v >> 8) ^ Crc.T[(self.v ^ b) & 255]


class Rng:
    def __init__(self, seed):
        self.ring = list(seed)
        self.i = 0

    def rnd(self):
        v = (self.ring[self.i] + self.ring[(self.i + 13) & 31]) & 255
        self.ring[self.i] = v
        self.i = (self.i + 1) & 31
        return v

    def rndb(self):
        b = self.rnd()
        return EDGE[(b >> 2) & 7] if (b & 3) == 0 else b


def seed_ring():
    x = 0x2545F491
    out = []
    for _ in range(32):
        x = (x * 1103515245 + 12345) & 0xFFFFFFFF
        out.append((x >> 16) & 255)
    return out


SEED = seed_ring()


def run_group_model(g):
    """-> (crc, vectors)"""
    rng = Rng(SEED)
    crc = Crc()
    z = Watch()
    z.bc_, z.de_, z.hl_, z.a_, z.f_ = SH_BC, SH_DE, SH_HL, SH_AF >> 8, SH_AF & 255
    psg = {"r0": 0}

    def io_in(port):
        return psg["r0"] if (port & 255) == 0xA2 else 0xFF

    def io_out(port, v):
        if (port & 255) == 0xA1:
            psg["r0"] = v

    z.io_in, z.io_out = io_in, io_out
    nv = 0
    for ins in g.insns:
        code = ins + bytes([0xC3, 0, 0])
        for v in range(g.nvec):
            nv += 1
            st = list(g.base)
            for i in range(16):
                if g.fill >> i & 1:
                    st[i] = rng.rndb()
            if g.kind in (2, 5):
                st[6] = g.base[6] | (st[6] & 3)
                st[8] = g.base[8] | (st[8] & 3)
                st[10] = (st[10] & 3) + 1
            elif g.kind == 3:
                st[6] = g.base[6] | (st[6] & 3)
            elif g.kind == 4:
                st[6] = g.base[6] | (st[6] & 3)
                st[11] = (st[11] & 3) + 1
            b1 = b2 = None
            if g.flags & 4:
                b1 = [rng.rnd() for _ in range(16)]
                b2 = [rng.rnd() for _ in range(16)]
            if g.kind == 5:
                st[13] = b1[st[6] + (st[10] & 3) - (BUF1 & 255)]
            # load
            z.mem[CUR:CUR + 16] = bytes(st)
            if b1 is not None:
                z.mem[BUF1:BUF1 + 16] = bytes(b1)
                z.mem[BUF2:BUF2 + 16] = bytes(b2)
            z.mem[INSB:INSB + len(code)] = code
            if g.flags & 1:
                psg["r0"] = st[0]
            z.iy, z.ix = st[3] << 8 | st[2], st[5] << 8 | st[4]
            z.hl, z.de, z.bc = st[7] << 8 | st[6], st[9] << 8 | st[8], st[11] << 8 | st[10]
            z.f, z.a = st[12], st[13]
            z.sp = st[15] << 8 | st[14]
            z.pc = INSB
            end = INSB + len(ins)
            n = 0
            while z.pc != end:
                z.step()
                n += 1
                assert n < 5000, "runaway"
            out = [0] * 16
            out[0], out[1] = z.mem[CUR], z.mem[CUR + 1]
            out[2], out[3], out[4], out[5] = z.iy & 255, z.iy >> 8, z.ix & 255, z.ix >> 8
            out[6], out[7], out[8], out[9], out[10], out[11] = z.l, z.h, z.e, z.d, z.c, z.b
            out[12], out[13] = z.f & g.fmask, z.a
            out[14], out[15] = z.sp & 255, z.sp >> 8
            if g.flags & 2:
                out[1] = psg["r0"]
            for i in range(16):
                if g.fold >> i & 1:
                    crc.add(out[i])
            if g.flags & 8:
                for i in range(16):
                    crc.add(z.mem[BUF2 + i])
    return crc.v, nv


def run_script_model(s):
    crc = Crc()
    for b in s.expect:
        crc.add(b & 255)
    return crc.v, len(s.expect)


# ---- the program
HARNESS = r"""
RING    equ %(RING)d
CUR     equ %(CUR)d
BUF1    equ %(BUF1)d
BUF2    equ %(BUF2)d
INSB    equ %(INSB)d
REC     equ %(REC)d
STK     equ %(STK)d
; ---- RAM variables (C000..C0FF)
savsp   equ 0xC000
ridx    equ 0xC002
crc0    equ 0xC004
crc1    equ 0xC005
crc2    equ 0xC006
crc3    equ 0xC007
gptr    equ 0xC008
gidx    equ 0xC00A
vcnt    equ 0xC00B
nvecs   equ 0xC00D
gkind   equ 0xC010
gfill   equ 0xC011
gfold   equ 0xC013
gfmask  equ 0xC015
gflags  equ 0xC016
gnvec   equ 0xC017
gnins   equ 0xC018
iptr    equ 0xC019
status  equ 0xC01B
tcrc    equ 0xC01C
basep   equ 0xC01E
gcnt    equ 0xC020
tptr    equ 0xC021

        org 0
        di
        jp boot
        ds 0x08-$
        ld a,0x08
        ret
        ds 0x10-$
        ld a,0x10
        ret
        ds 0x18-$
        ld a,0x18
        ret
        ds 0x20-$
        ld a,0x20
        ret
        ds 0x28-$
        ld a,0x28
        ret
        ds 0x30-$
        ld a,0x30
        ret
        ds 0x38-$
        ld a,0x38
        ret
        org 0x100
edge:   db %(EDGE)s
boot:   ld a,0x82
        out (0xAB),a
        ld a,0xC0
        out (0xA8),a
        ld a,0x80
        ld (0xFFFF),a
        ld sp,0xFF00
        ld hl,0xC000
        ld de,0xC001
        ld bc,0x02FF
        ld (hl),0
        ldir
        ld hl,GROUPS
        ld (gptr),hl
        xor a
        ld (gidx),a
        ld (nvecs),a
        ld (nvecs+1),a
nextg:  ld hl,(gptr)
        ld a,(hl)
        cp 0xFF
        jp z,finish
        push hl
        ; crc init, rng seed, shadow registers
        ld a,0xFF
        ld (crc0),a
        ld (crc1),a
        ld (crc2),a
        ld (crc3),a
        ld hl,seed
        ld de,RING
        ld bc,32
        ldir
        xor a
        ld (ridx),a
        exx
        ld bc,%(SH_BC)d
        ld de,%(SH_DE)d
        ld hl,%(SH_HL)d
        exx
        ld hl,%(SH_AF)d
        push hl
        pop af
        ex af,af'
        pop hl
        ld a,(hl)
        or a
        jr nz,script
        ; vector group: copy the descriptor
        inc hl
        ld a,(hl)
        ld (gnvec),a
        inc hl
        ld a,(hl)
        ld (gnins),a
        inc hl
        ld a,(hl)
        ld (gkind),a
        inc hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (iptr),de
        inc hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (gfill),de
        inc hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (gfold),de
        inc hl
        ld a,(hl)
        ld (gfmask),a
        inc hl
        ld a,(hl)
        ld (gflags),a
        inc hl
        ld (basep),hl
insloop:
        ; copy the instruction into INSB and append JP aft
        ld hl,(iptr)
        ld c,(hl)
        inc hl
        ld b,0
        ld de,INSB
        ldir
        ld (iptr),hl
        ld a,0xC3
        ld (de),a
        inc de
        ld hl,aft
        ld a,l
        ld (de),a
        inc de
        ld a,h
        ld (de),a
        ld a,(gnvec)
        ld b,a
vecloop:
        push bc
        call vector
        pop bc
        djnz vecloop
        ld hl,gnins
        dec (hl)
        jr nz,insloop
        jr gdone
script: ; type 1: the routine is at descriptor +4
        inc hl
        inc hl
        inc hl
        inc hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp (hl)
gdone:  ; store the group's crc, next group
        ld a,(gidx)
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        ld de,REC+16
        add hl,de
        ld a,(crc0)
        ld (hl),a
        inc hl
        ld a,(crc1)
        ld (hl),a
        inc hl
        ld a,(crc2)
        ld (hl),a
        inc hl
        ld a,(crc3)
        ld (hl),a
        ld hl,gidx
        inc (hl)
        ld hl,(gptr)
        ld de,%(GDSIZE)d
        add hl,de
        ld (gptr),hl
        jp nextg

; ---- one vector
vector: ld hl,(basep)
        ld de,CUR
        ld bc,16
        ldir
        ; fill the fields of the group's list (count, indices)
        ld hl,(gfill)
        ld a,(hl)
        or a
        jr z,nofill
        ld b,a
        inc hl
fl1:    ld e,(hl)
        inc hl
        push hl
        call rndb
        ld hl,CUR
        ld d,0
        add hl,de
        ld (hl),a
        pop hl
        djnz fl1
nofill:
        ; fix-ups
        ld a,(gkind)
        or a
        jr z,fixed
        cp 2
        jr z,k_blk
        cp 3
        jr z,k_ib
        cp 4
        jr z,k_ibr
        cp 5
        jr z,k_cp
        jr fixed
k_blk:  call fix_blk
        jr fixed
k_cp:   call fix_blk
        ; buffers first (the compare byte comes out of BUF1): done below, then A = BUF1[(L-16+C&3)&15]
        jr fixed
k_ib:   call fix_l
        jr fixed
k_ibr:  call fix_l
        ld a,(CUR+11)
        and 3
        inc a
        ld (CUR+11),a
fixed:  ; buffers
        ld a,(gflags)
        and 4
        jr z,nobuf
        ld hl,BUF1
        ld b,32
bf1:    call rnd
        ld (hl),a
        inc hl
        djnz bf1
        ld a,(gkind)
        cp 5
        jr nz,nobuf
        ; A = (HL + (C & 3)), HL = hi(BUF1):L; BUF1 and L stay inside one 256-byte page
        ld a,(CUR+10)
        and 3
        ld hl,CUR+6
        add a,(hl)
        ld l,a
        ld h,hi(BUF1)
        ld a,(hl)
        ld (CUR+13),a
nobuf:  ld a,(gflags)
        and 1
        jr z,nopre
        xor a
        out (0xA0),a
        ld a,(CUR)
        out (0xA1),a
nopre:  call exec
        ld a,(gflags)
        and 2
        jr z,nopost
        xor a
        out (0xA0),a
        in a,(0xA2)
        ld (CUR+1),a
nopost: ld hl,(nvecs)
        inc hl
        ld (nvecs),hl
        ; fold
        ld a,(gfmask)
        ld hl,CUR+12
        and (hl)
        ld (hl),a
        ld hl,(gfold)
        ld a,(hl)
        or a
        jr z,nofold
        ld b,a
        inc hl
fo1:    ld e,(hl)
        inc hl
        push hl
        push bc
        ld hl,CUR
        ld d,0
        add hl,de
        ld b,(hl)
        call crc_byte
        pop bc
        pop hl
        djnz fo1
nofold:
        ld a,(gflags)
        and 8
        ret z
        ld hl,BUF2
        ld b,16
fo3:    push bc
        push hl
        ld b,(hl)
        call crc_byte
        pop hl
        pop bc
        inc hl
        djnz fo3
        ret

; the pointer fields keep the low bits of the group's base value and take two random bits (a 16-byte window)
fix_l:  ld hl,(basep)
        ld de,6
        add hl,de
        ld a,(CUR+6)
        and 3
        or (hl)
        ld (CUR+6),a
        ret
fix_blk:
        call fix_l
        ld hl,(basep)
        ld de,8
        add hl,de
        ld a,(CUR+8)
        and 3
        or (hl)
        ld (CUR+8),a
        ld a,(CUR+10)
        and 3
        inc a
        ld (CUR+10),a
        ret

; ---- execute the instruction in INSB with the state at CUR; the state is saved back in place
exec:   ld (savsp),sp
        ld sp,CUR+2
        pop iy
        pop ix
        pop hl
        pop de
        pop bc
        pop af
        ld sp,(CUR+14)
        jp INSB
aft:    ld (CUR+14),sp
        ld sp,CUR+14
        push af
        push bc
        push de
        push hl
        push ix
        push iy
        ld sp,(savsp)
        ret

; ---- generator: the ring of 32 bytes, x[n] = x[n-32] + x[n-19]
rnd:    push hl
        push bc
        ld a,(ridx)
        ld l,a
        ld h,hi(RING)
        ld b,(hl)
        add a,13
        and 31
        ld c,l
        ld l,a
        ld a,b
        add a,(hl)
        ld l,c
        ld (hl),a
        ld b,a
        ld a,c
        inc a
        and 31
        ld (ridx),a
        ld a,b
        pop bc
        pop hl
        ret
rndb:   call rnd
        push af
        and 3
        jr z,rb1
        pop af
        ret
rb1:    pop af
        rrca
        rrca
        and 7
        push hl
        ld l,a
        ld h,hi(edge)
        ld a,(hl)
        pop hl
        ret

; ---- CRC-32, reflected, polynomial EDB88320, no final inversion; the byte in B, A and HL are clobbered
crc_byte:
        ld a,(crc0)
        xor b
        ld l,a
        ld h,hi(crctab)
        ld a,(crc1)
        xor (hl)
        ld (crc0),a
        inc h
        ld a,(crc2)
        xor (hl)
        ld (crc1),a
        inc h
        ld a,(crc3)
        xor (hl)
        ld (crc2),a
        inc h
        ld a,(hl)
        ld (crc3),a
        ret
fold_a: push hl
        push bc
        ld b,a
        call crc_byte
        pop bc
        pop hl
        ret

; ---- the end: compare with the expected CRCs, write the record
finish: xor a
        ld (status),a
        ld (gcnt),a
        ld hl,expect
        ld de,REC+16
        ld a,(gidx)
        ld b,a
cmpg:   ld c,0
        ld a,(de)
        xor (hl)
        or c
        ld c,a
        inc de
        inc hl
        ld a,(de)
        xor (hl)
        or c
        ld c,a
        inc de
        inc hl
        ld a,(de)
        xor (hl)
        or c
        ld c,a
        inc de
        inc hl
        ld a,(de)
        xor (hl)
        or c
        ld c,a
        inc de
        inc hl
        ld a,c
        or a
        jr z,cmpok
        ld a,(status)
        or a
        jr nz,cmpok
        ld a,(gcnt)
        inc a
        ld (status),a
cmpok:  ld a,(gcnt)
        inc a
        ld (gcnt),a
        djnz cmpg
        ; CRC-32 of the table of measured CRCs
        ld a,0xFF
        ld (crc0),a
        ld (crc1),a
        ld (crc2),a
        ld (crc3),a
        ld a,(gidx)
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        ld (tcrc),hl
        ld hl,REC+16
        ld (tptr),hl
crt:    ld hl,(tcrc)
        ld a,h
        or l
        jr z,crtd
        dec hl
        ld (tcrc),hl
        ld hl,(tptr)
        ld b,(hl)
        inc hl
        ld (tptr),hl
        call crc_byte
        jr crt
crtd:
        ld a,(crc0)
        ld (REC+8),a
        ld a,(crc1)
        ld (REC+9),a
        ld a,(crc2)
        ld (REC+10),a
        ld a,(crc3)
        ld (REC+11),a
        ld a,(status)
        ld (REC+4),a
        ld a,(gidx)
        ld (REC+5),a
        ld hl,(nvecs)
        ld a,l
        ld (REC+6),a
        ld a,h
        ld (REC+7),a
        ld a,'Z'
        ld (REC),a
        ld a,'8'
        ld (REC+1),a
        ld a,'0'
        ld (REC+2),a
        ld a,'T'
        ld (REC+3),a
done:   jr done
"""


GDSIZE = 28


def build(first=0, last=None, override=None, only=None):
    groups = build_groups()
    scripts = build_scripts()
    allg = (groups + scripts)[first:last] if override is None else override
    if only:
        miss = [n for n in only if n not in [g.name for g in allg]]
        assert not miss, "no group named %s" % miss
        allg = [g for g in allg if g.name in only]
    assert len(allg) <= 120, len(allg)
    expect, nvec_total, names = [], 0, []
    for g in allg:
        if isinstance(g, Script):
            crc, nv = run_script_model(g)
        else:
            crc, nv = run_group_model(g)
        expect.append(crc)
        nvec_total += nv if isinstance(g, Group) else 0
        names.append(g.name)
    # the text of the ROM
    sub = dict(RING=RING, CUR=CUR, BUF1=BUF1, BUF2=BUF2, INSB=INSB, REC=REC, STK=STK, EDGE=",".join(str(e) for e in EDGE),
               SH_BC=SH_BC, SH_DE=SH_DE, SH_HL=SH_HL, SH_AF=SH_AF, GDSIZE=GDSIZE)
    text = HARNESS % sub
    text += "\nseed:   db %s\n" % ",".join(str(b) for b in SEED)
    text += "\n; ---- script groups\n"
    for g in [x for x in allg if isinstance(x, Script)]:
        text += "scr_%s:\n%s\n        ld sp,0xFF00\n        jp gdone\n" % (g.name, g.asm)
    text += "\nGROUPS:\n"
    for k, g in enumerate(allg):
        if isinstance(g, Script):
            text += "        db 1,0,0,0\n        dw scr_%s,0,0\n        db 0,0\n        ds 16\n" % g.name
        else:
            text += "        db 0,%d,%d,%d\n        dw insn_%d,fl_%d,fo_%d\n        db %d,%d\n        db %s\n" % (g.nvec, len(g.insns), g.kind, k, k, k, g.fmask, g.flags,
                                                                                                         ",".join(str(b) for b in g.base))
    text += "        db 0xFF\n"
    for k, g in enumerate(allg):
        if isinstance(g, Group):
            fl = [i for i in range(16) if g.fill >> i & 1]
            fo = [i for i in range(16) if g.fold >> i & 1]
            text += "fl_%d: db %d%s\nfo_%d: db %d%s\n" % (k, len(fl), "".join("," + str(i) for i in fl), k, len(fo), "".join("," + str(i) for i in fo))
            text += "insn_%d:\n" % k
            for ins in g.insns:
                text += "        db %d,%s\n" % (len(ins), ",".join(str(b) for b in ins))
    text += "\nexpect:\n"
    for crc in expect:
        text += "        db %d,%d,%d,%d\n" % (crc & 255, crc >> 8 & 255, crc >> 16 & 255, crc >> 24 & 255)
    text += "\n        org 0x7C00\ncrctab:\n"
    for plane in range(4):
        text += "        db %s\n" % ",".join(str(Crc.T[i] >> (8 * plane) & 255) for i in range(256))
    code, labels = assemble(text, 0)
    assert len(code) == 0x8000, "ROM is %d bytes" % len(code)
    # the expected record
    rec = bytearray(16)
    rec[0:4] = b"Z80T"
    rec[4] = 0
    rec[5] = len(allg)
    rec[6:8] = nvec_total.to_bytes(2, "little") if False else (nvec_total & 0xFFFF).to_bytes(2, "little")
    c = Crc()
    for e in expect:
        for b in e.to_bytes(4, "little"):
            c.add(b)
    rec[8:12] = c.v.to_bytes(4, "little")
    table = b"".join(e.to_bytes(4, "little") for e in expect)
    return code, bytes(rec) + table, names, nvec_total, labels, allg


def check(path, sig, names):
    got = {}
    for line in open(path):
        w = line.split()
        if w and w[0] in ("signature", "table"):
            got[w[0]] = bytes(int(x, 16) for x in w[1:])
    if "signature" not in got:
        print("FAIL  no signature record in %s" % path)
        return 1
    hdr, tab = sig[:16], sig[16:]
    bad = [names[i] for i in range(len(names)) if got.get("table", b"")[4 * i:4 * i + 4] != tab[4 * i:4 * i + 4]]
    if got["signature"] == hdr and got.get("table") == tab:
        print("pass  signature %s (%d groups, %d vectors)" % (hdr.hex(), len(names), int.from_bytes(hdr[6:8], "little")))
        return 0
    print("FAIL  signature %s, expected %s" % (got["signature"].hex(), hdr.hex()))
    print("FAIL  groups that differ: %s" % (", ".join(bad) if bad else "none (header only)"))
    return 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom")
    ap.add_argument("--sig")
    ap.add_argument("--stats", action="store_true")
    ap.add_argument("--scale", type=float, default=None, help="vectors per instruction relative to the long run (default %s)" % VEC_SCALE)
    ap.add_argument("--groups", help="only these groups (comma separated names), in program order; the signature is that of this smaller program")
    ap.add_argument("--check", help="compare the output of tb_machine --sig (a file) with the expected signature of this program; exit 1 and name the failing groups if it differs")
    ap.add_argument("--first", type=int, default=0, help="debugging: only the groups from this 0-based index (the signature then does not match)")
    ap.add_argument("--last", type=int, default=None)
    a = ap.parse_args()
    if a.scale is not None:
        globals()["VEC_SCALE"] = a.scale
    code, sig, names, nv, labels, allg = build(a.first, a.last, only=a.groups.split(",") if a.groups else None)
    if a.check:
        sys.exit(check(a.check, sig, names))
    if a.rom:
        open(a.rom, "wb").write(code)
    if a.sig:
        open(a.sig, "w").write("signature " + " ".join("%02x" % b for b in sig[:16]) + "\n" + "table " + " ".join("%02x" % b for b in sig[16:]) + "\n"
                               + "".join("group %d %s\n" % (i + 1, n) for i, n in enumerate(names)))
    if a.stats:
        print("vectors %d groups %d code end 0x%04X" % (nv, len(allg), labels["expect"]))
        for i, g in enumerate(allg):
            if isinstance(g, Group):
                print("  %2d %-24s %4d insns x %2d vec" % (i + 1, g.name, len(g.insns), g.nvec))
            else:
                print("  %2d %-24s script, %d bytes" % (i + 1, g.name, len(g.expect)))


if __name__ == "__main__":
    main()
