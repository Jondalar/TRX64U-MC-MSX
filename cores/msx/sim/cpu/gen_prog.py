#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Memory images for the CPU bench (sim/cpu/run.sh). One image = a directed part (block I/O loops, EXX, interrupts) + a sweep over a slice of the opcode tables.
The sweep runs every opcode of its slice once, each after a setup that puts pointers, flags and registers (both banks) at random values; control flow
opcodes get operands that continue at the next instruction. Everything is a function of the seed; the bench compares two CPUs on it, it does not predict a result.

  gen_prog.py <slice> <seed> <out.hex>      slice: 0 base+CB, 1 ED+DD, 2 FD+DDCB+FDCB, 3 directed only, 4 random bytes (a wild image)
"""
import random
import sys

DATA_LO, DATA_HI = 0xC200, 0xDE00      # pointers (HL, IX, IY, SP, operand addresses) stay here; the code is below 0xC000
SAFEWORD = 0xC0F0                      # a word that holds 0xD000: LD SP,(nn) reads it
FLAG = 0xC0F8                          # 0 until the program has run once; RST 0 at the end of a slice finds it set

IMM8 = {0x06, 0x0E, 0x16, 0x1E, 0x26, 0x2E, 0x36, 0x3E, 0xC6, 0xCE, 0xD6, 0xDE, 0xE6, 0xEE, 0xF6, 0xFE, 0xD3, 0xDB, 0x10, 0x18, 0x20, 0x28, 0x30, 0x38}
IMM16 = {0x01, 0x11, 0x21, 0x31, 0x22, 0x2A, 0x32, 0x3A, 0xC2, 0xC3, 0xC4, 0xCA, 0xCC, 0xCD, 0xD2, 0xD4, 0xDA, 0xDC, 0xE2, 0xE4, 0xEA, 0xEC, 0xF2, 0xF4, 0xFA, 0xFC}
JR = {0x10, 0x18, 0x20, 0x28, 0x30, 0x38}
JPCALL = {0xC3, 0xC2, 0xCA, 0xD2, 0xDA, 0xE2, 0xEA, 0xF2, 0xFA, 0xCD, 0xC4, 0xCC, 0xD4, 0xDC, 0xE4, 0xEC, 0xF4, 0xFC}
RET = {0xC9, 0xC0, 0xC8, 0xD0, 0xD8, 0xE0, 0xE8, 0xF0, 0xF8}
RST = {0xC7 + 8 * i for i in range(8)}
MEMADDR16 = {0x22, 0x2A, 0x32, 0x3A}
DISP = {0x34, 0x35, 0x36, 0x46, 0x4E, 0x56, 0x5E, 0x66, 0x6E, 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x77, 0x7E, 0x86, 0x8E, 0x96, 0x9E, 0xA6, 0xAE, 0xB6, 0xBE}
BCDE_PTR = {0x02, 0x0A, 0x12, 0x1A}    # LD (BC),A  LD A,(BC)  LD (DE),A  LD A,(DE)
ED_NN = {0x43, 0x4B, 0x53, 0x5B, 0x63, 0x6B, 0x73, 0x7B}
ED_RET = {0x45, 0x4D, 0x55, 0x5D, 0x65, 0x6D, 0x75, 0x7D}
ED_BLOCK = {0xA0, 0xA1, 0xA2, 0xA3, 0xA8, 0xA9, 0xAA, 0xAB, 0xB0, 0xB1, 0xB2, 0xB3, 0xB8, 0xB9, 0xBA, 0xBB}
ED_BLOCK_REP = {0xB0, 0xB1, 0xB2, 0xB3, 0xB8, 0xB9, 0xBA, 0xBB}


class Asm:
    def __init__(self, org):
        self.org = org
        self.b = bytearray()

    def pc(self):
        return self.org + len(self.b)

    def emit(self, *xs):
        for x in xs:
            if isinstance(x, (bytes, bytearray, list, tuple)):
                self.b.extend(x)
            else:
                self.b.append(x & 0xFF)

    def w(self, v):
        self.emit(v & 0xFF, (v >> 8) & 0xFF)


def ptr(r):
    return r.randrange(DATA_LO, DATA_HI)


def setup(a, r, op, prefix):
    """registers, pointers, flags and the stack of one test"""
    a.emit(0xF3, 0xED, 0x56)                         # DI, IM 1
    a.emit(0x31); a.w(ptr(r) & 0xFFFE)               # LD SP,nn
    a.emit(0x3E, r.randrange(0xC2, 0xDE), 0xED, 0x47)   # LD A,n ; LD I,A (IM 2 vectors point into the data pages)
    a.emit(0xF1)                                     # POP AF (random A and F from the data)
    a.emit(0x08)                                     # EX AF,AF'
    a.emit(0xF1)                                     # POP AF
    a.emit(0xD9)                                     # EXX
    small = op in ED_BLOCK_REP and prefix == 'ED'    # a repeating block instruction runs BC times
    for _ in range(2):                               # the shadow set, then the main set
        a.emit(0x01); a.w((r.randrange(1, 6) if op in (0xB0, 0xB1, 0xB8, 0xB9) else r.randrange(256) | (r.randrange(256) << 8)) if small else r.randrange(65536))   # LDIR CPIR: BC small; INIR OTIR: B any, C any
        a.emit(0x11); a.w(ptr(r) if prefix == 'ED' and op in (0xA0, 0xA8, 0xB0, 0xB8) else r.randrange(65536))   # LDI LDD LDIR LDDR write at (DE)
        a.emit(0x21); a.w(ptr(r))
        a.emit(0xD9)
    a.emit(0xDD, 0x21); a.w(ptr(r))                  # LD IX,nn
    a.emit(0xFD, 0x21); a.w(ptr(r))                  # LD IY,nn
    if r.random() < 0.5:
        a.emit(0xD9)                                 # run the test with the shadow set selected
    if r.random() < 0.25:
        a.emit(0x08)
    a.emit(0xFB)                                     # EI


def prefixed_len(prefix, op):
    base = 1 + (1 if op in IMM8 else 2 if op in IMM16 else 0)
    return base + (1 if prefix in ('DD', 'FD') and op in DISP else 0)


def test_instr(a, r, prefix, op):
    """setup + one instruction (prefix, op, operands); False when this opcode is not a sweep test (prefixes, HALT, RST 0: the program has its own)"""
    if prefix in ('DD', 'FD') and op in (0xDD, 0xED, 0xFD, 0xCB, 0x76, 0xC7):
        return False
    if prefix is None and op in (0xCB, 0xED, 0xDD, 0xFD, 0x76, 0xC7):
        return False
    setup(a, r, op, prefix)
    if prefix == 'CB':
        a.emit(0xCB, op)
        return True
    if prefix == 'ED':
        n = 2 + (2 if op in ED_NN else 0)
        if op == 0x47 or op == 0x4F:                                   # LD I,A: A in the data pages, or an interrupt in IM 2 reads a random vector
            a.emit(0x3E, r.randrange(0xC2, 0xDE))
        if op in ED_RET:
            a.emit(0x21); a.w(a.pc() + 2 + 1 + n); a.emit(0xE5)        # LD HL,next ; PUSH HL: RETN / RETI pops it (the word counts the PUSH and the test)
        a.emit(0xED, op)
        if op in ED_NN:
            a.w(SAFEWORD if op == 0x7B else ptr(r))
        return True
    pre = [] if prefix is None else [0xDD if prefix == 'DD' else 0xFD]
    n = len(pre) + prefixed_len(prefix, op)
    if op in BCDE_PTR:
        a.emit(0x01); a.w(ptr(r)); a.emit(0x11); a.w(ptr(r))           # BC and DE pointers for this test
    if op in RET:
        a.emit(0x21); a.w(a.pc() + 2 + 1 + n); a.emit(0xE5)            # LD HL,next ; PUSH HL: RET pops it (the word counts the PUSH and the test)
    if op == 0xE9:                                                     # JP (HL) / (IX) / (IY) with the register at the next instruction
        if prefix is None:
            a.emit(0x21); a.w(a.pc() + 2 + n)
        else:
            a.emit(pre); a.emit(0x21); a.w(a.pc() + 2 + n)
    tail = a.pc() + n
    a.emit(pre)
    a.emit(op)
    if op in JR:
        a.emit(0)
    elif op in JPCALL:
        a.w(tail)
    elif op in MEMADDR16:
        a.w(ptr(r))
    elif op in IMM16:
        a.w(ptr(r) if op == 0x31 else r.randrange(65536))
    elif op in IMM8 and op != 0x36:
        a.emit(r.randrange(256))
    if prefix in ('DD', 'FD') and op in DISP:
        a.emit(r.randrange(-100, 100) & 0xFF)       # DD 36 d n: the displacement first, then the immediate
        if op == 0x36:
            a.emit(r.randrange(256))
    return True


def build(slice_, seed):
    r = random.Random(seed * 7919 + slice_)
    mem = bytearray(65536)
    if slice_ == 4:                                   # a wild image: random bytes everywhere
        for i in range(65536):
            mem[i] = r.randrange(256)
        mem[0:3] = bytes([0xC3, 0x00, 0x01])
        return mem
    for i in range(0xC000, 0x10000):                  # the data area
        mem[i] = r.randrange(256)
    for p in range(0xC0, 0xE0):                       # IM 2: every vector table of the data pages points at the handler at 0x0038
        mem[(p << 8) | 0xFF] = 0x38
        mem[((p + 1) << 8) & 0xFFFF] = 0x00
    mem[SAFEWORD] = 0x00; mem[SAFEWORD + 1] = 0xD0
    mem[FLAG] = 0x00
    # 0x0000: JP 0x0040. At 0x0040: first run: set FLAG and go to START. A second entry (RST 0 at the end of the slice) goes to the final loop at 0x00F0.
    mem[0:3] = bytes([0xC3, 0x40, 0x00])
    a = Asm(0x0040)
    a.emit(0xF3, 0x3A); a.w(FLAG)                     # DI ; LD A,(FLAG)
    a.emit(0xB7, 0x20, 0x07)                          # OR A ; JR NZ,final
    a.emit(0x3C, 0x32); a.w(FLAG)                     # INC A ; LD (FLAG),A
    a.emit(0xC3); a.w(0x0100)                         # JP START
    a.emit(0xC3); a.w(0x00F0)                         # final: JP 0x00F0
    mem[0x40:0x40 + len(a.b)] = a.b
    for v in range(0x08, 0x38, 8):                    # RST 08..30: RET
        mem[v] = 0xC9
    # RST 38 / interrupt handler: touches the shadow set and the alternate registers (EX AF,AF' ; EXX), EI ; RETI
    mem[0x38:0x38 + 8] = bytes([0x08, 0xD9, 0xD9, 0x08, 0xFB, 0xED, 0x4D, 0x00])
    mem[0x66:0x68] = bytes([0xED, 0x45])              # NMI: RETN
    mem[0xF0:0xF6] = bytes([0xFB, 0x76, 0x00, 0x18, 0xFB, 0x00])   # final: EI ; HALT ; NOP ; JR -5 -> EI
    # START: init I, SP
    s = Asm(0x0100)
    s.emit(0x31); s.w(0xDE00)
    s.emit(0x3E, 0xC2, 0xED, 0x47)
    # ---- the directed part
    directed(s, r)
    # ---- the sweep
    if slice_ in (0, 1, 2):
        items = []
        if slice_ == 0:
            items = [(None, o) for o in range(256)] + [('CB', o) for o in range(256)]
        elif slice_ == 1:
            items = [('ED', o) for o in range(256)] + [('DD', o) for o in range(256)]
        else:
            items = [('FD', o) for o in range(256)] + [('DDCB', o) for o in range(256)] + [('FDCB', o) for o in range(256)]
        for prefix, op in items:
            if prefix in ('DDCB', 'FDCB'):
                setup(s, r, op, prefix)
                s.emit(0xDD if prefix == 'DDCB' else 0xFD, 0xCB, r.randrange(-100, 100) & 0xFF, op)
            else:
                test_instr(s, r, prefix, op)
        s.emit(0xC7)                                   # RST 0: the second entry goes to the final loop
    else:
        s.emit(0xC7)
    assert s.pc() < 0xBF00, hex(s.pc())
    mem[0x100:0x100 + len(s.b)] = s.b
    return mem


def directed(s, r):
    """block I/O loops that end (OUTI / JR NZ and its three kin), the repeating forms, EXX around them, flags pushed out"""
    def pushaf():
        s.emit(0xF5)
    s.emit(0x31); s.w(0xDA00)
    s.emit(0xFB)
    for second in (False, True):
        for (op, name) in ((0xA2, 'INI'), (0xAA, 'IND'), (0xA3, 'OUTI'), (0xAB, 'OUTD')):
            for b in (1, 2, 3, 5, 9):
                if second:
                    s.emit(0xD9)                                   # run on the shadow set
                s.emit(0x21); s.w(ptr(r))                           # HL
                s.emit(0x01); s.w(r.randrange(256) | (b << 8))      # B, C
                s.emit(0x06, b)
                loop = s.pc()
                s.emit(0xED, op, 0xF5, 0xF1)                        # INI/..., PUSH AF, POP AF
                s.emit(0x20, (loop - (s.pc() + 2)) & 0xFF)          # JR NZ,loop: ends when B reaches 0
                if second:
                    s.emit(0xD9)
        for (op, name) in ((0xB2, 'INIR'), (0xBA, 'INDR'), (0xB3, 'OTIR'), (0xBB, 'OTDR')):
            for b in (1, 2, 4) + (() if second else (0,)):          # B = 0 is 256 repeats
                if second:
                    s.emit(0xD9)
                s.emit(0x21); s.w(ptr(r))
                s.emit(0x01); s.w(r.randrange(256) | (b << 8))
                s.emit(0xED, op, 0xF5)
                if second:
                    s.emit(0xD9)
    for op in (0xA0, 0xA1, 0xA8, 0xA9, 0xB0, 0xB1, 0xB8, 0xB9):    # LDI CPI LDD CPD and the repeating ones
        s.emit(0x21); s.w(ptr(r))
        s.emit(0x11); s.w(ptr(r))
        s.emit(0x01); s.w(r.randrange(1, 9))
        s.emit(0x3E, r.randrange(256))
        s.emit(0xED, op, 0xF5)
    s.emit(0x08, 0xD9, 0x08, 0xD9)                                  # EX AF,AF' ; EXX twice
    s.emit(0xDD, 0x21); s.w(ptr(r)); s.emit(0xDD, 0xE5)             # IX, PUSH IX


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    sl, seed, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
    mem = build(sl, seed)
    with open(out, "w") as f:
        for i in range(0, 65536, 16):
            f.write(" ".join("%02x" % x for x in mem[i:i + 16]) + "\n")


if __name__ == "__main__":
    main()
