// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): WP19: state port; see jt49_cen.v.diff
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

module jt49_cen(
    input       clk,
    input       rst_n,
    input       cen,    // base clock enable signal
    input       sel,    // when low, divide by 2 once more
    output  reg cen16,
    output  reg cen256,
    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

reg [9:0] cencnt;
parameter CLKDIV = 3; // use 3 for standalone JT49 or 2
localparam eg = CLKDIV; //8;
parameter [9:0] SS_IDX = 10'h000;
// WP19: state word SS_IDX: bits 9:0 cencnt, 10 cen16, 11 cen256
wire ss_hit = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX;
assign SaveStateBus_Dout = SaveStateBus_Adr == SS_IDX ? {52'd0, cen256, cen16, cencnt} : 64'd0;

wire toggle16 = sel ? ~|cencnt[CLKDIV-1:0] : ~|cencnt[CLKDIV:0];
wire toggle256= sel ? ~|cencnt[eg-2:0]     : ~|cencnt[eg-1:0];


always @(posedge clk, negedge rst_n) begin
    if(!rst_n)
        cencnt <= 10'd0;
    else if(SaveStateBus_act) begin
        if(ss_hit) cencnt <= SaveStateBus_Din[9:0];
    end
    else begin 
        if(cen) cencnt <= cencnt+10'd1;
    end
end

always @(posedge clk) begin
    if(SaveStateBus_act) begin
        if(ss_hit) begin cen16 <= SaveStateBus_Din[10]; cen256 <= SaveStateBus_Din[11]; end
    end else begin
        cen16  <= cen & toggle16;
        cen256 <= cen & toggle256;
    end
end


endmodule // jt49_cen
