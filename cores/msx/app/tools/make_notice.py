#!/usr/bin/env python3
"""Write cores/msx/app/data/NOTICE and ESE-NOTICE from the vendored files (the licence texts are cut out of the files that carry them,
never typed). `make_notice.py` writes; `make_notice.py --check` fails if the two files on disk differ from what the vendored tree gives.
The groups and licences are the table of docs/specs/msx-architecture.md 1.1 as read from each file's header in WP1."""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.dirname(os.path.dirname(HERE))
RTL = os.path.join(CORE, "vendor/msx_mister/rtl")
DATA = os.path.join(CORE, "app/data")
COMMIT = "0aac8a51d36db9fb8ea3cf8cafa68131946982bb"


def lines(rel):
    with open(os.path.join(RTL, rel), encoding="utf-8") as f:
        return f.read().split("\n")


def cut(rel, start, end, prefix):
    """the lines from the first match of start to the first match of end (both inclusive), the comment prefix stripped"""
    ls, out, on = lines(rel), [], False
    for ln in ls:
        if not on and re.search(start, ln):
            on = True
        if on:
            out.append(re.sub(prefix, "", ln, count=1).rstrip())
            if re.search(end, ln):
                return out
    raise SystemExit("make_notice: no %r..%r in %s" % (start, end, rel))


def same_terms(files, start, end, prefix):
    """every file of the group carries the same terms as the first; returns that text"""
    ref = cut(files[0], start, end, prefix)
    for f in files[1:]:
        if cut(f, start, end, prefix) != ref:
            raise SystemExit("make_notice: %s differs from %s" % (f, files[0]))
    return ref


T80 = ["peripheral/CPU/" + n for n in ("tv80.sv", "tv80a.sv", "tv80_alu.sv", "tv80_mcode.sv", "tv80_reg.sv")]
VDP18 = ["peripheral/VIDEO/VDP18/vdp18_" + n for n in ("addr_mux", "col_mux", "core", "cpuio", "ctrl", "hor_vert", "pattern", "sprite")]
VDP18 = [f + ".sv" for f in VDP18]
OHNAKA = ["peripheral/VIDEO/VDP/vdp%s.sv" % n for n in ("", "_colordec", "_command", "_graphic123m", "_graphic4567", "_hvcounter", "_interrupt",
                                                          "_ntsc_pal", "_package", "_register", "_spinforam", "_sprite", "_ssg", "_text12")]
ESE_EN = ["msx/msx_slots/mappers/megaram.sv", "peripheral/SOUND/scc_wave.sv", "peripheral/rtc.sv"]


def block(title, ls):
    return ["", "-" * 78, title, "-" * 78] + ls + [""]


def ese():
    jp_en = same_terms(OHNAKA, r"^//  本ソフトウェア", r"POSSIBILITY OF SUCH DAMAGE", r"^//  ?")
    en = same_terms(ESE_EN, r"^// Redistribution and use of this source code", r"ADVISED OF THE POSSIBILITY OF SUCH DAMAGE", r"^// ?")
    o = ["ESE terms of use (carried by 17 vendored files)", "=" * 50, "",
         "These are the terms in the headers of the files below, reproduced from them. Both texts forbid sale and any commercial",
         "product or activity without specific prior written permission of the copyright holder; a .cor that holds these parts may",
         "therefore not be sold or used commercially without that permission (LICENSING.md). Decision Q1 of docs/specs/msx.md: the ESE parts",
         "are taken, with this notice.", "",
         "A. Kunihiko Ohnaka's ESE-VDP (Copyright (C) 2000-2006; rtl/peripheral/VIDEO/VDP/):"]
    o += ["   " + f for f in OHNAKA]
    o += ["", "The Japanese text is the formal document; the English translation is for reference only (as the files say).", ""] + jp_en
    o += ["", "", "B. The same terms in the English wording of the files that carry only that:",
          "   msx/msx_slots/mappers/megaram.sv  Copyright (c) 2006 Kazuhiro Tsujikawa (ESE Artists' factory)",
          "   peripheral/SOUND/scc_wave.sv      Copyright (c) 2006 Kazuhiro Tsujikawa (ESE Artists' factory)",
          "   peripheral/rtc.sv                 Copyright (c) 2008 Takayuki Hara", ""] + en
    return "\n".join(o) + "\n"


