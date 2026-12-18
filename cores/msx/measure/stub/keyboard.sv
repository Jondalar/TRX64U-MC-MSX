// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC lever variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is idle.
module keyboard #(
   parameter int T_MOD  = MSX::CLK_CORE_HZ / 500,
   parameter int T_HOLD = (MSX::CLK_CORE_HZ / 1000) * 80
)
(
   input                  clk,
   input                  reset,
   input           [10:0] ps2_key,
   input            [3:0] layout,
   input            [3:0] kb_row,
   output logic     [7:0] kb_data,
   input MSX::kb_memory_t upload_memory,
   output logic           pause = 1'b0,
   input                  kana
);
   assign kb_data = 8'hFF;   // every key up
endmodule
