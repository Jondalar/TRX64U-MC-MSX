// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): WP19: state port (word 0x010: the clock dividers and the 1 ms / 100 ms counters, held while act is high); see clock.sv.diff
// clock
//
// Copyright (c) 2023-2026 Molekula
//
// This program is free software: you can redistribute it and/or modify it under the terms of
// the GNU General Public License as published by the Free Software Foundation, either version 3
// of the License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
// without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
// See the GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along with this program.
// If not, see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-or-later

module clock #(parameter sysCLK = MSX::CLK_CORE_HZ)
(
   clock_bus_if.generator_mp clock_bus,
   input  logic [63:0] SaveStateBus_Din,
   input  logic  [9:0] SaveStateBus_Adr,
   input  logic        SaveStateBus_wren,
   input  logic        SaveStateBus_act,
   output logic [63:0] SaveStateBus_Dout
);
localparam [9:0] SS_IDX_CLK = 10'h010;
wire ss_wr = SaveStateBus_act && SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_CLK;

// Free-running dividers: no reset needed, any state converges within one period.
// Power-up values keep the phase deterministic (simulation, first frame).
logic [1:0] clkdiv4 = 2'd1;
logic [2:0] clkdiv6 = 3'd5;
int div   = sysCLK / 10;
int msdiv = sysCLK / 1000;
logic ce_3m58_n_half = 1'b0;

always_ff @(posedge clock_bus.clk) begin
   if (SaveStateBus_act) begin
      if (ss_wr) clkdiv4 <= SaveStateBus_Din[1:0];
   end else
   clkdiv4 <= clkdiv4 + 1'd1;
end

always_ff @(posedge clock_bus.clk) begin
   if (SaveStateBus_act) begin
      if (ss_wr) clkdiv6 <= SaveStateBus_Din[4:2];
   end else
   if (clkdiv6 == 3'd0)
      clkdiv6 <= 3'd5;
   else
      clkdiv6 <= clkdiv6 - 1'b1;
end

always_ff @(posedge clock_bus.clk) begin
   if (SaveStateBus_act) begin
      if (ss_wr) div <= {10'd0, SaveStateBus_Din[42:21]};
   end else
   if (div == 0)
      div <= sysCLK / 10;
   else
      div <= div - 1;
end

always_ff @(posedge clock_bus.clk) begin
   if (SaveStateBus_act) begin
      if (ss_wr) msdiv <= {17'd0, SaveStateBus_Din[20:6]};
   end else
   if (msdiv == 0)
      msdiv <= sysCLK / 1000;
   else
      msdiv <= msdiv - 1;
end

always_ff @(posedge clock_bus.clk) begin
   if (SaveStateBus_act) begin
      if (ss_wr) ce_3m58_n_half <= SaveStateBus_Din[5];
   end else
   if (clkdiv6 == 3'd2)
      ce_3m58_n_half <= ~ce_3m58_n_half;
end

assign SaveStateBus_Dout = SaveStateBus_Adr == SS_IDX_CLK ? {21'd0, div[21:0], msdiv[14:0], ce_3m58_n_half, clkdiv6, clkdiv4} : 64'd0;
assign clock_bus.ce_10m7_p = clkdiv4[0];
assign clock_bus.ce_10m7_n = ~clkdiv4[0];
assign clock_bus.ce_5m39_p = &clkdiv4;
assign clock_bus.ce_5m39_n = ~clkdiv4[1] & clkdiv4[0];
assign clock_bus.ce_3m58_p = clkdiv6 == 3'd5;
assign clock_bus.ce_3m58_n = clkdiv6 == 3'd2;
assign clock_bus.ce_7m16_n = clkdiv6 == 3'd2 || clkdiv6 == 3'd5;   // R800: every 3rd clk
assign clock_bus.ce_1m79_n = clkdiv6 == 3'd2 & ce_3m58_n_half;
assign clock_bus.ce_1k     = msdiv == 0;                //1ms
assign clock_bus.ce_10hz   = div == 0;                  //100ms

endmodule