def notice():
    t80 = same_terms(T80, r"^// All rights reserved", r"POSSIBILITY OF SUCH DAMAGE", r"^// ?")
    lae = same_terms(VDP18, r"^// All rights reserved", r"POSSIBILITY OF SUCH DAMAGE", r"^// ?")
    with open(os.path.join(RTL, "peripheral/SOUND/ikaopll/LICENSE"), encoding="utf-8") as f:
        ika = f.read().rstrip().split("\n")
    jt49 = cut("peripheral/SOUND/jt49/hdl/jt49.v", r"This file is part of JT49", r"Author: Jose Tejada", r"^\s*(/\*)?\s{0,2}")
    jt8255 = cut("peripheral/jt8255.v", r"This file is part of JT8255", r"Date: 28-3-2021", r"^\s*(/\*)?\s{0,2}")
    with open(os.path.join(DATA, "CBIOS-LICENSE"), encoding="utf-8") as f:
        cb = f.read().rstrip().split("\n")
    o = """NOTICE: the third-party code and data in the MSX core of TRX64U MultiCore
========================================================================

This core is built on MiSTer-devel/MSX_MiSTer (https://github.com/MiSTer-devel/MSX_MiSTer), commit
%s, by Molekula and the authors named below. The files are vendored byte for byte
(cores/msx/vendor/msx_mister/ for the RTL, cores/msx/app/data/msx_mister/ for the data); app/data/MANIFEST.sha256 lists every file with its
SHA-256 and the commit, and app/tools/vendor_msx_mister.py proves the tree equals the commit. The repository's own LICENSE (GPL-3.0) is
app/data/msx_mister/LICENSE. The licence of each file is the one in its own header; a header IS the licence text, this list only groups them.

Files and their licences (rtl/ = vendor/msx_mister/rtl/)
--------------------------------------------------------
Molekula's machine, slots, mappers, devices, nvram, memory_upload, FDD, WD279x, keyboard, flash, uart_rx,
  msx_system, package, ... (everything with a "Copyright (c) ... Molekula" header and SPDX GPL-3.0-or-later; 85 files)
                                                         GPL-3.0-or-later
Floppy: peripheral/FDC/TC8566AF/*, peripheral/FDC/modem/* (12 files; ports of PC88_MiSTer / X68000_MiSTer VHDL; sftfrac.sv is a port of
  GPL-2.0-or-later code by Yoshiaki Okuyama, used under GPL-3.0)
                                                         GPL-3.0-only (SPDX in each file)
peripheral/tape.sv (MSX CAS Player, Copyright (C) 2022 molekula)   GPL-2.0-or-later (its header)
peripheral/ddram.sv (Copyright (c) 2017 Sorgelig)                   GPL-3.0-or-later (its header)
peripheral/SOUND/jt49/ (Jose Tejada Gomez, JT49)                     GPL-3.0-or-later (its headers and LICENSE)
peripheral/jt8255.v (Jose Tejada Gomez, JT8255)                      MIT (its header; text below)
peripheral/CPU/tv80*.sv (5 files; Daniel Wallner's T80 as ported to TV80; the core is TV80a)
                                                         Daniel Wallner's T80 licence, BSD-style, text below.
                                                         tv80n.sv (Guy Hutchison, MIT) is not vendored.
peripheral/VIDEO/VDP18/ (Arnim Laeuger, TMS9918 core)                BSD-style, text below (8 files carry it)
peripheral/SOUND/ikaopll/ (Raki, IKAOPLL)                            BSD-2-Clause (its LICENSE, below)
ESE parts, 17 files: peripheral/VIDEO/VDP/ (14 files, Kunihiko Ohnaka), msx/msx_slots/mappers/megaram.sv and peripheral/SOUND/scc_wave.sv
  (Kazuhiro Tsujikawa), peripheral/rtc.sv (Takayuki Hara)
                                                         the ESE terms in ESE-NOTICE: NO SALE, NO COMMERCIAL USE without written permission
C-BIOS 0.34 ROMs (app/data/msx_mister/tools/CreateMSXpack/ROM/cbios/, 19 files)   BSD-2-Clause style, text below
tools/CreateMSXpack/ (machine XMLs, createComp.py, tools.py, *.json) and tools/CreateCRC/ (createDB.py, romtypes.json, mappersOverride.txt)
                                                         Molekula / MiSTer-devel, repository LICENSE (GPL-3.0); no header of their own
tools/CreateCRC/vampier.db                                 no licence found for the data (see below)

Files without a licence text of their own
-----------------------------------------
rtl/lib/crc32.sv, rtl/peripheral/VIDEO/VDP/vdp_ram.sv: no header; read as the repository's GPL-3.0-or-later.
rtl/peripheral/VIDEO/VDP18/vdp18_clk_gen.sv, vdp18_pack-p.sv: no header; vdp18_col_pack-p.sv has only "Copyright (c) 2006, Arnim Laeuger" and
  "All rights reserved". All three are read as part of Arnim Laeuger's TMS9918 core (BSD-style text below); that reading is ours, the files do not say it.
rtl/peripheral/SOUND/ikaopll/src/ (9 files): no header; the directory's LICENSE (BSD-2-Clause, Raki) applies.
rtl/peripheral/ps2mouse.sv: its header says "after MSX-old_MiSTer ps2mouse.v". That file (MiSTer-devel/MSX-old_MiSTer, rtl/peripheral/ps2mouse.v,
  by Sorgelig per git history, repository commit 2b093a7f) has no header and the repository has no licence file besides IKAOPLL's.
  Neither file states a licence; read as GPL-3.0-or-later (this repository's LICENSE). Open.
rtl/peripheral/VIDEO/VDP/vdp_access_slots.sv: no header; it says it is fitted "after openMSX" (VDPAccessSlots.cc, VDPCmdEngine.cc, VDP.cc).
  openMSX's README (as read 2026-12-17) puts every source file without its own notice under "the GNU Public License (GPL)", with doc/GPL.txt,
  which is version 2, and does not say "or later". If the file derives from that code it may be GPL-2.0-only, which does not combine with the
  GPL-3.0-only floppy files (TC8566AF, modem). Not decided: the question goes to MSX_MiSTer upstream (needs Alex's OK); until answered, read as
  GPL-3.0-or-later. Open.

Data
----
tools/CreateCRC/vampier.db (65,208 bytes): a ROM identification database taken from MSX_MiSTer as it is tracked there. No licence for the data
  was found. The dump it was made from holds personal data and is not in the repository (tools/CreateCRC/README.md there). It is removed on request
  of the author (decision D4 of docs/specs/msx.md).
No other ROM, disk image or firmware image is in this tree. The 19 C-BIOS ROMs are the only ROM files; every other .rom/.bin/.dsk/.cas/.mx1/.mx2/.rbf
of MSX_MiSTer is left out (app/tools/vendor_msx_mister.py refuses them).

Left out of the vendored copy
-----------------------------
sys/ (MiSTer framework), MSX.sv and the Quartus files, pll, sdram.sv, bram.vhd, led_overlay, midi_port, spi_divmmc, every *.qip and test bench;
jt51, opl4 and the OPM, YM2148, MIDI, OCM, S1990, turbo R PCM/pause, system timer devices and the mfrsd, yamanooto, ocm_ipl, turbor_fdc, dram,
eseRam mappers (out of scope, decision Q2; they are replaced by stubs of ours); tv80n.sv; ocm_iplrom.rom and every other ROM.

Changed copies
--------------
None yet. Each patched copy (WP2 on) is a file of ours in cores/msx/rtl/ with its .diff against the vendored original, which stays unchanged;
this list gets one line per copy.

""" % COMMIT
    o = o.rstrip("\n").split("\n")
    o += block("Daniel Wallner's T80 licence (peripheral/CPU/tv80.sv, tv80a.sv, tv80_alu.sv, tv80_mcode.sv, tv80_reg.sv)",
               ["Copyright (c) 2001-2002 Daniel Wallner (jesus@opencores.org)", ""] + t80)
    o += block("Arnim Laeuger's licence (peripheral/VIDEO/VDP18/vdp18_*.sv)", ["Copyright (c) 2006, Arnim Laeuger (arnim.laeuger@gmx.net)", ""] + lae)
    o += block("IKAOPLL (peripheral/SOUND/ikaopll/LICENSE)", ika)
    o += block("JT8255 (peripheral/jt8255.v): the file gives the MIT licence by name and by link; the standard text follows, added by us",
               jt8255 + ["", "MIT License", "", "Copyright (c) Jose Tejada Gomez", "",
                         "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated",
                         "documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the",
                         "rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit",
                         "persons to whom the Software is furnished to do so, subject to the following conditions:", "",
                         "The above copyright notice and this permission notice shall be included in all copies or substantial portions of the",
                         "Software.", "",
                         "THE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE",
                         "WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR",
                         "COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR",
                         "OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE."])
    o += block("JT49 (peripheral/SOUND/jt49/hdl/jt49.v header; the full GPL-3.0 is in jt49/LICENSE and msx_mister/LICENSE)", jt49)
    o += block("C-BIOS 0.34 (app/data/CBIOS-LICENSE: doc/cbios.txt of https://github.com/cbios/cbios, tag v0.34, commit "
               "dc19880fe699ba3047a5ce55e1909c263e7766dc; MSX_MiSTer ships the ROMs without a licence file)", cb)
    o += ["", "The ESE terms are in ESE-NOTICE."]
    return "\n".join(o) + "\n"


def main():
    want = {"NOTICE": notice(), "ESE-NOTICE": ese()}
    bad = 0
    for n, text in want.items():
        p = os.path.join(DATA, n)
        if "--check" in sys.argv:
            have = open(p, encoding="utf-8").read() if os.path.exists(p) else None
            if have != text:
                print("make_notice: %s is not what the vendored files give" % n); bad += 1
        else:
            with open(p, "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
    if bad:
        sys.exit(1)
    print("make_notice: %s" % ("ok" if "--check" in sys.argv else "written"))


if __name__ == "__main__":
    main()
