# The OOC measurement variants of msx_top (docs/specs/msx-architecture.md 6.2, WP4's OOC half). Read by cores/msx/build.tcl (Tcl) and by sim/lint.sh (one line per variant).
# Everything under cores/msx/ outside app/, sim/, logo/ is a key field (ci/keys.py): a change here moves the bitstream key, so the builder runs it (review S3).
# The main flow (the published bitstream) does not read this file: it builds the `rtl` list of core.toml as it stands.
#
#   variant <name> {<verilog defines>} {<`rtl` entries of core.toml left out>} {<files of cores/msx added>} [{<XDC files of cores/msx>}]
#
# The optional fifth field (the lever run, docs/specs/msx-architecture.md 6.5.2): XDC files that build.tcl reads with read_xdc before synth_design of that variant.
# measure/lever/*.sv and *.v are patched copies of vendored files (each with a .diff to the vendored original, checked by app/tests/test_vendor.cc S1.7 like rtl/patched/)
# for the levers N1, N2, N4, N5 (tv80_reg.sv, msx_cpu.sv, fdc.sv, tc8566af.sv) and N3 as an rtl attribute (IKAOPLL_op.v, jt49_exp.v); they replace the entry they leave out. Nothing under measure/ is in the `rtl` list of core.toml (sim/lint.sh checks it): none of it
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

# ---- the lever run (design 6.5.2): each lever on its base, then the bases with every no-loss lever. `+tms` = tms.sv left out, measure/stub/dev_tms.sv added.
# N1 TV80_Reg as a RAM, N2 R800 out, N3 ROM_STYLE distributed (msx2_wd_rom: XDC, which Vivado applied or not; msx2_wd_rom_rtl and the four *_nl: the attribute in patched copies of IKAOPLL_op.v and jt49_exp.v), N4 MFM only (WD: fdc.sv; TC: tc8566af.sv), N5 two head-seek units (tc8566af.sv)
# L1 N_SCC = 1, L4 no cassette, L5 no flash, L6 no keyboard characters (keyboard stubbed: also the upper bound of R3), L7 no disk (WD2793 and drive model stubbed)

variant msx2_wd_reg {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/peripheral/CPU/tv80_reg.sv
} {
  measure/stub/dev_tms.sv
  measure/lever/tv80_reg.sv
}

variant msx2_wd_r800 {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/msx_cpu.sv
} {
  measure/stub/dev_tms.sv
  measure/lever/msx_cpu.sv
}

variant msx2_wd_rom {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
} {
  measure/stub/dev_tms.sv
} {
  measure/lever/rom_style.xdc
}

variant msx2_wd_rom_rtl {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/peripheral/SOUND/ikaopll/src/IKAOPLL_modules/IKAOPLL_op.v
  vendor/msx_mister/rtl/peripheral/SOUND/jt49/hdl/jt49_exp.v
} {
  measure/stub/dev_tms.sv
  measure/lever/IKAOPLL_op.v
  measure/lever/jt49_exp.v
}

variant msx2_wd_mfm {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/msx/devices/fdc.sv
} {
  measure/stub/dev_tms.sv
  measure/lever/fdc.sv
}

variant msx2_tc_tc2 {MSX_V_OPLL1} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/msx/devices/wd2793.sv
  rtl/patched/tc8566af.sv
} {
  measure/stub/dev_tms.sv
  measure/stub/dev_WD2793.sv
  measure/lever/tc8566af.sv
}

# the four bases with every no-loss lever that applies (N1-N5; N3 as the rtl attribute)
variant msx1_nl {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/v99.sv
  vendor/msx_mister/rtl/msx/devices/rtc.sv
  vendor/msx_mister/rtl/msx/devices/s1985.sv
  vendor/msx_mister/rtl/msx/devices/matsushita.sv
  vendor/msx_mister/rtl/msx/devices/kanji12.sv
  vendor/msx_mister/rtl/msx/devices/rensha_turbo.sv
  rtl/patched/dev_msx2_ram.sv
  vendor/msx_mister/rtl/peripheral/CPU/tv80_reg.sv
  vendor/msx_mister/rtl/msx_cpu.sv
  vendor/msx_mister/rtl/msx/devices/fdc.sv
  vendor/msx_mister/rtl/peripheral/SOUND/ikaopll/src/IKAOPLL_modules/IKAOPLL_op.v
  vendor/msx_mister/rtl/peripheral/SOUND/jt49/hdl/jt49_exp.v
} {
  measure/stub/dev_v99.sv
  measure/stub/dev_rtc.sv
  measure/stub/dev_s1985.sv
  measure/stub/dev_matsushita.sv
  measure/stub/dev_kanji12.sv
  measure/stub/dev_rensha_turbo.sv
  measure/stub/dev_msx2_ram.sv
  measure/lever/tv80_reg.sv
  measure/lever/msx_cpu.sv
  measure/lever/fdc.sv
  measure/lever/IKAOPLL_op.v
  measure/lever/jt49_exp.v
}

variant msx2_wd_nl {MSX_V_OPLL1 MSX_V_NO_TC} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/peripheral/CPU/tv80_reg.sv
  vendor/msx_mister/rtl/msx_cpu.sv
  vendor/msx_mister/rtl/msx/devices/fdc.sv
  vendor/msx_mister/rtl/peripheral/SOUND/ikaopll/src/IKAOPLL_modules/IKAOPLL_op.v
  vendor/msx_mister/rtl/peripheral/SOUND/jt49/hdl/jt49_exp.v
} {
  measure/stub/dev_tms.sv
  measure/lever/tv80_reg.sv
  measure/lever/msx_cpu.sv
  measure/lever/fdc.sv
  measure/lever/IKAOPLL_op.v
  measure/lever/jt49_exp.v
}

variant msx2_tc_nl {MSX_V_OPLL1} {
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/msx/devices/wd2793.sv
  rtl/patched/tc8566af.sv
  vendor/msx_mister/rtl/peripheral/CPU/tv80_reg.sv
  vendor/msx_mister/rtl/msx_cpu.sv
  vendor/msx_mister/rtl/peripheral/SOUND/ikaopll/src/IKAOPLL_modules/IKAOPLL_op.v
  vendor/msx_mister/rtl/peripheral/SOUND/jt49/hdl/jt49_exp.v
} {
  measure/stub/dev_tms.sv
  measure/stub/dev_WD2793.sv
  measure/lever/tc8566af.sv
  measure/lever/tv80_reg.sv
  measure/lever/msx_cpu.sv
  measure/lever/IKAOPLL_op.v
  measure/lever/jt49_exp.v
}

variant full_nl {} {
  vendor/msx_mister/rtl/peripheral/CPU/tv80_reg.sv
  vendor/msx_mister/rtl/msx_cpu.sv
  vendor/msx_mister/rtl/msx/devices/fdc.sv
  rtl/patched/tc8566af.sv
  vendor/msx_mister/rtl/peripheral/SOUND/ikaopll/src/IKAOPLL_modules/IKAOPLL_op.v
  vendor/msx_mister/rtl/peripheral/SOUND/jt49/hdl/jt49_exp.v
} {
  measure/lever/tv80_reg.sv
  measure/lever/msx_cpu.sv
  measure/lever/fdc.sv
  measure/lever/tc8566af.sv
  measure/lever/IKAOPLL_op.v
  measure/lever/jt49_exp.v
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
