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
# files (yrw801.rom 2 MiB, mfrsd.ROM) are never asked for. Change this tuple and regenerate lib/machines.inc; nothing else holds the list.
FIRMWARE_OUT = ("MEGA_FLASH_ROM", "YAMANOOTO", "MOONSOUND", "MSX_MIDI")
