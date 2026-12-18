# SPDX-License-Identifier: GPL-3.0-or-later
"""A reference model of the Z80 for the machine bench's test program (z80gen.py): written from the instruction set as documented (Zilog UM0080) and the flag
rules of "The Undocumented Z80 Documented" (Sean Young), independent of the vendored TV80. It executes whole instructions on a 64 KiB memory and the registers;
the generator runs the same vectors through it as the test program runs on the machine, and the expected signature is what this model computes.

What it does not model: interrupts (IM 0/1/2, NMI, HALT), the R register's value, MEMPTR (WZ). Where a result depends on those, the generator masks the bits (F3/F5
of BIT n,(HL); SCF/CCF F3/F5 depend on the previous instruction's flag write, `Q`).
"""

S, Z, Y, H, X, PV, N, C = 0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01


def _par(v):
    return PV if bin(v & 255).count("1") % 2 == 0 else 0


PAR = [_par(i) for i in range(256)]


def sz53(v):
    v &= 255
    return (v & (S | Y | X)) | (Z if v == 0 else 0)


def sz53p(v):
    return sz53(v) | PAR[v & 255]


class Z80:
    def __init__(self):
        self.mem = bytearray(65536)
        self.a = self.f = self.b = self.c = self.d = self.e = self.h = self.l = 0
        self.ix = self.iy = self.sp = self.pc = 0
        self.a_ = self.f_ = 0
        self.bc_ = self.de_ = self.hl_ = 0
        self.i = 0
        self.iff1 = self.iff2 = 0
        self.io_in = lambda port: 0xFF
        self.io_out = lambda port, v: None

    # ---- pairs
    @property
    def bc(self): return self.b << 8 | self.c
    @bc.setter
    def bc(self, v): self.b, self.c = (v >> 8) & 255, v & 255
    @property
    def de(self): return self.d << 8 | self.e
    @de.setter
    def de(self, v): self.d, self.e = (v >> 8) & 255, v & 255
    @property
    def hl(self): return self.h << 8 | self.l
    @hl.setter
    def hl(self, v): self.h, self.l = (v >> 8) & 255, v & 255
    @property
    def af(self): return self.a << 8 | self.f
    @af.setter
    def af(self, v): self.a, self.f = (v >> 8) & 255, v & 255

    # ---- memory
    def rd(self, a): return self.mem[a & 0xFFFF]
    def wr(self, a, v): self.mem[a & 0xFFFF] = v & 255
    def rd16(self, a): return self.rd(a) | self.rd(a + 1) << 8
    def wr16(self, a, v): self.wr(a, v); self.wr(a + 1, v >> 8)
    def fetch(self):
        v = self.rd(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        return v
    def fetch16(self):
        lo = self.fetch()
        return lo | self.fetch() << 8
    def push(self, v):
        self.sp = (self.sp - 1) & 0xFFFF; self.wr(self.sp, v >> 8)
        self.sp = (self.sp - 1) & 0xFFFF; self.wr(self.sp, v)
    def pop(self):
        v = self.rd16(self.sp)
        self.sp = (self.sp + 2) & 0xFFFF
        return v

    # ---- 8-bit register access; ixy = None, "ix" or "iy": H/L become the halves of IX/IY where the instruction has no memory operand
    def getr(self, code, ixy=None, addr=None):
        if code == 6:
            return self.rd(addr if addr is not None else self.hl)
        if ixy and code in (4, 5):
            v = self.ix if ixy == "ix" else self.iy
            return v >> 8 if code == 4 else v & 255
        return (self.b, self.c, self.d, self.e, self.h, self.l, 0, self.a)[code]

    def setr(self, code, v, ixy=None, addr=None):
        v &= 255
        if code == 6:
            self.wr(addr if addr is not None else self.hl, v)
        elif ixy and code in (4, 5):
            w = self.ix if ixy == "ix" else self.iy
            w = (v << 8 | (w & 255)) if code == 4 else ((w & 0xFF00) | v)
            if ixy == "ix":
                self.ix = w
            else:
                self.iy = w
        elif code == 0: self.b = v
        elif code == 1: self.c = v
        elif code == 2: self.d = v
        elif code == 3: self.e = v
        elif code == 4: self.h = v
        elif code == 5: self.l = v
        else: self.a = v

    def getrp(self, p, ixy=None, af=False):
        if p == 0: return self.bc
        if p == 1: return self.de
        if p == 2: return (self.ix if ixy == "ix" else self.iy) if ixy else self.hl
        return self.af if af else self.sp

    def setrp(self, p, v, ixy=None, af=False):
        v &= 0xFFFF
        if p == 0: self.bc = v
        elif p == 1: self.de = v
        elif p == 2:
            if ixy == "ix": self.ix = v
            elif ixy == "iy": self.iy = v
            else: self.hl = v
        elif af: self.af = v
        else: self.sp = v

    # ---- ALU
    def alu(self, op, v):
        a = self.a
        if op in (0, 1):          # ADD, ADC
            c = self.f & C if op == 1 else 0
            r = a + v + c
            self.f = sz53(r) | (H if (a ^ v ^ r) & 0x10 else 0) | (PV if (~(a ^ v) & (a ^ r) & 0x80) else 0) | (C if r > 255 else 0)
            self.a = r & 255
        elif op in (2, 3, 7):     # SUB, SBC, CP
            c = self.f & C if op == 3 else 0
            r = a - v - c
            self.f = sz53(r) | (H if (a ^ v ^ r) & 0x10 else 0) | (PV if ((a ^ v) & (a ^ r) & 0x80) else 0) | N | (C if r < 0 else 0)
            if op == 7:
                self.f = (self.f & ~(Y | X)) | (v & (Y | X))
            else:
                self.a = r & 255
        elif op == 4:
            self.a = a & v
            self.f = sz53p(self.a) | H
        elif op == 5:
            self.a = a ^ v
            self.f = sz53p(self.a)
        else:
            self.a = a | v
            self.f = sz53p(self.a)

    def inc8(self, v):
        r = (v + 1) & 255
        self.f = (self.f & C) | sz53(r) | (H if (r & 15) == 0 else 0) | (PV if r == 0x80 else 0)
        return r

    def dec8(self, v):
        r = (v - 1) & 255
        self.f = (self.f & C) | sz53(r) | (H if (r & 15) == 15 else 0) | (PV if r == 0x7F else 0) | N
        return r

    def rot(self, op, v):
        c = self.f & C
        if op == 0: co = v >> 7; r = (v << 1 | co) & 255
        elif op == 1: co = v & 1; r = (v >> 1 | co << 7) & 255
        elif op == 2: co = v >> 7; r = (v << 1 | c) & 255
        elif op == 3: co = v & 1; r = (v >> 1 | c << 7) & 255
        elif op == 4: co = v >> 7; r = (v << 1) & 255
        elif op == 5: co = v & 1; r = (v >> 1 | v & 0x80) & 255
        elif op == 6: co = v >> 7; r = (v << 1 | 1) & 255
        else: co = v & 1; r = v >> 1
        self.f = sz53p(r) | co
        return r

    def add16(self, a, b):
        r = a + b
        self.f = (self.f & (S | Z | PV)) | ((r >> 8) & (Y | X)) | (H if (a ^ b ^ r) & 0x1000 else 0) | (C if r > 0xFFFF else 0)
        return r & 0xFFFF

    def adc16(self, a, b, sub):
        c = self.f & C
        r = a - b - c if sub else a + b + c
        res = r & 0xFFFF
        if sub:
            self.f = ((res >> 8) & (S | Y | X)) | (Z if res == 0 else 0) | (H if (a ^ b ^ r) & 0x1000 else 0) | (PV if ((a ^ b) & (a ^ r) & 0x8000) else 0) | N | (C if r < 0 else 0)
        else:
            self.f = ((res >> 8) & (S | Y | X)) | (Z if res == 0 else 0) | (H if (a ^ b ^ r) & 0x1000 else 0) | (PV if (~(a ^ b) & (a ^ r) & 0x8000) else 0) | (C if r > 0xFFFF else 0)
        return res

    def daa(self):
        a, f = self.a, self.f
        adj = 0
        cf = f & C
        if (f & H) or (a & 15) > 9:
            adj |= 6
        if cf or a > 0x99:
            adj |= 0x60
            cf = C
        if f & N:
            r = (a - adj) & 255
            hf = H if (f & H) and (a & 15) < 6 else 0
        else:
            r = (a + adj) & 255
            hf = H if (a & 15) > 9 else 0
        self.f = sz53p(r) | hf | (f & N) | cf
        self.a = r

    def cc(self, code):
        f = self.f
        return [not f & Z, bool(f & Z), not f & C, bool(f & C), not f & PV, bool(f & PV), not f & S, bool(f & S)][code]

    # ---- one instruction
    def step(self):
        ixy = None
        op = self.fetch()
        while op in (0xDD, 0xFD):
            ixy = "ix" if op == 0xDD else "iy"
            op = self.fetch()
        if op == 0xCB:
            if ixy:
                d = self.fetch()
                d = d - 256 if d > 127 else d
                addr = ((self.ix if ixy == "ix" else self.iy) + d) & 0xFFFF
                self.cb(self.fetch(), ixy, addr)
            else:
                self.cb(self.fetch(), None, None)
            return
        if op == 0xED:
            self.ed(self.fetch())
            return
        self.main(op, ixy)

    def addr_ixd(self, ixy):
        d = self.fetch()
        d = d - 256 if d > 127 else d
        return ((self.ix if ixy == "ix" else self.iy) + d) & 0xFFFF

    def cb(self, op, ixy, addr):
        x, y, z = op >> 6, (op >> 3) & 7, op & 7
        if ixy is None:
            v = self.getr(z)
        else:
            v = self.rd(addr)
        if x == 0:
            r = self.rot(y, v)
        elif x == 1:
            r = v
            bit = v & (1 << y)
            self.f = (self.f & C) | H | (Z | PV if not bit else 0) | (S if y == 7 and bit else 0)
            src = v if ixy is None and z != 6 else ((addr >> 8) if ixy else None)
            if src is not None:
                self.f |= src & (Y | X)
            return
        elif x == 2:
            r = v & ~(1 << y)
        else:
            r = v | (1 << y)
        if ixy is None:
            self.setr(z, r)
        else:
            self.wr(addr, r)
            if z != 6:
                self.setr(z, r)      # the undocumented copy into the register (never into IXH/IXL)

    def main(self, op, ixy):
        x, y, z = op >> 6, (op >> 3) & 7, op & 7
        p, q = y >> 1, y & 1
        mem6 = ixy and ((x == 1 and (y == 6 or z == 6) and op != 0x76) or (x == 2 and z == 6) or (x == 0 and z in (4, 5, 6) and y == 6))
        addr = self.addr_ixd(ixy) if mem6 else None
        if x == 1:
            if op == 0x76:
                raise NotImplementedError("HALT")
            if mem6:
                if y == 6:
                    self.wr(addr, self.getr(z))
                else:
                    self.setr(y, self.rd(addr))
            else:
                self.setr(y, self.getr(z, ixy), ixy)
            return
        if x == 2:
            self.alu(y, self.rd(addr) if mem6 else self.getr(z, ixy))
            return
        if x == 0:
            if z == 0:
                if y == 0: return
                if y == 1:
                    self.a, self.a_ = self.a_, self.a
                    self.f, self.f_ = self.f_, self.f
                    return
                raise NotImplementedError("jump")
            if z == 1:
                if q == 0:
                    self.setrp(p, self.fetch16(), ixy)
                else:
                    r = self.add16(self.getrp(2, ixy), self.getrp(p, ixy))
                    self.setrp(2, r, ixy)
                return
            if z == 2:
                if p == 0:
                    if q == 0: self.wr(self.bc, self.a)
                    else: self.a = self.rd(self.bc)
                elif p == 1:
                    if q == 0: self.wr(self.de, self.a)
                    else: self.a = self.rd(self.de)
                elif p == 2:
                    nn = self.fetch16()
                    if q == 0: self.wr16(nn, self.getrp(2, ixy))
                    else: self.setrp(2, self.rd16(nn), ixy)
                else:
                    nn = self.fetch16()
                    if q == 0: self.wr(nn, self.a)
                    else: self.a = self.rd(nn)
                return
            if z == 3:
                self.setrp(p, self.getrp(p, ixy) + (1 if q == 0 else -1), ixy)
                return
            if z in (4, 5):
                v = self.rd(addr) if mem6 else self.getr(y, ixy)
                r = self.inc8(v) if z == 4 else self.dec8(v)
                if mem6: self.wr(addr, r)
                else: self.setr(y, r, ixy)
                return
            if z == 6:
                if mem6:
                    self.wr(addr, self.fetch())
                else:
                    self.setr(y, self.fetch(), ixy)
                return
            if z == 7:
                a = self.a
                if y == 0:
                    c = a >> 7; self.a = (a << 1 | c) & 255
                    self.f = (self.f & (S | Z | PV)) | (self.a & (Y | X)) | c
                elif y == 1:
                    c = a & 1; self.a = (a >> 1 | c << 7) & 255
                    self.f = (self.f & (S | Z | PV)) | (self.a & (Y | X)) | c
                elif y == 2:
                    c = a >> 7; self.a = (a << 1 | self.f & C) & 255
                    self.f = (self.f & (S | Z | PV)) | (self.a & (Y | X)) | c
                elif y == 3:
                    c = a & 1; self.a = (a >> 1 | (self.f & C) << 7) & 255
                    self.f = (self.f & (S | Z | PV)) | (self.a & (Y | X)) | c
                elif y == 4:
                    self.daa()
                elif y == 5:
                    self.a = a ^ 255
                    self.f = (self.f & (S | Z | PV | C)) | H | N | (self.a & (Y | X))
                elif y == 6:      # SCF (Y/X also take the previous Q on a real Z80: masked by the generator)
                    self.f = (self.f & (S | Z | PV)) | (a & (Y | X)) | C
                else:             # CCF
                    self.f = (self.f & (S | Z | PV)) | (a & (Y | X)) | (H if self.f & C else 0) | (0 if self.f & C else C)
                return
        # x == 3
        if z == 1:
            if q == 0:
                self.setrp(p, self.pop(), ixy, af=True)
            elif p == 1:
                self.exx()
            elif p == 2:
                raise NotImplementedError("JP (HL)")
            else:
                self.sp = self.getrp(2, ixy)
            return
        if z == 5 and q == 0:
            self.push(self.getrp(p, ixy, af=True))
            return
        if z == 6:
            self.alu(y, self.fetch())
            return
        if z == 3 and y == 4:
            lo = self.rd16(self.sp)
            self.wr16(self.sp, self.getrp(2, ixy))
            self.setrp(2, lo, ixy)
            return
        if z == 3 and y == 5:
            self.de, self.hl = self.hl, self.de
            return
        if z == 3 and y == 2:       # OUT (n),A
            self.io_out(self.a << 8 | self.fetch(), self.a)
            return
        if z == 3 and y == 3:       # IN A,(n)
            self.a = self.io_in(self.a << 8 | self.fetch()) & 255
            return
        raise NotImplementedError("opcode %02X" % op)

    def exx(self):
        self.bc, self.bc_ = self.bc_, self.bc
        self.de, self.de_ = self.de_, self.de
        self.hl, self.hl_ = self.hl_, self.hl

    def ed(self, op):
        x, y, z = op >> 6, (op >> 3) & 7, op & 7
        p, q = y >> 1, y & 1
        if x == 1:
            if z == 0:      # IN r,(C); y == 6 only the flags
                v = self.io_in(self.bc)
                if y != 6:
                    self.setr(y, v)
                self.f = (self.f & C) | sz53p(v)
            elif z == 1:    # OUT (C),r; y == 6 writes 0
                self.io_out(self.bc, 0 if y == 6 else self.getr(y))
            elif z == 2:
                self.sbc_adc(p, q)
            elif z == 3:
                nn = self.fetch16()
                if q == 0: self.wr16(nn, self.getrp(p))
                else: self.setrp(p, self.rd16(nn))
            elif z == 4:    # NEG and its mirrors
                a = self.a
                self.a = 0
                self.alu(2, a)
            elif z == 5:
                raise NotImplementedError("RETN/RETI")
            elif z == 6:    # IM
                pass
            else:
                if y == 0: self.i = self.a
                elif y == 1: raise NotImplementedError("LD R,A")
                elif y == 2:
                    self.a = self.i
                    self.f = (self.f & C) | sz53(self.a) | (PV if self.iff2 else 0)
                elif y == 3: raise NotImplementedError("LD A,R")
                elif y == 4:    # RRD
                    m = self.rd(self.hl)
                    self.wr(self.hl, (self.a << 4 | m >> 4) & 255)
                    self.a = (self.a & 0xF0) | (m & 15)
                    self.f = (self.f & C) | sz53p(self.a)
                elif y == 5:    # RLD
                    m = self.rd(self.hl)
                    self.wr(self.hl, (m << 4 | self.a & 15) & 255)
                    self.a = (self.a & 0xF0) | (m >> 4)
                    self.f = (self.f & C) | sz53p(self.a)
            return
        if x == 2 and z <= 3 and y >= 4:
            self.block(y, z)
            return
        raise NotImplementedError("ED %02X" % op)

    def sbc_adc(self, p, q):
        self.hl = self.adc16(self.hl, self.getrp(p), q == 0)

    def block(self, y, z):
        dec = y & 1
        rep = y >= 6
        step = -1 if dec else 1
        while True:
            if z == 0:      # LDI / LDD
                v = self.rd(self.hl)
                self.wr(self.de, v)
                self.hl += step; self.de += step; self.bc -= 1
                self.hl &= 0xFFFF; self.de &= 0xFFFF; self.bc &= 0xFFFF
                n = (self.a + v) & 255
                self.f = (self.f & (S | Z | C)) | (Y if n & 2 else 0) | (X if n & 8 else 0) | (PV if self.bc else 0)
                cont = rep and self.bc != 0
            elif z == 1:    # CPI / CPD
                v = self.rd(self.hl)
                r = (self.a - v) & 255
                h = H if (self.a ^ v ^ r) & 0x10 else 0
                self.hl = (self.hl + step) & 0xFFFF
                self.bc = (self.bc - 1) & 0xFFFF
                n = (r - (1 if h else 0)) & 255
                self.f = (self.f & C) | (r & S) | (Z if r == 0 else 0) | h | (Y if n & 2 else 0) | (X if n & 8 else 0) | (PV if self.bc else 0) | N
                cont = rep and self.bc != 0 and r != 0
            elif z == 2:    # INI / IND
                v = self.io_in(self.bc) & 255
                self.wr(self.hl, v)
                self.b = (self.b - 1) & 255
                k = v + ((self.c + (-1 if dec else 1)) & 255)
                self.hl = (self.hl + step) & 0xFFFF
                self.f = sz53(self.b) | (N if v & 0x80 else 0) | ((H | C) if k > 255 else 0) | PAR[(k & 7) ^ self.b]
                cont = rep and self.b != 0
            else:           # OUTI / OUTD
                v = self.rd(self.hl)
                self.b = (self.b - 1) & 255
                self.io_out(self.bc, v)
                self.hl = (self.hl + step) & 0xFFFF
                k = v + self.l
                self.f = sz53(self.b) | (N if v & 0x80 else 0) | ((H | C) if k > 255 else 0) | PAR[(k & 7) ^ self.b]
                cont = rep and self.b != 0
            if not cont:
                break
