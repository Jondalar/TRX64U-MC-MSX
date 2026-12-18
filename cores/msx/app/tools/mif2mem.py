#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Altera .mif -> $readmemh .mem (docs/specs/msx-architecture.md 1.3): one word per line, DEPTH lines, hex digits for WIDTH bits.
#   mif2mem.py <in.mif> <out.mem>            write
#   mif2mem.py --check <in.mif> <out.mem>    exit 1 when <out.mem> is not what the write gives
# Reads what the vendored kbd.mif and kbd_pc.mif use: DEPTH, WIDTH, ADDRESS_RADIX, DATA_RADIX (HEX, BIN, DEC, UNS or OCT), `CONTENT BEGIN ... END;`
# with `addr : w w w ...;` (words at addr, addr+1, ...) and `[a..b] : w;` (a range of one word); `--` and `%...%` comments. A word or address
# outside DEPTH, a word wider than WIDTH, a missing header field or a word written twice stops with an error: a .mem is never made from
# something half understood. Cells the file does not name are 0 (what Altera's compiler fills).
import os
import re
import sys

RADIX = {"HEX": 16, "BIN": 2, "DEC": 10, "UNS": 10, "OCT": 8}


def convert(text):
    text = re.sub(r"%[^%]*%", "", text)
    text = "\n".join(l.split("--", 1)[0] for l in text.splitlines())
    hdr = {}
    for k in ("DEPTH", "WIDTH", "ADDRESS_RADIX", "DATA_RADIX"):
        m = re.search(r"\b%s\s*=\s*(\w+)\s*;" % k, text, re.I)
        if not m:
            raise SystemExit("mif2mem: no %s" % k)
        hdr[k] = m.group(1).upper()
    depth, width = int(hdr["DEPTH"]), int(hdr["WIDTH"])
    for k in ("ADDRESS_RADIX", "DATA_RADIX"):
        if hdr[k] not in RADIX:
            raise SystemExit("mif2mem: %s %s is not understood" % (k, hdr[k]))
    ar, dr = RADIX[hdr["ADDRESS_RADIX"]], RADIX[hdr["DATA_RADIX"]]
    m = re.search(r"\bCONTENT\s+BEGIN\b(.*?)\bEND\s*;", text, re.S | re.I)
    if not m:
        raise SystemExit("mif2mem: no CONTENT BEGIN ... END;")
    mem = [None] * depth
    for stmt in m.group(1).split(";"):
        stmt = stmt.strip()
        if not stmt:
            continue
        if ":" not in stmt:
            raise SystemExit("mif2mem: no ':' in %r" % stmt[:40])
        a, w = stmt.split(":", 1)
        a = a.strip()
        rng = re.fullmatch(r"\[\s*(\w+)\s*\.\.\s*(\w+)\s*\]", a)
        try:
            lo, hi = (int(rng.group(1), ar), int(rng.group(2), ar)) if rng else (int(a, ar), None)
            words = [int(x, dr) for x in w.split()]
        except ValueError:
            raise SystemExit("mif2mem: unreadable number in %r" % stmt[:40])
        if hi is not None:
            if len(words) != 1 or hi < lo:
                raise SystemExit("mif2mem: a range takes one word: %r" % stmt[:40])
            words = words * (hi - lo + 1)
        for i, v in enumerate(words):
            ad = lo + i
            if ad >= depth or v >> width:
                raise SystemExit("mif2mem: address %d or word %d outside DEPTH %d / WIDTH %d" % (ad, v, depth, width))
            if mem[ad] is not None:
                raise SystemExit("mif2mem: address %d written twice" % ad)
            mem[ad] = v
    digits = (width + 3) // 4
    return "".join("%0*X\n" % (digits, v or 0) for v in mem)


def main(argv):
    check = argv[:1] == ["--check"]
    if check:
        argv = argv[1:]
    if len(argv) != 2:
        raise SystemExit("usage: mif2mem.py [--check] <in.mif> <out.mem>")
    out = convert(open(argv[0], encoding="ascii").read())
    if check:
        have = open(argv[1], encoding="ascii", newline="").read() if os.path.exists(argv[1]) else None
        if have != out:
            print("mif2mem: %s is not what %s gives" % (argv[1], argv[0]), file=sys.stderr)
            return 1
        return 0
    with open(argv[1], "w", encoding="ascii", newline="") as f:
        f.write(out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
