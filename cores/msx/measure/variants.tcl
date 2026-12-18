# The OOC measurement variants of msx_top (docs/specs/msx-architecture.md 6.2, WP4's OOC half). Read by cores/msx/build.tcl (Tcl) and by sim/lint.sh (one line per variant).
# Everything under cores/msx/ outside app/, sim/, logo/ is a key field (ci/keys.py): a change here moves the bitstream key, so the builder runs it (review S3).
# The main flow (the published bitstream) does not read this file: it builds the `rtl` list of core.toml as it stands.
#
#   variant <name> {<verilog defines>} {<`rtl` entries of core.toml left out>} {<files of cores/msx added>} [{<XDC files of cores/msx>}]
#
# The optional fifth field (the lever run, docs/specs/msx-architecture.md 6.5.2): XDC files that build.tcl reads with read_xdc before synth_design of that variant.
# measure/lever/*.sv is a patched copy of a patched file (with a .diff to the vendored original, checked by app/tests/test_vendor.cc S1.7 like rtl/patched/)
# for the lever N4 TC + N5 (tc8566af.sv); it replaces the entry it leaves out. Nothing under measure/ is in the `rtl` list of core.toml (sim/lint.sh checks it): none of it
# reaches the published bitstream.
#
# Defines (rtl/msx_package.sv, a patched copy: its .diff carries them): MSX_V_OPLL1 N_OPLL = 1, MSX_V_NO_TC N_TC8566AF = 0, MSX_V_SCC1 N_SCC = 1.
# An added file replaces the module of the same name that the entry left out; measure/stub/*.sv are idle versions of the vendored devices, with the ports and the
# not-enabled output values of the original. Glue that a removed device leaves in `devices` and `msx` stays (it is not subtracted by hand).
# `full` (everything as built, N_OPLL = 2) is not here: build.tcl measures it first, as the reference.
proc variant {name defs drop add {xdc {}}} { lappend ::msx_variants [list $name $defs $drop $add $xdc] }
set ::msx_variants {}

# (a) MSX1: TMS99xx, no V99xx, no RTC, no S1985, no Matsushita (and the CIEL turbo in its file), no Kanji12, no rensha, no MSX2 mapper RAM device; WD2793, no TC8566AF
variant msx1 {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/v99.sv
  vendor/msx_mister/rtl/msx/devices/rtc.sv
  vendor/msx_mister/rtl/msx/devices/s1985.sv
  vendor/msx_mister/rtl/msx/devices/matsushita.sv
  vendor/msx_mister/rtl/msx/devices/kanji12.sv
  vendor/msx_mister/rtl/msx/devices/rensha_turbo.sv
  rtl/patched/dev_msx2_ram.sv
} {
  measure/stub/dev_v99.sv
  measure/stub/dev_rtc.sv
  measure/stub/dev_s1985.sv
  measure/stub/dev_matsushita.sv
  measure/stub/dev_kanji12.sv
  measure/stub/dev_rensha_turbo.sv
  measure/stub/dev_msx2_ram.sv
}

# (b) MSX2/2+ with a WD2793 (or no disk: the drive model stays in): no TMS99xx, no TC8566AF
variant msx2_wd {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
} {
  measure/stub/dev_tms.sv
}

# (c) MSX2/2+ with a TC8566AF: no TMS99xx, no WD2793
variant msx2_tc {MSX_V_OPLL1} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/msx/devices/wd2793.sv
} {
  measure/stub/dev_tms.sv
  measure/stub/dev_WD2793.sv
}

# ---- the lever run (design 6.5.2). The no-loss levers N1 (fixed form), N2, N3 (rom_style attribute) and N4 WD are in the base now: rtl/patched/{tv80_reg,msx_cpu,fdc,IKAOPLL_op,jt49_exp}.sv|.v
# are in the `rtl` list, so `msx1`, `msx2_wd`, `msx2_tc` and `full` are the former `_nl` bases (the lever variants of that run, with the measured broken N1, are gone; their figures stay in the design's table).
# What is not in the base: N4 TC + N5 (the lever copy measure/lever/tc8566af.sv: MF forced to MFM, units 2 and 3 without a head-seek unit). It is WP-R4b's rule, not a patched copy of the build,
# so `msx2_tc_nl` and `full_nl` are the base with that lever: the figure the bases reach once R4's TC face answers an FM command with "no data" and has two units.
# L1 N_SCC = 1, L4 no cassette, L5 no flash, L6 no keyboard characters (keyboard stubbed: also the upper bound of R3), L7 no disk (WD2793 and drive model stubbed)

variant msx2_tc_nl {MSX_V_OPLL1} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/msx/devices/wd2793.sv
  rtl/patched/tc8566af.sv
} {
  measure/stub/dev_tms.sv
  measure/stub/dev_WD2793.sv
  measure/lever/tc8566af.sv
}

variant full_nl {} {
  rtl/patched/tc8566af.sv
} {
  measure/lever/tc8566af.sv
}

# the levers that lose something, on msx2_wd
variant msx2_wd_scc1 {MSX_V_OPLL1 MSX_V_NO_TC MSX_V_SCC1} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
} {
  measure/stub/dev_tms.sv
}

variant msx2_wd_notape {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/peripheral/tape.sv
} {
  measure/stub/dev_tms.sv
  measure/stub/tape.sv
}

variant msx2_wd_noflash {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/peripheral/flash.sv
} {
  measure/stub/dev_tms.sv
  measure/stub/flash.sv
}

variant msx2_wd_kbd {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/peripheral/keyboard.sv
} {
  measure/stub/dev_tms.sv
  measure/stub/keyboard.sv
}

variant msx2_wd_nodisk {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/msx/devices/wd2793.sv
  vendor/msx_mister/rtl/peripheral/FDD/fdd.sv
} {
  measure/stub/dev_tms.sv
  measure/stub/dev_WD2793.sv
  measure/stub/fdd.sv
}
