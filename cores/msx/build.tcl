# SPDX-License-Identifier: GPL-3.0-or-later
# The MSX core's own Vivado flow (docs/specs/msx-architecture.md 2.5; tools/build_core.sh takes cores/<id>/build.tcl before tools/build_core.tcl).
# Vivado runs in the stage's host/ (so ../cores/msx/ is this folder), with the same environment as tools/build_core.tcl: TRX_CORE, TRX_BUILD,
# TRX_RTL (the core's `rtl` list), TRX_DEFS, TRX_STOP.
#
#  0. `msx_measure` (below) is 0 for the turns of milestone 1: the flat design (host + layer2_msx with msx_top inside it) is the only thing built, plus the
#     post-route hierarchical utilization of it (item 4, first part) in utilization.rpt. A lever question sets it to 1 for one run: items 1 and 4 then run as
#     they did before the flat design held the machine. Without cores/<id>/measure/variants.tcl (core msx2 has none) it is 0 whatever it says.
#  1. (msx_measure 1) Before the flat flow, msx_top (rtl/msx_top.sv, the MSX machine) is synthesized out of context, alone, in its own in-memory project: its
#     per-module utilization goes to vivado.log as `=== OOC msx_top ...` lines and to $bdir/utilization_ooc_msx_top.rpt. The files are read one by one in the
#     order of `rtl`, as tools/build_core.tcl reads them (the interfaces and typedefs of package.sv sit in the compilation unit). If that fails, the same files
#     are read once more with one read_verilog command, and both outcomes are printed: which of the two reads works says whether the compilation unit is the
#     problem. If both fail, 23 parts of the machine are then each elaborated alone (`=== PROBE <module>` lines), so one run names every part Vivado refuses.
#     Then the variants of measure/variants.tcl (docs/specs/msx-architecture.md 6.2): the same OOC synthesis with defines, with entries of `rtl` left out and
#     files added. Each prints `=== VARIANT <name>: LUT .. FF .. RAMB36 .. RAMB18 .. DSP ..` and its per-module tables, and all go into utilization.rpt. A variant
#     that fails makes the run red at the end (after the flat flow, so the bitstream log is there); the others still run.
#  2. Then tools/build_core.tcl, unchanged, sourced at global level (it sets `bdir`, `stop` as globals that impl_pass reads, and `return`s at TRX_STOP synth).
#  3. After it, the OOC table is appended to $bdir/utilization.rpt (which the entry bit-<id>-<key> publishes), and an OOC failure makes the run red.
#     The lever run (docs/specs/msx-architecture.md 6.5.2): variants may name XDC files (5th field of variants.tcl, read before synth_design) and patched copies
#     under measure/lever/ (never in the `rtl` list: nothing of measure/ is in the bitstream).
#  4. After the flat flow, with its numbers taken: the post-route `report_utilization -hierarchical -hierarchical_depth 4` (always). With msx_measure 1 also the host
#     switches (6.5.2): the flat flow's own file tools/build_core.tcl is sourced again, four times, with TRX_STOP=synth, another TRX_BUILD and TRX_FEATURES changed (no
#     JTAG debug master; NO_NET; both; NO_C64VIDEO, option F: the host without the C64 video path) and the pass's defines appended to the core's own (core.toml `defs`):
#     the host top with the machine in it, synthesized only. Core.toml is not touched: the published bitstream is the one of the flat flow above.
#     The synthesis summaries and hierarchical reports of those and of the base are appended to utilization.rpt, a `=== HOSTSWITCH` line each.
# Nothing here changes what the flat flow builds, so the bitstream is the example's picture path as before; this file is not a key field of
# ci/keys.py but it is part of cores/msx/ outside app/, sim/, logo/, so a change here moves the key.
set msx_part  xc7a50tfgg484-1
set msx_id    $::env(TRX_CORE)
set msx_bdir  $::env(TRX_BUILD)
set msx_cdir  ../cores/$msx_id
file mkdir $msx_bdir
# 1 only for a lever question, for one run (item 0)
set msx_measure 0
if {![file exists $msx_cdir/measure/variants.tcl]} { set msx_measure 0 }

# the files of msx_top: the `rtl` list without the layer2's own files: the plain-Verilog files straight under rtl/ (rtl/msx_regs.v ...) and rtl/msx_avl.sv (instantiated in layer2_msx)
set msx_rel {}
if {[info exists ::env(TRX_RTL)]} {
  foreach f $::env(TRX_RTL) {
    if {[regexp {^rtl/([^/]+\.v|msx_avl\.sv)$} $f]} continue
    lappend msx_rel $f
  }
}
set msx_files {}
foreach f $msx_rel { lappend msx_files $msx_cdir/$f }

