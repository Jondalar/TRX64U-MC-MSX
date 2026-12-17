# SPDX-License-Identifier: GPL-3.0-or-later
"""What is in and what is out of the MSX core's machine table and firmware pack. One place; mkmachines.py (the table), s5_oracle.py (the test oracle)
and nothing else read it. docs/specs/msx.md Q2 (machines, devices) and decision 1 (cartridge firmware)."""

# Q2: a machine that names one of these devices is out (turbo R: S1990; 1chipMSX / OCM: OCM_BOOT). The census gives exactly four.
MACHINES_OUT_BY_DEVICE = ("S1990", "OCM_BOOT")

# Q2: the device is left out of every in-scope machine (records of the device and of its IO ports); the machine runs without it.
# OPM and YM2148: the eight Yamahas with the SFG unit; CIEL_TURBO: the CIEL Expert-Turbo.
DEVICES_OUT = ("OPM", "YM2148", "CIEL_TURBO")

# DECISION 1 IS OPEN (Alex, asked 2026-12-17, answer pending): which firmware cartridges are in.
# Proposal as defaulted here: IN are the ROM / flash mappers, FDC (VY0010), SCC, SCC+, FM-PAC, Game Master 2, MegaSCC 1/2, MegaRAM ASCII-8/16;
# OUT are the names below (<fw name> of Extension/CART_FW_*.xml, the key of cart_device.json). An entry that is out gets no configuration in the
# firmware pack: its ID in the directory points at the empty one (createDev.py's own default for a name that is not built), and its ROM
# files (yrw801.rom 2 MiB, mfrsd.ROM) are never asked for.
# This tuple is NOT the only place that holds the list. The RTL behind all four entries is not vendored (mfrsd.sv, yamanooto.sv, opl4.sv, msx_midi.sv:
# vendor_msx_mister.py EXCLUDE list, design 1.2 "Out of scope (Q2)"), so putting an entry back gives a configuration whose mapper or device the bitstream
# lacks. MOONSOUND and MSX_MIDI are already decided out (msx.md section 6, Q2); only MEGA_FLASH_ROM and YAMANOOTO are decision 1 in fact. The 2 MiB firmware
# staging window (design 3.2) holds only with yrw801 and MFRSD out. Changing the tuple means: regenerate lib/machines.inc, the vendor EXCLUDE list, design
# 1.2 and 3.2, and the pinned IDs in app/tests/test_pack.cc (S5.6).
FIRMWARE_OUT = ("MEGA_FLASH_ROM", "YAMANOOTO", "MOONSOUND", "MSX_MIDI")
