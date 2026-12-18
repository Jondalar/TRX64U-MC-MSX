// SPDX-License-Identifier: GPL-3.0-or-later
// Replaces vendor rtl/msx_system.sv (its video RAM, the spram pair vram_lo / vram_hi; the vendored file stays unchanged, not compiled: rtl/patched/msx_system.sv instantiates this module)
// msx_vram: the VDP's video RAM as a true dual port block RAM; AW address bits per plane: AW = 14 is 16 KiB (plane lo only: the TMS99xx of the MSX1 bitstream, MSX::VRAM_AW), AW = 16 is
// 128 KiB (planes lo and hi, 64K x 8 each: the V99xx of the MSX2 bitstream). Port A is the machine's (msx_clk, the signals of vram_bus), port B is cpu_clk for the state bus
// (docs/specs/msx-savestate.md section 6): addr_b[16] selects the plane; what the bitstream does not have is not written and reads 0. Port A reads as spram does (q one clock
// after the address, write first). Port B writes only while the machine is held (msx_state gates vb_we with STATUS b1), so no same-address write from both sides.
module msx_vram #(
    parameter AW = 16                    // 14 or 16
) (
    input  wire        clk_a,
    input  wire [AW-1:0] addr_a,
    input  wire  [7:0] data_a,
    input  wire        we_lo,
    input  wire        we_hi,
    output reg   [7:0] q_lo = 8'd0,
    output reg   [7:0] q_hi = 8'd0,
    input  wire        clk_b,
    input  wire [16:0] addr_b,            // bit 16 selects the plane
    input  wire  [7:0] data_b,
    input  wire        we_b,
    output reg   [7:0] q_b
);
    localparam N = 1 << AW;
    (* ram_style = "block" *) reg [7:0] lo [0:N-1];
    integer k;
    initial for (k = 0; k < N; k = k + 1) lo[k] = 8'd0;
    // write first, as the spram: a read of the address written in the same clock returns the new data
    always @(posedge clk_a) begin
        if (we_lo) begin lo[addr_a] <= data_a; q_lo <= data_a; end else q_lo <= lo[addr_a];
    end
    wire  in_lo = !addr_b[16] && (addr_b[15:0] < N);
    wire [7:0] qb_lo;
    reg  [7:0] qb_lo_r = 8'd0;
    reg        sel_hi = 1'b0, sel_lo = 1'b0;
    always @(posedge clk_b) begin
        if (we_b && in_lo) lo[addr_b[AW-1:0]] <= data_b;
        qb_lo_r <= lo[addr_b[AW-1:0]];
        sel_lo <= in_lo;
        sel_hi <= addr_b[16];
    end
    wire [7:0] qb_hi;
    generate
        if (AW == 16) begin : g_hi
            (* ram_style = "block" *) reg [7:0] hi [0:N-1];
            reg [7:0] qa_hi = 8'd0, qbh = 8'd0;
            integer h;
            initial for (h = 0; h < N; h = h + 1) hi[h] = 8'd0;
            always @(posedge clk_a) begin
                if (we_hi) begin hi[addr_a] <= data_a; q_hi <= data_a; end else q_hi <= hi[addr_a];
            end
            always @(posedge clk_b) begin
                if (we_b && addr_b[16]) hi[addr_b[15:0]] <= data_b;
                qbh <= hi[addr_b[15:0]];
            end
            assign qb_hi = qbh;
        end else begin : g_nohi
            // q_hi stays at its initial 0: there is no hi plane
            assign qb_hi = 8'd0;
        end
    endgenerate
    always @(*) q_b = sel_hi ? qb_hi : sel_lo ? qb_lo_r : 8'd0;
endmodule
