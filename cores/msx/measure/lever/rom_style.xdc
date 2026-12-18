# Measurement lever N3 (docs/specs/msx-architecture.md 6.5.2), read by cores/msx/build.tcl before synth_design of the variants that name it (5th field of
# measure/variants.tcl). Never part of the bitstream: the flat flow reads no XDC from here.
# ROM_STYLE distributed for the case-statement ROMs of the IKAOPLL (IKAOPLL_logsinrom 32 x 46, IKAOPLL_exprom 32 x 48) and the lut of jt49_exp (128 x 8),
# set on the module instances and on the cells below them whose name carries the ROM's data register. What it matched goes into the log (puts).
set msx_rom_cells {}
foreach pat {*IKAOPLL_logsinrom* *IKAOPLL_exprom* *jt49_exp*} {
  foreach c [get_cells -quiet -hierarchical -filter "NAME =~ $pat"] { lappend msx_rom_cells $c }
}
puts "=== rom_style.xdc: [llength $msx_rom_cells] cells matched"
foreach c $msx_rom_cells {
  if {[catch {set_property ROM_STYLE distributed $c} err]} { puts "=== rom_style.xdc: $c: $err" }
}
