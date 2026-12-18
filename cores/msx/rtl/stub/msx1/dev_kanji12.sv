// SPDX-License-Identifier: GPL-3.0-or-later
// Stub of dev_kanji12 for the MSX1 bitstream (core msx, docs/specs/msx-architecture.md 1.3, 9.4): idle: this device is outside MSX1's set (docs/specs/msx-architecture.md 9.4); the machines that name it are the other bitstream's.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled (WP4 measured these idle versions).
module dev_kanji12 (
    cpu_bus_if.device_mp            cpu_bus,
    input  MSX::io_device_t         io_device[3],
    input  MSX::io_device_mem_ref_t io_memory[8],
    output                    [7:0] data,
    output                          ram_cs,
    output                   [26:0] ram_addr,
    input  wire [63:0]      SaveStateBus_Din,
    input  wire  [9:0]      SaveStateBus_Adr,
    input  wire             SaveStateBus_wren,
    input  wire             SaveStateBus_act,
    output wire [63:0]      SaveStateBus_Dout
);
    assign data     = 8'hFF;
    assign ram_cs   = 1'b0;
    assign ram_addr = {27{1'b1}};
    assign SaveStateBus_Dout = 64'd0;     // no state: the device is outside this bitstream (WP19)
endmodule
