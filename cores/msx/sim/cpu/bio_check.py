#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""The flags, B, HL and MEMPTR of every INI / IND / OUTI / OUTD / INIR / INDR / OTIR / OTDR the bench ran (tb_cpu.sv +bio=1), against a model written from
openMSX's CPUCore::BLOCK_IN and BLOCK_OUT (src/cpu/CPUCore.cc, Z80 branch; openMSX 20 master read 2026-12-18), not from tv80.sv:

  IN:  BC := BC - 0x100; val read from port BC; (HL) := val; HL += inc; k = val + ((C + inc) & 0xFF); MEMPTR = BC_before + inc
  OUT: val = (HL); HL += inc; port BC := val (BC before the decrement); BC := BC - 0x100; k = val + L (after the HL update); MEMPTR = BC_after + inc
  F  = ((val & 0x80) >> 6) | (k > 0xFF ? H | C : 0) | ZSXY(B) | (parity-even((k & 7) ^ B) ? P : 0), B = the decremented B; inc = +1 for INI OUTI INIR OTIR

usage: bio_check.py <bench output> [--any]   (--any: an image of random bytes need not run all eight opcodes)   (a line "BIO op bc hl val f bc' hl' memptr intcycle_n", hex)"""
import sys

def parity_even(x):
    return bin(x & 0xFF).count("1") % 2 == 0

def model(op, bc, hl, val):
    inc = 1 if op in (0xA2, 0xA3, 0xB2, 0xB3) else -1
    is_in = op in (0xA2, 0xAA, 0xB2, 0xBA)
    bc_after = (bc - 0x100) & 0xFFFF
    hl_after = (hl + inc) & 0xFFFF
    if is_in:
        k = val + (((bc & 0xFF) + inc) & 0xFF)
        mp = (bc + inc) & 0xFFFF
    else:
        k = val + (hl_after & 0xFF)
        mp = (bc_after + inc) & 0xFFFF
    b = bc_after >> 8
    f = (val & 0x80) >> 6
    if k & 0x100:
        f |= 0x11
    f |= (0x40 if b == 0 else 0) | (b & 0xA8)
    if parity_even((k & 7) ^ b):
        f |= 0x04
    return f, bc_after, hl_after, mp

bad = 0
n = {}
for line in open(sys.argv[1]):
    if not line.startswith("BIO "):
        continue
    fields = line.split()[1:]
    op, bc, hl, val, f, bc2, hl2, mp = (int(x, 16) for x in fields[:8])
    ack = fields[8] == "1"                  # an interrupt acknowledge came before the next instruction: MEMPTR already holds its vector
    ef, ebc, ehl, emp = model(op, bc, hl, val)
    n[op] = n.get(op, 0) + 1
    if (f, bc2, hl2) != (ef, ebc, ehl) or (not ack and mp != emp):
        bad += 1
        if bad <= 5:
            print("  ED %02X BC %04X HL %04X val %02X: F %02X BC %04X HL %04X MEMPTR %04X, openMSX gives F %02X BC %04X HL %04X MEMPTR %04X" % (op, bc, hl, val, f, bc2, hl2, mp, ef, ebc, ehl, emp))
print("%d block I/O instructions checked (%s)%s" % (sum(n.values()), " ".join("%02X:%d" % kv for kv in sorted(n.items())), "" if bad == 0 else ", %d WRONG" % bad))
sys.exit(1 if bad or (len(n) < 8 and "--any" not in sys.argv) else 0)
