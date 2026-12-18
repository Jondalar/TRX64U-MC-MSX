# SPDX-License-Identifier: GPL-3.0-or-later
# The MSX core's own Vivado flow (docs/specs/msx-architecture.md 2.5; tools/build_core.sh takes cores/<id>/build.tcl before tools/build_core.tcl).
# Vivado runs in the stage's host/ (so ../cores/msx/ is this folder), with the same environment as tools/build_core.tcl: TRX_CORE, TRX_BUILD,
# TRX_RTL (the core's `rtl` list), TRX_DEFS, TRX_STOP.
#
#  1. Before the flat flow, msx_top (rtl/msx_top.sv, the MSX machine) is synthesized out of context, alone, in its own in-memory project: its
#     per-module utilization goes to vivado.log as `=== OOC msx_top ...` lines and to $bdir/utilization_ooc_msx_top.rpt. The flat design (host + layer2_msx) does
#     not instantiate msx_top yet (WP3a), so it is the only place Vivado elaborates the MSX tree and the only place its numbers come from.
#     The files are read one by one in the order of `rtl`, as tools/build_core.tcl reads them (the interfaces and typedefs of package.sv sit in the
#     compilation unit). If that fails, the same files are read once more with one read_verilog command, and both outcomes are printed: which of
#     the two reads works says whether the compilation unit is the problem. If both fail, 22 parts of the machine are then each elaborated alone
#     (`=== PROBE <module>` lines), so one run names every part Vivado refuses, not only the first.
#  2. Then tools/build_core.tcl, unchanged, sourced at global level (it sets `bdir`, `stop` as globals that impl_pass reads, and `return`s at TRX_STOP synth).
#  3. After it, the OOC table is appended to $bdir/utilization.rpt (which the entry bit-<id>-<key> publishes), and an OOC failure makes the run red.
# Nothing here changes what the flat flow builds, so the bitstream is the example's picture path as before; this file is not a key field of
# ci/keys.py but it is part of cores/msx/ outside app/, sim/, logo/, so a change here moves the key.
set msx_part  xc7a50tfgg484-1
set msx_id    $::env(TRX_CORE)
set msx_bdir  $::env(TRX_BUILD)
set msx_cdir  ../cores/$msx_id
file mkdir $msx_bdir

# the files of msx_top: the `rtl` list without the layer2's own plain-Verilog files (rtl/msx_regs.v ...)
set msx_files {}
if {[info exists ::env(TRX_RTL)]} {
  foreach f $::env(TRX_RTL) {
    if {[regexp {^rtl/[^/]+\.v$} $f]} continue
    lappend msx_files $msx_cdir/$f
  }
}

proc msx_read {files} {
  foreach f $files {
    if {[string match *.sv $f]} { read_verilog -sv $f } else { read_verilog $f }
  }
}

# one OOC synthesis of msx_top; returns {ok text}: the utilization text, or the error message
proc msx_ooc {tag mode files} {
  set rc [catch {
    create_project -in_memory -part $::msx_part
    set_property target_language Verilog [current_project]
    if {$mode eq "one_command"} {
      read_verilog -sv $files
    } else {
      msx_read $files
    }
    synth_design -mode out_of_context -top msx_top -part $::msx_part
    set txt "=== OOC msx_top ($tag): summary ===\n"
    append txt [report_utilization -return_string]
    append txt "\n=== OOC msx_top ($tag): hierarchical ===\n"
    append txt [report_utilization -hierarchical -hierarchical_depth 10 -return_string]
  } res]
  catch {close_project}
  return [list [expr {!$rc}] $res]
}

# elaboration only (synth_design -rtl) of one module as top: when msx_top fails, which of its parts Vivado refuses
proc msx_probe {top files} {
  set rc [catch {
    create_project -in_memory -part $::msx_part
    set_property target_language Verilog [current_project]
    msx_read $files
    synth_design -rtl -top $top -part $::msx_part
  } res]
  catch {close_project}
  puts "=== PROBE $top (elaboration only): [expr {$rc ? {FAILED} : {ok}}]"
}

set msx_ooc_text ""
set msx_ooc_failed 0
set msx_ooc_errors {}
puts "=== OOC msx_top: [llength $msx_files] files, one read_verilog per file, in `rtl` order"
foreach {ok res} [msx_ooc full one_by_one $msx_files] {}
if {!$ok} {
  puts "=== OOC msx_top FAILED (one read_verilog per file): $res"
  lappend msx_ooc_errors "one by one: $res"
  puts "=== OOC msx_top: again with all files in one read_verilog command"
  foreach {ok res} [msx_ooc full_one_command one_command $msx_files] {}
  if {!$ok} {
    puts "=== OOC msx_top FAILED (one read_verilog command): $res"
    lappend msx_ooc_errors "one command: $res"
  } else {
    puts "=== OOC msx_top: only the one-command read works: the compilation unit across files is the problem"
  }
}
if {!$ok} {
  foreach t {memory_upload nvram nvram_hps blockDevMux ddram system_memory keyboard tape tv80a msx_cpu dev_v99 dev_tms dev_FDC dev_WD2793 dev_TC8566AF dev_opll dev_scc dev_psg mappers msx_slots devices msx msx_system} {
    msx_probe $t $msx_files
  }
}
if {$ok} {
  set msx_ooc_text $res
  puts $res
  set fh [open $msx_bdir/utilization_ooc_msx_top.rpt w]; puts $fh $res; close $fh
  puts "=== OOC msx_top: synthesized out of context"
} else {
  set msx_ooc_failed 1
}

# the flat flow, unchanged
set msx_flat_rc [catch {source ../tools/build_core.tcl} msx_flat_msg msx_flat_opts]

# the OOC table into the report the entry publishes
if {$msx_ooc_text ne "" && [file exists $msx_bdir/utilization.rpt]} {
  set fh [open $msx_bdir/utilization.rpt a]
  puts $fh "\n\n########## msx_top out of context (cores/msx/build.tcl) ##########\n"
  puts $fh $msx_ooc_text
  close $fh
}
if {$msx_flat_rc != 0} { return -options $msx_flat_opts $msx_flat_msg }
if {$msx_ooc_failed} { error "cores/msx/build.tcl: msx_top did not synthesize out of context: [join $msx_ooc_errors { | }]" }
