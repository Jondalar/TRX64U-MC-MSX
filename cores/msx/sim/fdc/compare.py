#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# sim/fdc/compare.py ref.log new.log [refimg newimg]: the same lines in the same order with equal values; the times (us) within TOL_US + TOL_REL of the line's time.
# The stated tolerance (9.2 "timing within a stated tolerance"): 25 ms + 3 %, the face's sector latency and the vendored track load against each other.
import sys
TOL_US, TOL_REL = 25000, 0.03
def load(p):
    r = []
    for l in open(p):
        t, op, v = l.split()
        r.append((int(t), op, int(v)))
    return r
a, b = load(sys.argv[1]), load(sys.argv[2])
bad = 0
if len(a) != len(b):
    print("FAIL  %d lines against %d" % (len(a), len(b))); bad += 1
for i, (x, y) in enumerate(zip(a, b)):
    if x[1] != y[1] or x[2] != y[2]:
        print("FAIL  line %d: ref %s %d  new %s %d (t %d / %d us)" % (i + 1, x[1], x[2], y[1], y[2], x[0], y[0])); bad += 1
        if bad > 5: break
    elif abs(x[0] - y[0]) > TOL_US + TOL_REL * x[0]:
        print("FAIL  line %d %s: ref at %d us, new at %d us" % (i + 1, x[1], x[0], y[0])); bad += 1
        if bad > 5: break
if len(sys.argv) > 4 and open(sys.argv[3]).read() != open(sys.argv[4]).read():
    print("FAIL  the images differ"); bad += 1
sys.exit(1 if bad else 0)
