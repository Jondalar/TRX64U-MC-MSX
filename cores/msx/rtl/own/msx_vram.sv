// SPDX-License-Identifier: GPL-3.0-or-later
// msx_vram: the VDP's 128 KiB (two 64K x 8 planes, the pair of spram of msx_system.sv:453-467) as a true dual port block RAM: port A is the machine's
// (msx_clk, the signals of vram_bus), port B is cpu_clk for the state bus (docs/specs/msx-savestate.md section 6). Port A reads as spram does (q one clock after the
// address, write first). Port B writes only while the
// machine is held (msx_state gates vb_we with STATUS b1), so no same-address write from both sides.
module msx_vram (
    input  wire        clk_a,
    input  wire [15:0] addr_a,
    input  wire  [7:0] data_a,
    input  wire        we_lo,
    input  wire        we_hi,
    output reg   [7:0] q_lo = 8'd0,
    output reg   [7:0] q_hi = 8'd0,
    input  wire        clk_b,
    input  wire [16:0] addr_b,            // bit 16 selects the plane
    input  wire  [7:0] data_b,
    input  wire        we_b,
    output reg   [7:0] q_b = 8'd0
);
    (* ram_style = "block" *) reg [7:0] lo [0:65535];
    (* ram_style = "block" *) reg [7:0] hi [0:65535];
    integer k;
    initial for (k = 0; k < 65536; k = k + 1) begin lo[k] = 8'd0; hi[k] = 8'd0; end
    // write first, as the spram: a read of the address written in the same clock returns the new data
    always @(posedge clk_a) begin
        if (we_lo) begin lo[addr_a] <= data_a; q_lo <= data_a; end else q_lo <= lo[addr_a];
        if (we_hi) begin hi[addr_a] <= data_a; q_hi <= data_a; end else q_hi <= hi[addr_a];
    end
    always @(posedge clk_b) begin
        if (we_b && !addr_b[16]) lo[addr_b[15:0]] <= data_b;
        if (we_b &&  addr_b[16]) hi[addr_b[15:0]] <= data_b;
        q_b <= addr_b[16] ? hi[addr_b[15:0]] : lo[addr_b[15:0]];
    end
endmodule