proc msx_read {files} {
  foreach f $files {
    if {[string match *.sv $f]} { read_verilog -sv $f } else { read_verilog $f }
  }
}

# the five numbers of a utilization report, on one line
proc msx_numbers {rpt} {
  set out {}
  foreach {label re} {LUT {\| Slice LUTs\*? +\| +([0-9]+)} FF {\| Slice Registers +\| +([0-9]+)} RAMB36 {\| +RAMB36/FIFO\*? +\| +([0-9]+)}
                      RAMB18 {\| +RAMB18 +\| +([0-9]+)} DSP {\| DSPs +\| +([0-9]+)} BRAMtiles {\| Block RAM Tile +\| +([0-9.]+)}} {
    if {[regexp $re $rpt -> v]} { lappend out "$label $v" } else { lappend out "$label ?" }
  }
  return [join $out " "]
}

# one OOC synthesis of msx_top; returns {ok text}: the utilization text, or the error message
proc msx_ooc {tag mode files {defs {}} {xdcs {}}} {
  set rc [catch {
    create_project -in_memory -part $::msx_part
    set_property target_language Verilog [current_project]
    if {$mode eq "one_command"} {
      read_verilog -sv $files
    } else {
      msx_read $files
    }
    foreach x $xdcs { puts "=== XDC for $tag: $x"; read_xdc $x }
    if {[llength $defs]} {
      synth_design -mode out_of_context -top msx_top -part $::msx_part -verilog_define $defs
    } else {
      synth_design -mode out_of_context -top msx_top -part $::msx_part
    }
    set sum [report_utilization -return_string]
    set txt "=== VARIANT $tag: [msx_numbers $sum] (defines: $defs)\n"
    append txt "=== OOC msx_top ($tag): summary ===\n"
    append txt $sum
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
set msx_variant_text ""
set msx_variant_failed {}
if {$msx_measure} {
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
  foreach t {memory_upload nvram nvram_hps blockDevMux ddram system_memory keyboard tape TV80a msx_cpu dev_v99 dev_tms dev_FDC dev_WD2793 dev_TC8566AF dev_opll dev_scc dev_psg mappers msx_slots devices msx msx_system} {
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

# the variants of measure/variants.tcl
if {$msx_ooc_failed} {
  puts "=== VARIANTS: skipped, the full msx_top did not synthesize"
} else {
  source $msx_cdir/measure/variants.tcl
  foreach v $msx_variants {
    lassign $v vname vdefs vdrop vadd vxdc
    set vf {}
    foreach f $msx_rel {
      if {[lsearch -exact $vdrop $f] >= 0} continue
      lappend vf $msx_cdir/$f
    }
    foreach f $vdrop { if {[lsearch -exact $msx_rel $f] < 0} { puts "=== VARIANT $vname: `rtl` has no entry $f" ; lappend msx_variant_failed "$vname: $f not in rtl" } }
    foreach f $vadd { lappend vf $msx_cdir/$f }
    set vx {}
    foreach f $vxdc { lappend vx $msx_cdir/$f }
    puts "=== VARIANT $vname: [llength $vf] files, defines {$vdefs}, left out [llength $vdrop], added [llength $vadd], xdc [llength $vxdc]"
    foreach {ok res} [msx_ooc $vname one_by_one $vf $vdefs $vx] {}
    if {$ok} {
      puts $res
      append msx_variant_text "\n\n$res"
      set fh [open $msx_bdir/utilization_ooc_$vname.rpt w]; puts $fh $res; close $fh
    } else {
      puts "=== VARIANT $vname FAILED: $res"
      lappend msx_variant_failed "$vname: $res"
    }
  }
  # the table of all of them, from the lines above
  set tab "=== VARIANT TABLE (msx_top out of context, Slice LUTs* = Vivado's combined count)\n"
  foreach line [split "$msx_ooc_text\n$msx_variant_text" "\n"] {
    if {[string match "=== VARIANT *: LUT *" $line]} { append tab "$line\n" }
  }
  puts $tab
  append msx_variant_text "\n\n$tab"
}
}

# the flat flow, unchanged
set msx_flat_rc [catch {source ../tools/build_core.tcl} msx_flat_msg msx_flat_opts]

# the host switches (item 4 of the header): the flat flow's post-route hierarchy first, then four more synthesis-only passes of the same host top
set msx_host_text ""
set msx_host_failed {}
proc msx_synth_numbers {rptfile} {
  if {![file exists $rptfile]} { return "no report" }
  set fh [open $rptfile r]; set t [read $fh]; close $fh
  return [msx_numbers $t]
}
if {$msx_flat_rc == 0 && [file exists $msx_bdir/utilization.rpt]} {
  catch {
    set h [report_utilization -hierarchical -hierarchical_depth 4 -return_string]
    append msx_host_text "\n\n=== FLAT post-route hierarchical (depth 4), features [expr {[info exists ::env(TRX_FEATURES)] ? $::env(TRX_FEATURES) : {}}] defs [expr {[info exists ::env(TRX_DEFS)] ? $::env(TRX_DEFS) : {}}]\n$h"
  }
  if {$msx_measure} {
    set base_syn [msx_synth_numbers $msx_bdir/utilization_synth.rpt]
    puts "=== HOSTSWITCH base (as published, synthesis): $base_syn"
    append msx_host_text "\n=== HOSTSWITCH base (as published, synthesis): $base_syn\n"
    if {[file exists $msx_bdir/utilization_hier_synth.rpt]} {
      set fh [open $msx_bdir/utilization_hier_synth.rpt r]; append msx_host_text "=== HOSTSWITCH base: hierarchical (synthesis, depth 8)\n[read $fh]\n"; close $fh
    }
    foreach k {STOP FEATURES DEFS BUILD} { set msx_env_saved($k) [expr {[info exists ::env(TRX_$k)] ? $::env(TRX_$k) : {}}] }
    foreach {hname hfeat hdefs} {nojtag none {} nonet jtag NO_NET nojtag_nonet none NO_NET novideo jtag NO_C64VIDEO} {
      catch {close_design}; catch {close_project}
      set ::env(TRX_STOP) synth
      set ::env(TRX_FEATURES) $hfeat
      set ::env(TRX_DEFS) [concat $msx_env_saved(DEFS) $hdefs]
      set ::env(TRX_BUILD) build_msx_hostsw_$hname
      puts "=== HOSTSWITCH $hname: features {$hfeat} defs {$hdefs}: host top synthesis only"
      set hrc [catch {source ../tools/build_core.tcl} hmsg]
      if {$hrc == 0 || $hrc == 2} {
        set nums [msx_synth_numbers build_msx_hostsw_$hname/utilization_synth.rpt]
        puts "=== HOSTSWITCH $hname (synthesis): $nums"
        append msx_host_text "\n=== HOSTSWITCH $hname (features {$hfeat} defs {$hdefs}; synthesis): $nums\n"
        if {[file exists build_msx_hostsw_$hname/utilization_hier_synth.rpt]} {
          set fh [open build_msx_hostsw_$hname/utilization_hier_synth.rpt r]; append msx_host_text "=== HOSTSWITCH $hname: hierarchical (synthesis, depth 8)\n[read $fh]\n"; close $fh
        }
      } else {
        puts "=== HOSTSWITCH $hname FAILED: $hmsg"
        lappend msx_host_failed "$hname: $hmsg"
      }
    }
    foreach k {STOP FEATURES DEFS BUILD} { set ::env(TRX_$k) $msx_env_saved($k) }
    catch {close_design}; catch {close_project}
  }
}

# the OOC table into the report the entry publishes
if {$msx_ooc_text ne "" && [file exists $msx_bdir/utilization.rpt]} {
  set fh [open $msx_bdir/utilization.rpt a]
  puts $fh "\n\n########## msx_top out of context (cores/msx/build.tcl) ##########\n"
  puts $fh $msx_ooc_text
  puts $fh $msx_variant_text
  close $fh
}
if {$msx_host_text ne "" && [file exists $msx_bdir/utilization.rpt]} {
  set fh [open $msx_bdir/utilization.rpt a]
  puts $fh "\n\n########## host switches (cores/msx/build.tcl) ##########"
  puts $fh $msx_host_text
  close $fh
}
if {$msx_flat_rc != 0} { return -options $msx_flat_opts $msx_flat_msg }
if {[llength $msx_host_failed]} { puts "=== HOSTSWITCH: passes failed (measurement only, the run stays green): [join $msx_host_failed { | }]" }
if {[llength $msx_variant_failed]} { error "cores/msx/build.tcl: variants did not synthesize: [join $msx_variant_failed { | }]" }
if {$msx_ooc_failed} { error "cores/msx/build.tcl: msx_top did not synthesize out of context: [join $msx_ooc_errors { | }]" }
