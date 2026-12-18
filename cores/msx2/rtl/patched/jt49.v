// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): WP19: state port; see jt49.v.diff
/*  This file is part of JT49.

    JT49 is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    JT49 is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with JT49.  If not, see <http://www.gnu.org/licenses/>.

    Author: Jose Tejada Gomez. Twitter: @topapate
    Version: 1.0
    Date: 10-Nov-2018

    Based on sqmusic, by the same author

    */

module jt49 ( // note that input ports are not multiplexed
    input            rst_n,
    input            clk,    // signal on positive edge
    input            clk_en /* synthesis direct_enable = 1 */,
    input  [3:0]     addr,
    input            cs_n,
    input            wr_n,  // write
    input  [7:0]     din,
    input            sel, // if sel is low, the clock is divided by 2
    output reg [7:0] dout,
    output reg [9:0] sound,  // combined channel output
    output reg [7:0] A,      // linearised channel output
    output reg [7:0] B,
    output reg [7:0] C,
    output           sample,

    input      [7:0] IOA_in,
    output     [7:0] IOA_out,

    input      [7:0] IOB_in,
    output     [7:0] IOB_out,
    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

parameter [1:0] COMP=2'b00;
parameter       CLKDIV=3;
parameter [9:0] SS_BASE = 10'h040;   // first word of the PSG (jt49_bus gives it)
// WP19 words (relative to SS_BASE): +2 here (3:0 acc_st, 4 last_write, 5 eg_restart), +3 regarray[0..7], +4 regarray[8..15]
// (byte k of the word at 8k+7:8k), +5 u_cen, +6 u_chA, +7 u_chB, +8 u_chC, +9 u_envdiv, +10 noise div, +11 u_ng, +12 u_env
localparam [9:0] SS_IDX_ACC   = SS_BASE + 10'd2;
localparam [9:0] SS_IDX_REGLO = SS_BASE + 10'd3;
localparam [9:0] SS_IDX_REGHI = SS_BASE + 10'd4;
localparam [9:0] SS_IDX_CEN   = SS_BASE + 10'd5;
localparam [9:0] SS_IDX_DIVA  = SS_BASE + 10'd6;
localparam [9:0] SS_IDX_DIVB  = SS_BASE + 10'd7;
localparam [9:0] SS_IDX_DIVC  = SS_BASE + 10'd8;
localparam [9:0] SS_IDX_DIVE  = SS_BASE + 10'd9;
localparam [9:0] SS_IDX_NDIV  = SS_BASE + 10'd10;
localparam [9:0] SS_IDX_NOISE = SS_BASE + 10'd11;
localparam [9:0] SS_IDX_EG    = SS_BASE + 10'd12;
wire        ss_hit_acc = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_ACC;
wire        ss_hit_lo  = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_REGLO;
wire        ss_hit_hi  = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_REGHI;
wire [63:0] ss_dout_cen, ss_dout_a, ss_dout_b, ss_dout_c, ss_dout_e, ss_dout_n, ss_dout_eg;
wire [1:0] comp = COMP;

reg  [7:0] regarray[15:0];
wire [7:0] port_A, port_B;

wire [4:0] envelope;
wire bitA, bitB, bitC;
wire noise;
reg Amix, Bmix, Cmix;

wire cen16, cen256;

assign IOA_out = regarray[7][6] ? regarray[14] : 8'hFF;
assign IOB_out = regarray[7][7] ? regarray[15] : 8'hFF;
assign port_A  = !regarray[7][6] ? IOA_in : IOA_out & IOA_in;
assign port_B  = !regarray[7][7] ? IOB_in : IOB_out & IOB_in;
assign sample  = cen16;

jt49_cen #(.CLKDIV(CLKDIV), .SS_IDX(SS_IDX_CEN)) u_cen(
    .clk    ( clk     ),
    .rst_n  ( rst_n   ),
    .cen    ( clk_en  ),
    .sel    ( sel     ),
    .cen16  ( cen16   ),
    .cen256 ( cen256  ),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_cen)
);

