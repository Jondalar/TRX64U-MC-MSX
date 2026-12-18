// Modified 2026-12-18 for TRX64U-MC-MSX (modification notice, Arnim Laeuger's licence): WP19: state port (SaveStateBus_*), covered state held while act is high; see vdp18_clk_gen.sv.diff
module vdp18_clk_gen (
    input  logic clk_i,
    input  logic reset_i,
    input  logic clk_en_10m7_i,
    output logic clk_en_5m37_o,
    output logic clk_en_3m58_o,
    output logic clk_en_2m68_o,
    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);


  logic [3:0] cnt_q;

  localparam [9:0] SS_IDX_CLKGEN = 10'hC0;

  // Process seq
  // Purpose: Wraps the 10.7 MHz input clock.
  always_ff @(posedge clk_i or posedge reset_i) begin
    if (reset_i) begin
      cnt_q <= 4'b0000;
    end else if (SaveStateBus_act) begin
      if (SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_CLKGEN) cnt_q <= SaveStateBus_Din[3:0];
    end else if (clk_en_10m7_i) begin
      if (cnt_q == 4'd11) begin
        // wrap after counting 12 clocks
        cnt_q <= 4'b0000;
      end else begin
        cnt_q <= cnt_q + 1'd1;
      end
    end
  end

  assign SaveStateBus_Dout = (SaveStateBus_Adr == SS_IDX_CLKGEN) ? {60'd0, cnt_q} : 64'd0;

  // Process clk_en
  // Purpose: Generates the derived clock enable signals.
  always_comb begin
    // 5.37 MHz clock enable
    if (clk_en_10m7_i) begin
      case (cnt_q)
        1, 3, 5, 7, 9, 11: clk_en_5m37_o = 1;
        default:           clk_en_5m37_o = 0;
      endcase
    end else begin
      clk_en_5m37_o = 0;
    end

    // 3.58 MHz clock enable
    if (clk_en_10m7_i) begin
      case (cnt_q)
        2, 5, 8, 11: clk_en_3m58_o = 1;
        default:     clk_en_3m58_o = 0;
      endcase
    end else begin
      clk_en_3m58_o = 0;
    end

    // 2.68 MHz clock enable
    if (clk_en_10m7_i) begin
      case (cnt_q)
        3, 7, 11: clk_en_2m68_o = 1;
        default:  clk_en_2m68_o = 0;
      endcase
    end else begin
      clk_en_2m68_o = 0;
    end
  end

endmodule
