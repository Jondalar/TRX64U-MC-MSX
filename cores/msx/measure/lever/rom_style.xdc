# Measurement lever N3 (docs/specs/msx-architecture.md 6.5.2), read by cores/msx/build.tcl before synth_design of the variant that names it (5th field of
# measure/variants.tcl). Never part of the bitstream: the flat flow reads no XDC from here. Plain commands only: an XDC file takes no foreach or puts
# (Vivado 2024.1, Designutils 20-1307, seen in the first lever run).
# ROM_STYLE distributed for the case-statement ROMs of the IKAOPLL (IKAOPLL_logsinrom 32 x 46, IKAOPLL_exprom 32 x 48) and the lut of jt49_exp (128 x 8).
set_property ROM_STYLE distributed [get_cells -hierarchical -quiet -filter {NAME =~ *IKAOPLL_logsinrom*}]
set_property ROM_STYLE distributed [get_cells -hierarchical -quiet -filter {NAME =~ *IKAOPLL_exprom*}]
set_property ROM_STYLE distributed [get_cells -hierarchical -quiet -filter {NAME =~ *jt49_exp*}]
