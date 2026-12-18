// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC lever variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is idle.
module flash (
    input                 clk,
    input                 clk_sdram,
    input                 reset,
    flash_bus_if.flash_mp flash_bus,
    input                 sdram_ready,
    input                 sdram_done,
    output   logic [26:0] sdram_addr,
    output   logic  [7:0] sdram_din,
    output   logic        sdram_req,
    output                debug_erase
);
    assign flash_bus.data_valid      = 1'b0;
    assign flash_bus.data_from_flash = 8'hFF;
    assign sdram_addr  = '0;
    assign sdram_din   = '0;
    assign sdram_req   = 1'b0;
    assign debug_erase = 1'b0;
endmodule
