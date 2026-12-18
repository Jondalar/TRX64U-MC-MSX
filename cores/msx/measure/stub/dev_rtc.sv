// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled.
module dev_rtc (
    cpu_bus_if.device_mp    cpu_bus,
    clock_bus_if.base_mp    clock_bus,
    input  MSX::io_device_t io_device[3],
    input            [64:0] rtc_time,
    input                   sram_init,
    output            [7:0] data,
    input             [5:0] nv_addr,
    input                   nv_we,
    input             [7:0] nv_din,
    output            [7:0] nv_q,
    output                  nv_wr
);
    assign data  = 8'hFF;
    assign nv_q  = 8'h00;
    assign nv_wr = 1'b0;
endmodule
