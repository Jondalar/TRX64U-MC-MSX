// SPDX-License-Identifier: GPL-3.0-or-later
// Replaces vendor rtl/msx_system.sv (its video RAM, the spram pair vram_lo / vram_hi; the vendored file stays unchanged, not compiled: rtl/patched/msx_system.sv instantiates this module)
// msx_vram: the VDP's video RAM as a true dual port block RAM; AW address bits per plane: AW = 14 is 16 KiB (plane lo only: the TMS99xx of the MSX1 bitstream, MSX::VRAM_AW), AW = 16 is
// 128 KiB (planes lo and hi, 64K x 8 each: the V99xx of the MSX2 bitstream). Port A is the machine's (msx_clk, the signals of vram_bus), port B is cpu_clk for the state bus
// (docs/specs/msx-savestate.md section 6): addr_b[16] selects the plane; what the bitstream does not have is not written and reads 0. A plane of 64K x 8 is built from two banks of 32K x 8 selected by address bit 15 (msx_vram_plane): the cascaded RAMB36 pair that one 64K array infers fails DRC REQP-1962 (the two ports' ADDR15 reach the pair differently). Port A reads as spram does (q one clock
// after the address, write first). Port B writes only while the machine is held (msx_state gates vb_we with STATUS b1), so no same-address write from both sides.
module msx_vram #(
    parameter AW = 16                    // 14 or 16
) (
    input  wire        clk_a,
    input  wire [AW-1:0] addr_a,
    input  wire  [7:0] data_a,
    input  wire        we_lo,
    input  wire        we_hi,
    output wire  [7:0] q_lo,
    output wire  [7:0] q_hi,
    input  wire        clk_b,
    input  wire [16:0] addr_b,            // bit 16 selects the plane
    input  wire  [7:0] data_b,
    input  wire        we_b,
    output reg   [7:0] q_b
);
    wire  in_lo = !addr_b[16] && (addr_b[15:0] < (1 << AW));
    reg        sel_hi = 1'b0, sel_lo = 1'b0;
    always @(posedge clk_b) begin
        sel_lo <= in_lo;
        sel_hi <= addr_b[16];
    end
    wire [7:0] qb_lo, qb_hi;
    // write first on port A, as the spram: a read of the address written in the same clock returns the new data
    msx_vram_plane #(.AW(AW)) lo (
        .clk_a(clk_a), .addr_a(addr_a), .din_a(data_a), .we_a(we_lo), .q_a(q_lo),
        .clk_b(clk_b), .addr_b(addr_b[AW-1:0]), .din_b(data_b), .we_b(we_b && in_lo), .q_b(qb_lo)
    );
    generate
        if (AW == 16) begin : g_hi
            msx_vram_plane #(.AW(16)) hi (
                .clk_a(clk_a), .addr_a(addr_a), .din_a(data_a), .we_a(we_hi), .q_a(q_hi),
                .clk_b(clk_b), .addr_b(addr_b[15:0]), .din_b(data_b), .we_b(we_b && addr_b[16]), .q_b(qb_hi)
            );
        end else begin : g_nohi
            // q_hi is 0: there is no hi plane
            assign q_hi = 8'd0;
            assign qb_hi = 8'd0;
        end
    endgenerate
    always @(*) q_b = sel_hi ? qb_hi : sel_lo ? qb_lo : 8'd0;
endmodule

// One plane of 2^AW x 8, true dual port. AW <= 15: one array. AW = 16: two arrays of 32K x 8, chosen by address bit 15 (never one 64K array: see the header)
module msx_vram_plane #(
    parameter AW = 16
) (
    input  wire          clk_a,
    input  wire [AW-1:0] addr_a,
    input  wire    [7:0] din_a,
    input  wire          we_a,
    output wire    [7:0] q_a,
    input  wire          clk_b,
    input  wire [AW-1:0] addr_b,
    input  wire    [7:0] din_b,
    input  wire          we_b,
    output wire    [7:0] q_b
);
    generate
        if (AW <= 15) begin : g_one
            localparam N = 1 << AW;
            (* ram_style = "block" *) reg [7:0] m [0:N-1];
            reg [7:0] ra = 8'd0, rb = 8'd0;
            integer k;
            initial for (k = 0; k < N; k = k + 1) m[k] = 8'd0;
            always @(posedge clk_a) begin
                if (we_a) begin m[addr_a] <= din_a; ra <= din_a; end else ra <= m[addr_a];
            end
            always @(posedge clk_b) begin
                if (we_b) m[addr_b] <= din_b;
                rb <= m[addr_b];
            end
            assign q_a = ra;
            assign q_b = rb;
        end else begin : g_two
            (* ram_style = "block" *) reg [7:0] m0 [0:32767];
            (* ram_style = "block" *) reg [7:0] m1 [0:32767];
            reg [7:0] ra0 = 8'd0, ra1 = 8'd0, rb0 = 8'd0, rb1 = 8'd0;
            reg       sa = 1'b0, sb = 1'b0;
            integer k;
            initial for (k = 0; k < 32768; k = k + 1) begin m0[k] = 8'd0; m1[k] = 8'd0; end
            always @(posedge clk_a) begin
                if (we_a && !addr_a[15]) begin m0[addr_a[14:0]] <= din_a; ra0 <= din_a; end else ra0 <= m0[addr_a[14:0]];
                if (we_a &&  addr_a[15]) begin m1[addr_a[14:0]] <= din_a; ra1 <= din_a; end else ra1 <= m1[addr_a[14:0]];
                sa <= addr_a[15];
            end
            always @(posedge clk_b) begin
                if (we_b && !addr_b[15]) m0[addr_b[14:0]] <= din_b;
                if (we_b &&  addr_b[15]) m1[addr_b[14:0]] <= din_b;
                rb0 <= m0[addr_b[14:0]];
                rb1 <= m1[addr_b[14:0]];
                sb <= addr_b[15];
            end
            assign q_a = sa ? ra1 : ra0;
            assign q_b = sb ? rb1 : rb0;
        end
    endgenerate
endmodule
