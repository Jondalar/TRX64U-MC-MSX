// Modified 2026-12-18 for TRX64U-MC-MSX (modification notice, BSD-2-Clause licence of IKAOPLL): WP19: state port on IKAOPLL_sr; see IKAOPLL_primitives.v.diff
module IKAOPLL_srlatch (
    input   wire            i_S,
    input   wire            i_R,
    output  reg             o_Q
);

always @(*) begin
    case({i_S, i_R})
        2'b00: o_Q = o_Q;
        2'b01: o_Q = 1'b0;
        2'b10: o_Q = 1'b1;
        2'b11: o_Q = 1'b0; //invalid
    endcase
end

endmodule

module IKAOPLL_dlatch #(parameter WIDTH = 8) (
    input   wire                    i_EN,
    input   wire    [WIDTH-1:0]     i_D,
    output  reg     [WIDTH-1:0]     o_Q
);

always @(*) begin
    if(i_EN) o_Q = i_D;
    else o_Q = o_Q;
end

endmodule

module IKAOPLL_sr #(parameter WIDTH = 1, parameter LENGTH = 9, parameter TAP0 = LENGTH, parameter TAP1 = LENGTH, parameter TAP2 = LENGTH,
                    parameter [9:0] SS_IDX = 10'h000, parameter SS_OFF = 0) (
    input   wire                    i_EMUCLK,
    input   wire                    i_CEN_n,

    input   wire    [WIDTH-1:0]     i_D,
    output  wire    [WIDTH-1:0]     o_Q_TAP0,
    output  wire    [WIDTH-1:0]     o_Q_TAP1,
    output  wire    [WIDTH-1:0]     o_Q_TAP2,
    output  wire    [WIDTH-1:0]     o_Q_LAST,
    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

reg     [WIDTH-1:0]     sr[0:LENGTH-1];

// WP19 state port: the whole array is state. Flat bit f = SS_OFF + stage*WIDTH + bit of the words SS_IDX, SS_IDX+1, ...
// (word SS_IDX + f/64, bit f%64); the words may be shared with a neighbour module at other bits (Dout is ORed upward).
localparam SS_NW = (SS_OFF + WIDTH*LENGTH + 63) / 64;
wire    [9:0]           ss_w   = SaveStateBus_Adr - SS_IDX;
wire                    ss_in  = SaveStateBus_Adr >= SS_IDX && ss_w < SS_NW;
wire                    ss_wr  = SaveStateBus_wren && ss_in;
reg     [SS_NW*64-1:0]  ss_flat;
integer                 ss_rs;
always @(*) begin
    ss_flat = {(SS_NW*64){1'b0}};
    for(ss_rs = 0; ss_rs < LENGTH; ss_rs = ss_rs + 1) ss_flat[SS_OFF + ss_rs*WIDTH +: WIDTH] = sr[ss_rs];
end
assign  SaveStateBus_Dout = ss_in ? ss_flat[{ss_w, 6'd0} +: 64] : 64'd0;

//first stage
integer ss_b0;
always @(posedge i_EMUCLK) begin
    if(SaveStateBus_act) begin
        if(ss_wr) for(ss_b0 = 0; ss_b0 < WIDTH; ss_b0 = ss_b0 + 1)
            if((SS_OFF + ss_b0) / 64 == ss_w) sr[0][ss_b0] <= SaveStateBus_Din[(SS_OFF + ss_b0) % 64];
    end
    else if(!i_CEN_n) sr[0] <= i_D;
end

//the other stages
genvar stage;
generate
for(stage = 0; stage < LENGTH-1; stage = stage + 1) begin : primitive_sr
integer ss_b;
always @(posedge i_EMUCLK) begin
    if(SaveStateBus_act) begin
        if(ss_wr) for(ss_b = 0; ss_b < WIDTH; ss_b = ss_b + 1)
            if((SS_OFF + (stage + 1) * WIDTH + ss_b) / 64 == ss_w) sr[stage + 1][ss_b] <= SaveStateBus_Din[(SS_OFF + (stage + 1) * WIDTH + ss_b) % 64];
    end
    else if(!i_CEN_n) sr[stage + 1] <= sr[stage];
end
end
endgenerate

assign  o_Q_LAST = sr[LENGTH-1];
assign  o_Q_TAP0 = (TAP0 == 0) ? i_D : sr[TAP0-1];
assign  o_Q_TAP1 = (TAP1 == 0) ? i_D : sr[TAP1-1];
assign  o_Q_TAP2 = (TAP2 == 0) ? i_D : sr[TAP2-1];

endmodule