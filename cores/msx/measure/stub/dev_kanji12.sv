// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled.
module dev_kanji12 (
    cpu_bus_if.device_mp            cpu_bus,
    input  MSX::io_device_t         io_device[3],
    input  MSX::io_device_mem_ref_t io_memory[8],
    output                    [7:0] data,
    output                          ram_cs,
    output                   [26:0] ram_addr
);
    assign data     = 8'hFF;
    assign ram_cs   = 1'b0;
    assign ram_addr = {27{1'b1}};
endmodule