// internal modules operate at clk/16
jt49_div #(12, SS_IDX_DIVA) u_chA(
    .clk        ( clk           ),
    .rst_n      ( rst_n         ),
    .cen        ( cen16         ),
    .period     ( {regarray[1][3:0], regarray[0][7:0] } ),
    .div        ( bitA          ),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_a)
);

jt49_div #(12, SS_IDX_DIVB) u_chB(
    .clk        ( clk           ),
    .rst_n      ( rst_n         ),
    .cen        ( cen16         ),
    .period     ( {regarray[3][3:0], regarray[2][7:0] } ),
    .div        ( bitB          ),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_b)
);

jt49_div #(12, SS_IDX_DIVC) u_chC(
    .clk        ( clk           ),
    .rst_n      ( rst_n         ),
    .cen        ( cen16         ),
    .period     ( {regarray[5][3:0], regarray[4][7:0] } ),
    .div        ( bitC          ),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_c)
);

jt49_noise #(.SS_IDX(SS_IDX_NOISE), .SS_IDX_DIV(SS_IDX_NDIV)) u_ng(
    .clk    ( clk               ),
    .cen    ( cen16             ),
    .rst_n  ( rst_n             ),
    .period ( regarray[6][4:0]  ),
    .noise  ( noise             ),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_n)
);

// envelope generator
wire eg_step;
wire [15:0] eg_period   = {regarray[4'hc],regarray[4'hb]};
wire        null_period = eg_period == 16'h0;

jt49_div #(16, SS_IDX_DIVE) u_envdiv(
    .clk    ( clk               ),
    .cen    ( cen256            ),
    .rst_n  ( rst_n             ),
    .period ( eg_period         ),
    .div    ( eg_step           ),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_e)
);

reg eg_restart;

jt49_eg #(.SS_IDX(SS_IDX_EG)) u_env(
    .clk        ( clk               ),
    .cen        ( cen256            ),
    .step       ( eg_step           ),
    .rst_n      ( rst_n             ),
    .restart    ( eg_restart        ),
    .null_period( null_period       ),
    .ctrl       ( regarray[4'hD][3:0] ),
    .env        ( envelope          ),
    .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
    .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_eg)
);

reg  [4:0] logA, logB, logC, log;
wire [7:0] lin;

jt49_exp u_exp(
    .clk    ( clk  ),
    .comp   ( comp ),
    .din    ( log  ),
    .dout   ( lin  )
);

wire [4:0] volA = { regarray[ 8][3:0], regarray[ 8][3] };
wire [4:0] volB = { regarray[ 9][3:0], regarray[ 9][3] };
wire [4:0] volC = { regarray[10][3:0], regarray[10][3] };
wire use_envA = regarray[ 8][4];
wire use_envB = regarray[ 9][4];
wire use_envC = regarray[10][4];
wire use_noA  = regarray[ 7][3];
wire use_noB  = regarray[ 7][4];
wire use_noC  = regarray[ 7][5];

reg [3:0] acc_st;

always @(posedge clk) if( clk_en ) begin
    Amix <= (noise|use_noA) & (bitA|regarray[7][0]);
    Bmix <= (noise|use_noB) & (bitB|regarray[7][1]);
    Cmix <= (noise|use_noC) & (bitC|regarray[7][2]);

    logA <= !Amix ? 5'd0 : (use_envA ? envelope : volA );
    logB <= !Bmix ? 5'd0 : (use_envB ? envelope : volB );
    logC <= !Cmix ? 5'd0 : (use_envC ? envelope : volC );
end

reg [9:0] acc;

