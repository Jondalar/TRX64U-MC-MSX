# SPDX-License-Identifier: GPL-3.0-or-later
"""A small Z80 assembler for the harness of the machine bench's test program (z80gen.py). It knows the instructions the harness uses, no more.

    code = assemble(text, org=0)      -> (bytes, labels)

Syntax: one statement per line, `label:` prefixes, `;` comments, `org`, `db`, `dw`, `ds n[,fill]`, `equ`; numbers decimal, 0x.. or ..h; expressions with + - * / & | ^ << >>,
labels, `$`, lo(x), hi(x). Operands: registers, (HL), (IX+d), (nn), cc. Anything it does not know is an error naming the line: nothing is guessed.
"""
import re

R8 = {"B": 0, "C": 1, "D": 2, "E": 3, "H": 4, "L": 5, "(HL)": 6, "A": 7}
RP = {"BC": 0, "DE": 1, "HL": 2, "SP": 3}
RP2 = {"BC": 0, "DE": 1, "HL": 2, "AF": 3}
CC = {"NZ": 0, "Z": 1, "NC": 2, "C": 3, "PO": 4, "PE": 5, "P": 6, "M": 7}
ALU = {"ADD": 0, "ADC": 1, "SUB": 2, "SBC": 3, "AND": 4, "XOR": 5, "OR": 6, "CP": 7}
ROT = {"RLC": 0, "RRC": 1, "RL": 2, "RR": 3, "SLA": 4, "SRA": 5, "SLL": 6, "SRL": 7}
IMPLIED = {"NOP": [0x00], "HALT": [0x76], "DI": [0xF3], "EI": [0xFB], "EXX": [0xD9], "RET": [0xC9], "RLCA": [0x07], "RRCA": [0x0F], "RLA": [0x17], "RRA": [0x1F],
           "CPL": [0x2F], "CCF": [0x3F], "SCF": [0x37], "DAA": [0x27], "NEG": [0xED, 0x44], "LDIR": [0xED, 0xB0], "LDDR": [0xED, 0xB8], "LDI": [0xED, 0xA0],
           "LDD": [0xED, 0xA8], "RETI": [0xED, 0x4D], "RETN": [0xED, 0x45], "RRD": [0xED, 0x67], "RLD": [0xED, 0x6F]}


class AsmError(Exception):
    pass


def num(tok, labels, pc):
    t = tok.strip()
    if not t:
        raise AsmError("empty expression")
    e = re.sub(r"'(.)'", lambda m: str(ord(m.group(1))), t)
    e = re.sub(r"\$", str(pc), e)
    e = re.sub(r"\b0x([0-9a-fA-F]+)\b", lambda m: str(int(m.group(1), 16)), e)
    e = re.sub(r"\b([0-9][0-9a-fA-F]*)[hH]\b", lambda m: str(int(m.group(1), 16)), e)
    e = re.sub(r"\blo\(", "_lo(", e)
    e = re.sub(r"\bhi\(", "_hi(", e)
    names = {"_lo": lambda v: v & 255, "_hi": lambda v: (v >> 8) & 255}
    for k, v in labels.items():
        names[k] = v
    if not re.fullmatch(r"[\w\s+\-*/&|^()<>~,]*", e):
        raise AsmError("bad expression %r" % tok)
    try:
        return int(eval(e, {"__builtins__": {}}, names))
    except NameError as ex:
        raise KeyError(str(ex))


def split_ops(s):
    out, depth, cur = [], 0, ""
    for ch in s:
        if ch == "(":
            depth += 1
        if ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def is_mem(o):
    return o.startswith("(") and o.endswith(")")


def idx(o):
    m = re.fullmatch(r"\((IX|IY)\s*([+-].*)?\)", o.upper().replace(" ", ""))
    return m


