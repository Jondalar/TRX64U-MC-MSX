#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# sim/fdc/gen.py: the .DSK image of the bench (737,280 bytes, hex, one byte a line) and the scripts that tb_fdc.sv runs on both sides. gen.py <outdir>
# Every command of the WD279x on drive A (and not-ready on B), a script per case so that a mismatch names its case.
import random, sys, os
out = sys.argv[1]
os.makedirs(out, exist_ok=True)
rnd = random.Random(0x279)
img = bytes(rnd.randrange(256) for _ in range(737280))
open(os.path.join(out, "img.hex"), "w").write("\n".join("%02x" % b for b in img) + "\n")

PRE = ["SETUP 0 0 1", "DELAY 20000", "W 0 03", "WAIT 3000", "R 0", "R 1"]       # drive A, side 0, motor on, restore
def seek(t, flags="1B"):  return ["W 3 %02x" % t, "W 0 %s" % flags, "WAIT 3000", "R 0", "R 1"]
def rd(sec, n=512, cmd="80"): return ["W 2 %02x" % sec, "W 0 %s" % cmd, "RD %d" % n, "WAIT 4000", "R 0", "R 2", "RI"]
def wrs(sec, n=512, cmd="A0", seed=33): return ["W 2 %02x" % sec, "W 0 %s" % cmd, "WRB %d %d" % (n, seed), "WAIT 4000", "R 0", "R 2", "RI"]

def fmt(track, side, nsec=9, seed=5):
    s = ["WRX 4E 80", "WRX 00 12", "WRX F6 3", "WRX FC 1", "WRX 4E 50"]
    for r in range(1, nsec + 1):
        s += ["WRX 00 12", "WRX F5 3", "WRX FE 1", "WRX %02x 1" % track, "WRX %02x 1" % side, "WRX %02x 1" % r, "WRX 02 1", "WRX F7 1", "WRX 4E 22",
              "WRX 00 12", "WRX F5 3", "WRX FB 1", "WRB 512 %d" % (seed + r), "WRX F7 1", "WRX 4E 54"]
    return s + ["WRX 4E 200"]

cases = {
  "restore":    PRE,
  "seek":       PRE + seek(10) + ["R 3"],
  "seek_nov":   PRE + seek(20, "13"),                      # no verify
  "stepin":     PRE + ["W 0 43", "WAIT 3000", "R 0", "R 1", "W 0 53", "WAIT 3000", "R 1", "W 0 63", "WAIT 3000", "R 1"],   # step, step in u, step out u
  "readsec":    PRE + seek(10) + rd(3),
  "readmulti":  PRE + seek(3) + rd(1, 4608, "90"),
  "readside":   PRE + seek(4) + ["SETUP 0 1 1", "DELAY 1000"] + rd(2, 512, "8A"),         # side compare, S = 1 with h bit
  "readaddr":   PRE + seek(7) + ["W 0 C0", "RD 6", "WAIT 3000", "R 0", "R 1", "R 2", "RI"],
  "readtrack":  PRE + seek(2) + ["W 0 E0", "RD 6250", "WAIT 3000", "R 0", "RI"],
  "rnf":        PRE + seek(5) + rd(12, 0),
  "writesec":   PRE + seek(6) + wrs(5) + rd(5),
  "writemulti": PRE + seek(8) + wrs(1, 1536, "B0", 99) + rd(1, 1536, "90"),
  "writetrack": PRE + seek(30) + ["W 0 F0"] + fmt(30, 0) + ["WAIT 3000", "R 0", "RI"] + rd(4) + rd(9),
  "force":      PRE + seek(1) + ["W 0 80"] + ["W 2 01"] + ["W 0 80", "DELAY 5000", "W 0 D0", "WAIT 2000", "R 0", "RI", "W 0 D8", "R 0", "RI", "R 0"],
  "notready":   PRE + ["SETUP 1 0 1", "DELAY 20000", "W 2 01", "W 0 80", "WAIT 2000", "R 0", "RI", "W 0 A0", "WAIT 2000", "R 0", "W 0 C0", "WAIT 2000", "R 0", "W 0 03", "WAIT 3000", "R 0"],
  "side1":      PRE + seek(9) + ["SETUP 0 1 1", "DELAY 1000"] + rd(6) + wrs(7, 512, "A0", 77),
}
for k, v in cases.items():
    open(os.path.join(out, k + ".txt"), "w").write("\n".join(v) + "\n")
print(" ".join(cases))
