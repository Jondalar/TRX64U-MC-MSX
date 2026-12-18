# The OOC measurement variants of msx_top (docs/specs/msx-architecture.md 6.2, WP4's OOC half). Read by cores/msx/build.tcl (Tcl) and by sim/lint.sh (one line per variant).
# Everything under cores/msx/ outside app/, sim/, logo/ is a key field (ci/keys.py): a change here moves the bitstream key, so the builder runs it (review S3).
# The main flow (the published bitstream) does not read this file: it builds the `rtl` list of core.toml as it stands. build.tcl runs these variants only when its `msx_measure` is 1 (a lever question, one run).
#
#   variant <name> {<verilog defines>} {<`rtl` entries of core.toml left out>} {<files of cores/msx added>} [{<XDC files of cores/msx>}]
#
# The optional fifth field (the lever run, docs/specs/msx-architecture.md 6.5.2): XDC files that build.tcl reads with read_xdc before synth_design of that variant.
# measure/lever/*.sv would be a patched copy of a patched file (with a .diff to the vendored original, checked by app/tests/test_vendor.cc S1.7 like rtl/patched/); there is none since msx_tcface
# replaced the TC8566AF chain (the lever N4 TC + N5 variant msx2_nl is retired). Nothing under measure/ is in the `rtl` list of core.toml (sim/lint.sh checks it): none of it
# reaches the published bitstream.
#
# Defines (rtl/msx_package.sv, a patched copy: its .diff carries them): MSX_V_OPLL1 N_OPLL = 1, MSX_V_NO_TC N_TC8566AF = 0, MSX_V_SCC1 N_SCC = 1.
# An added file replaces the module of the same name that the entry left out (rtl/stub/msx1/ and rtl/stub/msx2/ are the idle versions of the devices outside a bitstream's
# set, in the `rtl` list of the bitstream that needs them). Glue that a removed device leaves in `devices` and `msx` stays (it is not subtracted by hand).
# The base of every variant is the `rtl` list of core.toml as built: MSX1 (core msx; WP-M1). The measuring is off for turns (build.tcl `msx_measure`).
proc variant {name defs drop add {xdc {}}} { lappend ::msx_variants [list $name $defs $drop $add $xdc] }
set ::msx_variants {}

# (a) MSX2/2+ as core msx2 builds it (WP-F2): both faces, one OPLL; the V99xx, RTC, S1985, Matsushita, Kanji12, rensha, mapper RAM and the TC8566AF in, the TMS99xx out
# (its idle stub in). This is the list `cores/msx2/` is generated from (WP-V) and the second list of sim/lint.sh.
variant msx2 {MSX_V_OPLL1} {
  rtl/stub/msx1/dev_kanji12.sv
  rtl/stub/msx1/dev_matsushita.sv
  rtl/stub/msx1/dev_msx2_ram.sv
  rtl/stub/msx1/dev_rensha_turbo.sv
  rtl/stub/msx1/dev_rtc.sv
  rtl/stub/msx1/dev_s1985.sv
  rtl/stub/msx1/dev_v99.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_col_pack-p.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_pack-p.sv
  rtl/patched/tms.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_addr_mux.sv
  rtl/patched/vdp18_clk_gen.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_col_mux.sv
  rtl/patched/vdp18_core.sv
  rtl/patched/vdp18_cpuio.sv
  rtl/patched/vdp18_ctrl.sv
  rtl/patched/vdp18_hor_vert.sv
  rtl/patched/vdp18_pattern.sv
  rtl/patched/vdp18_sprite.sv
} {
  rtl/patched/v99.sv
  rtl/patched/dev_rtc.sv
  rtl/patched/s1985.sv
  rtl/patched/matsushita.sv
  rtl/patched/kanji12.sv
  rtl/patched/rensha_turbo.sv
  rtl/patched/dev_msx2_ram.sv
  rtl/patched/vdp.sv
  rtl/patched/vdp_access_slots.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_colordec.sv
  rtl/patched/vdp_command.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_graphic123m.sv
  rtl/patched/vdp_graphic4567.sv
  rtl/patched/vdp_hvcounter.sv
  rtl/patched/vdp_interrupt.sv
  rtl/patched/vdp_ntsc_pal.sv
  rtl/patched/vdp_ram.sv
  rtl/patched/vdp_register.sv
  rtl/patched/vdp_sprite.sv
  rtl/patched/vdp_ssg.sv
  rtl/patched/vdp_text12.sv
  rtl/patched/rtc.sv
  rtl/own/msx_tcface.sv
  rtl/stub/msx2/dev_tms.sv
}
