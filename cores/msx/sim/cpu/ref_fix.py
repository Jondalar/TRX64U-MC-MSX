#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""The reference of run.sh: the vendored tv80.sv with the one correction rtl/patched/tv80.sv carries besides N1: IN r,(C), LD A,I and LD A,R set X and Y
(F3, F5) from the result as a Z80 does (openMSX in_R_c, ld_a_IR; the R800 keeps them). The same three lines, so the lockstep compare sees only N1 and N2.
usage: ref_fix.py <vendored tv80.sv> <out>"""
import sys
t = open(sys.argv[1], encoding="utf-8").read()
for a, b in (
    ("                                F[Flag_Z] <= I == 8'd0;                 // Added by t.hara, 2022/Nov/05th\n",
     "                                if (~R800_mode) begin F[Flag_X] <= I[3]; F[Flag_Y] <= I[5]; end\n"),
    ("                                F[Flag_Z] <= R == 8'd0;                 // Added by t.hara, 2022/Nov/05th\n",
     "                                if (~R800_mode) begin F[Flag_X] <= R[3]; F[Flag_Y] <= R[5]; end\n"),
    ("                    F[Flag_P] <= ~(^DI_Reg);\n",
     "                    if (~R800_mode) begin F[Flag_X] <= DI_Reg[3]; F[Flag_Y] <= DI_Reg[5]; end\n"),
):
    if t.count(a) != 1:
        raise SystemExit("ref_fix: the vendored tv80.sv is not as the correction expects: " + a.strip())
    t = t.replace(a, a + b)
open(sys.argv[2], "w", encoding="utf-8", newline="\n").write(t)
