// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled.
module dev_msx2_ram (
    cpu_bus_if.device_mp    cpu_bus,
    input  MSX::device_bus_t device_bus,
    input  MSX::io_device_t io_device[3],
    input                   limit_internal_mapper,
    output            [7:0] data,
    output logic      [7:0] data_to_mapper
);
    assign data           = 8'hFF;
    assign data_to_mapper = 8'hFF;
endmodule
