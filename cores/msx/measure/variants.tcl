# The OOC measurement variants of msx_top (docs/specs/msx-architecture.md 6.2, WP4's OOC half). Read by cores/msx/build.tcl (Tcl) and by sim/lint.sh (one line per variant).
# Everything under cores/msx/ outside app/, sim/, logo/ is a key field (ci/keys.py): a change here moves the bitstream key, so the builder runs it (review S3).
# The main flow (the published bitstream) does not read this file: it builds the `rtl` list of core.toml as it stands.
#
#   variant <name> {<verilog defines>} {<`rtl` entries of core.toml left out>} {<files of cores/msx added>}
#
# Defines (rtl/msx_package.sv, a patched copy: its .diff carries them): MSX_V_OPLL1 N_OPLL = 1, MSX_V_NO_TC N_TC8566AF = 0.
# An added file replaces the module of the same name that the entry left out; measure/stub/*.sv are idle versions of the vendored devices, with the ports and the
# not-enabled output values of the original. Glue that a removed device leaves in `devices` and `msx` stays (it is not subtracted by hand).
# `full` (everything as built, N_OPLL = 2) is not here: build.tcl measures it first, as the reference.
proc variant {name defs drop add} { lappend ::msx_variants [list $name $defs $drop $add] }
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
