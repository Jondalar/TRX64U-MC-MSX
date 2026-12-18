// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled.
module dev_rensha_turbo #(parameter sysCLK) (
    input                   clk,
    input  MSX::io_device_t io_device[3],
    input             [2:0] speed,
    output                  signal
);
    assign signal = 1'b0;
endmodule
