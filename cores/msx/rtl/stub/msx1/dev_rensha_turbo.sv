// SPDX-License-Identifier: GPL-3.0-or-later
// Stub of dev_rensha_turbo for the MSX1 bitstream (core msx, docs/specs/msx-architecture.md 1.3, 9.4): idle: this device is outside MSX1's set (docs/specs/msx-architecture.md 9.4); the machines that name it are the other bitstream's.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled (WP4 measured these idle versions).
module dev_rensha_turbo #(parameter sysCLK) (
    input                   clk,
    input  MSX::io_device_t io_device[3],
    input             [2:0] speed,
    output                  signal,
    input  wire [63:0]      SaveStateBus_Din,
    input  wire  [9:0]      SaveStateBus_Adr,
    input  wire             SaveStateBus_wren,
    input  wire             SaveStateBus_act,
    output wire [63:0]      SaveStateBus_Dout
);
    assign signal = 1'b0;
    assign SaveStateBus_Dout = 64'd0;     // no state: the device is outside this bitstream (WP19)
endmodule