always @(posedge clk, negedge rst_n) begin
    if( !rst_n ) begin
        acc_st <= 4'b1;
        acc    <= 10'd0;
        A      <= 8'd0;
        B      <= 8'd0;
        C      <= 8'd0;
        sound  <= 10'd0;
    end else if( SaveStateBus_act ) begin
        if( ss_hit_acc ) acc_st <= SaveStateBus_Din[3:0];
    end else if(clk_en) begin
        acc_st <= { acc_st[2:0], acc_st[3] };
        acc <= acc + {2'b0,lin};
        case( acc_st )
            4'b0001: begin
                log   <= logA;
                acc   <= 10'd0;
                sound <= acc;
            end
            4'b0010: begin
                A   <= lin;
                log <= logB;
            end
            4'b0100: begin
                B   <= lin;
                log <= logC;
            end
            4'b1000: begin // last sum
                C   <= lin;
            end
            default:;
        endcase
    end
end

reg  [7:0] read_mask;

always @(*)
    case(addr)
        4'h0,4'h2,4'h4,4'h7,4'hb,4'hc,4'he,4'hf:
            read_mask = 8'hff;
        4'h1,4'h3,4'h5,4'hd:
            read_mask = 8'h0f;
        4'h6,4'h8,4'h9,4'ha:
            read_mask = 8'h1f;
    endcase // addr

// register array
wire write;
reg  last_write;
wire wr_edge = write & ~last_write;

assign write = !wr_n && !cs_n;

always @(posedge clk, negedge rst_n) begin
    if( !rst_n ) begin
        dout       <= 8'd0;
        last_write <= 0;
        eg_restart <= 0;
        regarray[0]<=8'd0; regarray[4]<=8'd0; regarray[ 8]<=8'd0; regarray[12]<=8'd0;
        regarray[1]<=8'd0; regarray[5]<=8'd0; regarray[ 9]<=8'd0; regarray[13]<=8'd0;
        regarray[2]<=8'd0; regarray[6]<=8'd0; regarray[10]<=8'd0; regarray[14]<=8'hFF;
        regarray[3]<=8'd0; regarray[7]<=8'hFF; regarray[11]<=8'd0; regarray[15]<=8'hFF;
    end else if( SaveStateBus_act ) begin
        if( ss_hit_acc ) begin
            last_write <= SaveStateBus_Din[4];
            eg_restart <= SaveStateBus_Din[5];
        end
        if( ss_hit_lo ) begin
            regarray[0] <= SaveStateBus_Din[7:0];   regarray[1] <= SaveStateBus_Din[15:8];
            regarray[2] <= SaveStateBus_Din[23:16]; regarray[3] <= SaveStateBus_Din[31:24];
            regarray[4] <= SaveStateBus_Din[39:32]; regarray[5] <= SaveStateBus_Din[47:40];
            regarray[6] <= SaveStateBus_Din[55:48]; regarray[7] <= SaveStateBus_Din[63:56];
        end
        if( ss_hit_hi ) begin
            regarray[8]  <= SaveStateBus_Din[7:0];   regarray[9]  <= SaveStateBus_Din[15:8];
            regarray[10] <= SaveStateBus_Din[23:16]; regarray[11] <= SaveStateBus_Din[31:24];
            regarray[12] <= SaveStateBus_Din[39:32]; regarray[13] <= SaveStateBus_Din[47:40];
            regarray[14] <= SaveStateBus_Din[55:48]; regarray[15] <= SaveStateBus_Din[63:56];
        end
    end else begin
        last_write  <= write;
        // Data read
        case( addr )
            4'he: dout <= port_A;
            4'hf: dout <= port_B;
            default: dout <= regarray[ addr ] & read_mask;
        endcase
        // Data write
        if( write ) begin
            case( addr )
               4'he: ;
               4'hf: if (regarray[7][7]) regarray[addr] <= din;
               default: regarray[addr] <= din;
            endcase
            if ( addr == 4'hD && wr_edge ) eg_restart <= 1;
        end else begin
            eg_restart <= 0;
        end
    end
end

// WP19: read side (combinational)
assign SaveStateBus_Dout =
      (SaveStateBus_Adr == SS_IDX_ACC   ? {58'd0, eg_restart, last_write, acc_st} : 64'd0)
    | (SaveStateBus_Adr == SS_IDX_REGLO ? {regarray[7], regarray[6], regarray[5], regarray[4],
                                           regarray[3], regarray[2], regarray[1], regarray[0]} : 64'd0)
    | (SaveStateBus_Adr == SS_IDX_REGHI ? {regarray[15], regarray[14], regarray[13], regarray[12],
                                           regarray[11], regarray[10], regarray[9],  regarray[8]} : 64'd0)
    | ss_dout_cen | ss_dout_a | ss_dout_b | ss_dout_c | ss_dout_e | ss_dout_n | ss_dout_eg;

endmodule