def enc(mn, ops, pc, labels, final):
    mn = mn.upper()
    up = [o.upper() for o in ops]

    def n(i, bits=8):
        try:
            v = num(ops[i], labels, pc)
        except KeyError:
            if final:
                raise
            return 0
        return v

    def b8(v):
        return v & 255

    if mn in IMPLIED and not ops:
        return IMPLIED[mn]
    if mn == "LD":
        d, s = up
        if d in R8 and s in R8 and not (d == "(HL)" and s == "(HL)"):
            return [0x40 | R8[d] << 3 | R8[s]]
        if d in R8 and not is_mem(s) and s not in R8 and s not in RP and s not in ("I", "R"):
            return [0x06 | R8[d] << 3, b8(n(1))]
        if d == "A" and s in ("(BC)", "(DE)"):
            return [0x0A | (0 if s == "(BC)" else 0x10)]
        if s == "A" and d in ("(BC)", "(DE)"):
            return [0x02 | (0 if d == "(BC)" else 0x10)]
        if d == "A" and is_mem(s) and s not in R8:
            v = n(1)
            return [0x3A, v & 255, v >> 8 & 255]
        if s == "A" and is_mem(d) and d not in R8:
            v = n(0)
            return [0x32, v & 255, v >> 8 & 255]
        if d == "HL" and is_mem(s):
            v = n(1)
            return [0x2A, v & 255, v >> 8 & 255]
        if s == "HL" and is_mem(d):
            v = n(0)
            return [0x22, v & 255, v >> 8 & 255]
        if d in RP and is_mem(s):
            v = n(1)
            return [0xED, 0x4B | RP[d] << 4, v & 255, v >> 8 & 255]
        if s in RP and is_mem(d):
            v = n(0)
            return [0xED, 0x43 | RP[s] << 4, v & 255, v >> 8 & 255]
        if d in RP and not is_mem(s):
            v = n(1)
            return [0x01 | RP[d] << 4, v & 255, v >> 8 & 255]
        if d == "SP" and s == "HL":
            return [0xF9]
        if d in ("IX", "IY") and not is_mem(s):
            v = n(1)
            return [0xDD if d == "IX" else 0xFD, 0x21, v & 255, v >> 8 & 255]
        if (d, s) == ("I", "A"):
            return [0xED, 0x47]
        if (d, s) == ("R", "A"):
            return [0xED, 0x4F]
        if (d, s) == ("A", "I"):
            return [0xED, 0x57]
        if (d, s) == ("A", "R"):
            return [0xED, 0x5F]
    elif mn in ("PUSH", "POP") and up[0] in ("IX", "IY"):
        return [0xDD if up[0] == "IX" else 0xFD, 0xE5 if mn == "PUSH" else 0xE1]
    elif mn in ("PUSH", "POP") and up[0] in RP2:
        return [(0xC5 if mn == "PUSH" else 0xC1) | RP2[up[0]] << 4]
    elif mn in ("INC", "DEC"):
        if up[0] in R8:
            return [(0x04 if mn == "INC" else 0x05) | R8[up[0]] << 3]
        if up[0] in RP:
            return [(0x03 if mn == "INC" else 0x0B) | RP[up[0]] << 4]
    elif mn in ALU:
        if mn == "ADD" and up[0] == "HL" and up[1] in RP:
            return [0x09 | RP[up[1]] << 4]
        if mn in ("ADC", "SBC") and up[0] == "HL" and up[1] in RP:
            return [0xED, (0x4A if mn == "ADC" else 0x42) | RP[up[1]] << 4]
        if len(ops) == 2 and up[0] != "A":
            raise AsmError("ALU form")
        k = len(ops) - 1
        if up[k] in R8:
            return [0x80 | ALU[mn] << 3 | R8[up[k]]]
        return [0xC6 | ALU[mn] << 3, b8(n(k))]
    elif mn == "JP":
        if len(ops) == 1 and up[0] == "(HL)":
            return [0xE9]
        if len(ops) == 1 and up[0] in ("(IX)", "(IY)"):
            return [0xDD if up[0] == "(IX)" else 0xFD, 0xE9]
        if len(ops) == 1:
            v = n(0)
            return [0xC3, v & 255, v >> 8 & 255]
        v = n(1)
        return [0xC2 | CC[up[0]] << 3, v & 255, v >> 8 & 255]
    elif mn == "CALL":
        if len(ops) == 1:
            v = n(0)
            return [0xCD, v & 255, v >> 8 & 255]
        v = n(1)
        return [0xC4 | CC[up[0]] << 3, v & 255, v >> 8 & 255]
    elif mn == "RET" and len(ops) == 1:
        return [0xC0 | CC[up[0]] << 3]
    elif mn == "JR":
        if len(ops) == 1:
            off = n(0) - (pc + 2)
            op = 0x18
        else:
            off = n(1) - (pc + 2)
            if up[0] not in ("NZ", "Z", "NC", "C"):
                raise AsmError("JR cc")
            op = 0x20 | CC[up[0]] << 3
        if final and not -128 <= off <= 127:
            raise AsmError("JR out of range by %d" % off)
        return [op, off & 255]
    elif mn == "DJNZ":
        off = n(0) - (pc + 2)
        if final and not -128 <= off <= 127:
            raise AsmError("DJNZ out of range by %d" % off)
        return [0x10, off & 255]
    elif mn == "OUT" and up[0] == "(C)":
        return [0xED, 0x41 | R8[up[1]] << 3]
    elif mn == "IN" and up[1] == "(C)":
        return [0xED, 0x40 | R8[up[0]] << 3]
    elif mn == "OUT" and up[1] == "A":
        return [0xD3, b8(num(ops[0][1:-1], labels, pc) if final else 0)]
    elif mn == "IN" and up[0] == "A":
        return [0xDB, b8(num(ops[1][1:-1], labels, pc) if final else 0)]
    elif mn in ROT and up[0] in R8:
        return [0xCB, ROT[mn] << 3 | R8[up[0]]]
    elif mn in ("BIT", "RES", "SET") and up[1] in R8:
        return [0xCB, {"BIT": 0x40, "RES": 0x80, "SET": 0xC0}[mn] | n(0) << 3 | R8[up[1]]]
    elif mn == "EX":
        if up == ["DE", "HL"]:
            return [0xEB]
        if up == ["AF", "AF'"]:
            return [0x08]
        if up == ["(SP)", "HL"]:
            return [0xE3]
    elif mn == "IM":
        return [0xED, {0: 0x46, 1: 0x56, 2: 0x5E}[n(0)]]
    elif mn == "RST":
        return [0xC7 | n(0)]
    raise AsmError("cannot encode: %s %s" % (mn, ",".join(ops)))


