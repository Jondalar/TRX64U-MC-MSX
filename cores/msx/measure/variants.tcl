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
# The host's: NO_NET (blocks/host/top.v; nothing of the core reads it) and NO_JTAG_DBG (tools/build_core.tcl sets it for a `features` without jtag; rtl/msx_jrd.v).
# An added file replaces the module of the same name that the entry left out (rtl/stub/msx1/ and rtl/stub/msx2/ are the idle versions of the devices outside a bitstream's
# set, in the `rtl` list of the bitstream that needs them). Glue that a removed device leaves in `devices` and `msx` stays (it is not subtracted by hand).
# The base of every variant is the `rtl` list of core.toml as built: MSX1 (core msx; WP-M1). The measuring is off for turns (build.tcl `msx_measure`).
proc variant {name defs drop add {xdc {}}} { lappend ::msx_variants [list $name $defs $drop $add $xdc] }
set ::msx_variants {}

# (a) MSX2/2+ as core msx2 builds it (WP-F2): both faces, one OPLL; the V99xx, RTC, S1985, Matsushita, Kanji12, rensha, mapper RAM and the TC8566AF in, the TMS99xx out
# (its idle stub in). This is the list `cores/msx2/` is generated from (WP-V) and the second list of sim/lint.sh. Its defines are core msx2's: `defs` (MSX_V_OPLL1, NO_NET:
# L3) and NO_JTAG_DBG of its `features = "none"` (N6; both decided 2026-12-19, docs/specs/msx-architecture.md 8).
variant msx2 {MSX_V_OPLL1 NO_NET NO_JTAG_DBG} {
  rtl/stub/msx1/dev_kanji12.sv
  rtl/stub/msx1/dev_matsushita.sv
  rtl/stub/msx1/dev_msx2_ram.sv
  rtl/stub/msx1/dev_rensha_turbo.sv
  rtl/stub/msx1/dev_rtc.sv
  rtl/stub/msx1/dev_s1985.sv
  rtl/stub/msx1/dev_v99.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_col_pack-p.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_pack-p.sv
  vendor/msx_mister/rtl/msx/devices/tms.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_addr_mux.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_clk_gen.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_col_mux.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_core.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_cpuio.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_ctrl.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_hor_vert.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_pattern.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP18/vdp18_sprite.sv
} {
  vendor/msx_mister/rtl/msx/devices/v99.sv
  vendor/msx_mister/rtl/msx/devices/rtc.sv
  vendor/msx_mister/rtl/msx/devices/s1985.sv
  vendor/msx_mister/rtl/msx/devices/matsushita.sv
  vendor/msx_mister/rtl/msx/devices/kanji12.sv
  vendor/msx_mister/rtl/msx/devices/rensha_turbo.sv
  rtl/patched/dev_msx2_ram.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_access_slots.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_colordec.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_command.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_graphic123m.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_graphic4567.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_hvcounter.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_interrupt.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_ntsc_pal.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_ram.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_register.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_sprite.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_ssg.sv
  vendor/msx_mister/rtl/peripheral/VIDEO/VDP/vdp_text12.sv
  vendor/msx_mister/rtl/peripheral/rtc.sv
  rtl/own/msx_tcface.sv
  rtl/stub/msx2/dev_tms.sv
}
