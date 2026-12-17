# Licensing of MSX

This repository is licensed under the GNU General Public License version 3 ([LICENSE](LICENSE)), as TRX64U MultiCore and
[trx64-mc/core-example](https://github.com/trx64-mc/core-example) are.

Files copied from elsewhere keep their own notices:

| Files | Licence |
|---|---|
| `blocks/gideon/` | Gideon Zweijtzer's 1541ultimate: GPL-3.0 |
| `blocks/host/hdmi_enc/`, `blocks/icepi/` | hdl-util/hdmi: MIT or Apache-2.0 (the licence files beside them) |
| the other files of `blocks/`, `ci/`, `tools/`, `tests/` | TRX64U MultiCore and [trx64-mc/core-example](https://github.com/trx64-mc/core-example): GPL-3.0 |
| `cores/msx/` | GPL-3.0 unless a file says otherwise |

The MSX core is a combination under the GNU General Public License version 3. Its vendored parts keep their own terms
(`cores/msx/app/data/NOTICE` has the full texts, `PROVENANCE.md` the table):

| Files | Terms |
|---|---|
| the Floppy controller `TC8566AF/` and `modem/` files of `cores/msx/vendor/msx_mister/rtl/peripheral/FDC/` | GPL-3.0-only |
| `rtl/peripheral/tape.sv` | GPL-2.0-or-later (combines under GPL-3.0) |
| the 17 ESE files (`rtl/peripheral/VIDEO/VDP/` 14 files, `megaram.sv`, `scc_wave.sv`, `rtc.sv`) | **No sale and no commercial use without the copyright holder's written permission**, and the notice with every binary: `cores/msx/app/data/ESE-NOTICE`. A `.cor` of this core holds them: it may not be sold or used commercially without that permission. |
| `peripheral/CPU/tv80*.sv` | Daniel Wallner's T80 licence: the notice must be reproduced with every synthesized (bitstream) redistribution: `NOTICE` |
| `peripheral/VIDEO/VDP18/` | Arnim Laeuger's licence (same clause): `NOTICE` |
| `peripheral/SOUND/ikaopll/` | BSD-2-Clause (Raki) |
| `peripheral/jt8255.v` | MIT (Jose Tejada Gomez) |
| the C-BIOS ROMs | BSD-2-clause style, `cores/msx/app/data/CBIOS-LICENSE` |
| `tools/CreateCRC/vampier.db` | no licence found; removed on the author's request |
| `vdp_access_slots.sv`, `ps2mouse.sv` | no header; **open**, see `NOTICE` (openMSX's GPL text is version 2) |

The ESE terms and the GPL are not reconciled by this file: the combination is distributed on the ESE holders' terms as a non-commercial release.
This is a statement of what the headers say, not legal advice.

A `.cor` holds a bitstream made with AMD Vivado from these sources and an app linked from the SDK of TRX64U MultiCore.