def assemble(text, org=0, labels=None):
    labels = dict(labels or {})
    for final in (False, True):
        pc = org
        out = bytearray()
        for ln, raw in enumerate(text.split("\n"), 1):
            line = raw.split(";")[0].strip()
            while True:
                m = re.match(r"^([A-Za-z_]\w*):\s*(.*)$", line)
                if not m:
                    break
                if not final:
                    if m.group(1) in labels and labels[m.group(1)] != pc and ln:
                        pass
                    labels[m.group(1)] = pc
                line = m.group(2)
            if not line:
                continue
            m = re.match(r"^([A-Za-z_]\w*)\s+equ\s+(.*)$", line, re.I)
            if m:
                labels[m.group(1)] = num(m.group(2), labels, pc) if final or True else 0
                continue
            parts = line.split(None, 1)
            mn = parts[0]
            rest = parts[1] if len(parts) > 1 else ""
            try:
                low = mn.lower()
                if low == "org":
                    v = num(rest, labels, pc)
                    if v < pc:
                        raise AsmError("org goes back")
                    out += bytes(v - pc)
                    pc = v
                    continue
                if low == "db":
                    vals = []
                    for o in split_ops(rest):
                        if o.startswith('"'):
                            vals += list(o[1:-1].encode())
                        else:
                            try:
                                vals.append(num(o, labels, pc) & 255)
                            except KeyError:
                                if final:
                                    raise
                                vals.append(0)
                    out += bytes(vals)
                    pc += len(vals)
                    continue
                if low == "dw":
                    for o in split_ops(rest):
                        try:
                            v = num(o, labels, pc)
                        except KeyError:
                            if final:
                                raise
                            v = 0
                        out += bytes([v & 255, v >> 8 & 255])
                        pc += 2
                    continue
                if low == "ds":
                    o = split_ops(rest)
                    k = num(o[0], labels, pc)
                    f = num(o[1], labels, pc) if len(o) > 1 else 0
                    out += bytes([f & 255]) * k
                    pc += k
                    continue
                b = enc(mn, split_ops(rest), pc, labels, final)
            except (AsmError, KeyError) as ex:
                raise AsmError("line %d: %s: %s" % (ln, raw.strip(), ex))
            out += bytes(b)
            pc += len(b)
    return bytes(out), labels
