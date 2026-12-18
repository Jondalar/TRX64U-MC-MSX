// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC lever variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is idle.
module fdd #(
    parameter int   sysCLK,
    parameter       ID           = 0,
    parameter int   SETTLE_MS    = 15
)(
    input  logic              clk,
    input  logic              reset,
    FDD_if.FDD_mp             FDD_bus,
    block_device_if.device_mp block_device[2],
    input  logic        [1:0] drive_ds,
    input  logic              need_motor,
    input  logic       [15:0] motor_off_ms
);
    assign FDD_bus.READYn     = 1'b1;
    assign FDD_bus.INDEXn     = 1'b1;
    assign FDD_bus.TRACK0n    = 1'b1;
    assign FDD_bus.WPROTn     = 1'b1;
    assign FDD_bus.READ_DATAn = 1'b1;
    assign FDD_bus.DSKCHGn    = 2'b11;
    for (genvar i = 0; i < 2; i++) begin : g_bd
        assign block_device[i].rd       = 1'b0;
        assign block_device[i].wr       = 1'b0;
        assign block_device[i].lba      = '0;
        assign block_device[i].blk_cnt  = '0;
        assign block_device[i].buff_din = '0;
    end
endmodule
