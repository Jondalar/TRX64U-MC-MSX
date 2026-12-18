// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC lever variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is idle.
module tape
(
	input           clk,
	input           ce_5m3,
	input           play,
	input           rewind,
	input 			enable,
	input   [26:0]  size,
	output  logic [27:0]	ram_a,
	input   [7:0]   ram_di,
	output  logic     ram_rd,
	input           buff_mem_ready,
	output          cas_out
);
	assign ram_a   = '0;
	assign ram_rd  = 1'b0;
	assign cas_out = 1'b0;
endmodule
