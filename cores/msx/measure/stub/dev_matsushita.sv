// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled.
// vendor/msx_mister/rtl/msx/devices/matsushita.sv holds dev_ciel_turbo as well: it is stubbed here too (idle, no CIEL turbo).
module dev_matsushita (
    cpu_bus_if.device_mp    cpu_bus,
    input  MSX::io_device_t io_device[3],
    input                   hard_reset,
    input                   sram_init,
    input                   firmware_sw,
    output            [7:0] data,
    output MSX::cpu_speed_t cpu_speed,
    input            [10:0] nv_addr,
    input                   nv_we,
    input             [7:0] nv_din,
    output logic      [7:0] nv_q,
    output                  nv_wr
);
    assign data      = 8'hFF;
    assign cpu_speed = '0;
    assign nv_q      = 8'h00;
    assign nv_wr     = 1'b0;
endmodule

module dev_ciel_turbo (
    cpu_bus_if.device_mp    cpu_bus,
    input  MSX::io_device_t io_device[3],
    output            [7:0] data,
    output MSX::cpu_speed_t cpu_speed
);
    assign data      = 8'hFF;
    assign cpu_speed = '0;
endmodule
