// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): WP19: state port (SaveStateBus_*), palette entries read and written by word while act is high; see vdp_ram.sv.diff
module RAM (
  input  logic [7:0] ADR,
  input  logic CLK,
  input  logic WE,
  input  logic [7:0] DBO,
  output logic [7:0] DBI
);

  logic [7:0] blkram [255:0];
  logic [7:0] iADR;

  always_ff @(posedge CLK) begin
    if (WE) begin
      blkram[ADR] <= DBO;
    end
    iADR <= ADR;
  end

  assign DBI = blkram[iADR];

endmodule

module PALETE_RAM (
  input  logic [7:0] ADR,
  input  logic CLK,
  input  logic WE,
  input  logic [8:0] DBO,
  output logic [8:0] DBI,
  input  logic RESET,
    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

  logic [8:0] blkram [255:0];
  logic [7:0] iADR;

  // one palette entry (0..15) per word, 9 bits in [8:0]; ADR[7:4] is 0 in the VDP, entries 16..255 are never written
  localparam [9:0] SS_IDX_PAL = 10'h110;
  assign SaveStateBus_Dout = (SaveStateBus_Adr[9:4] == SS_IDX_PAL[9:4]) ? {55'd0, blkram[{4'd0, SaveStateBus_Adr[3:0]}]} : 64'd0;

  always_ff @(posedge CLK) begin
    if (SaveStateBus_act) begin
      if (SaveStateBus_wren && SaveStateBus_Adr[9:4] == SS_IDX_PAL[9:4])
        blkram[{4'd0, SaveStateBus_Adr[3:0]}] <= SaveStateBus_Din[8:0];
    end else if (RESET) begin
        blkram[0]  <= 9'h000;
        blkram[1]  <= 9'h000;
        blkram[2]  <= 9'h071;
        blkram[3]  <= 9'h0FB;
        blkram[4]  <= 9'h04F;
        blkram[5]  <= 9'h09F;
        blkram[6]  <= 9'h149;
        blkram[7]  <= 9'h0B7;
        blkram[8]  <= 9'h1C9;
        blkram[9]  <= 9'h1DB;
        blkram[10] <= 9'h1B1;
        blkram[11] <= 9'h1B4;
        blkram[12] <= 9'h061;
        blkram[13] <= 9'h195;
        blkram[14] <= 9'h16D;
        blkram[15] <= 9'h1FF;
    end else if (WE) begin
      blkram[ADR] <= DBO;
    end
    iADR <= ADR;
  end

  assign DBI = blkram[iADR];

endmodule
// sprite line buffer: one read and one write port (a read of the address written in the
// same clock returns the old content; the sprite module forwards the new one itself)
module VDP_LINEBUF (
  input  logic CLK,
  input  logic [7:0] RADR,
  output logic [7:0] Q,
  input  logic WE,
  input  logic [7:0] WADR,
  input  logic [7:0] D
);

  logic [7:0] blkram [255:0];

  always_ff @(posedge CLK) begin
    if (WE) begin
      blkram[WADR] <= D;
    end
    Q <= blkram[RADR];
  end

endmodule
