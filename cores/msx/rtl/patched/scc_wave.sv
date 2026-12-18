// Modified 2026-12-18 for TRX64U-MC-MSX (modification notice, ESE licence): WP19: state port, words SS_BASE+0..+6 (registers) and +8..+27 (wave RAM as eight banks of 32 bytes); see scc_wave.sv.diff
//
// scc_wave.sv
//   Sound generator with wave table
//   Revision 1.00
//
// Copyright (c) 2006 Kazuhiro Tsujikawa (ESE Artists' factory)
// All rights reserved.
//
// Redistribution and use of this source code or any derivative works, are
// permitted provided that the following conditions are met:
//
// 1. Redistributions of source code must retain the above copyright notice,
//    this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
// 3. Redistributions may not be sold, nor may they be used in a commercial
//    product or activity without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
// TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS;
// OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
// WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR
// OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF
// ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//

//  2007/01/31  modified by t.hara
//  2023/05/24  rewriting from VHDL to SystemVerilog, added scc+ mode by Molekula

module scc_wave #(parameter [9:0] SS_BASE = 10'h280)
(
   input                clk,
   input                clkena,
   input                reset,
   input                req,
   output               ack,
   input                wrt,
   input          [7:0] adr,
   input          [7:0] dbo,
   output         [7:0] dbi,
   output signed [14:0] wave,
   input                sccPlusChip,
   input                sccPlusMode,
   input  wire [63:0] SaveStateBus_Din,
   input  wire  [9:0] SaveStateBus_Adr,
   input  wire        SaveStateBus_wren,
   input  wire        SaveStateBus_act,
   output wire [63:0] SaveStateBus_Dout
);

//scc registers
logic [11:0] reg_freq[5];
logic [11:0] reg_per[5];        // period played: reg_freq cut by deform bits 0/1 when written
logic  [3:0] reg_vol[5];
logic  [4:0] reg_ch_sel;
logic  [7:0] reg_mode_sel;

//internal register
// WP19 state port: words SS_BASE+0..+6 the registers below (bit map in docs/handover/m1-state-a1.md), +7 is dev_scc's (scc_mode, scc_plus),
// +8..+27 the wave RAM (160 bytes: word r = addresses 8 r .. 8 r + 7, byte k at bits 8k+7:8k). Not covered: ff_wave_dat, ff_ch_num_dl, ff_mix, ff_wave
// (refilled from the covered state within one pass of the six-step channel counter) and the registered read address iadr_b of wave_ram.
    localparam [9:0] SS_IDX_S0 = SS_BASE + 10'd0;
    wire             ss_hit_S0 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_S0;
    localparam [9:0] SS_IDX_S1 = SS_BASE + 10'd1;
    wire             ss_hit_S1 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_S1;
    localparam [9:0] SS_IDX_S2 = SS_BASE + 10'd2;
    wire             ss_hit_S2 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_S2;
    localparam [9:0] SS_IDX_S3 = SS_BASE + 10'd3;
    wire             ss_hit_S3 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_S3;
    localparam [9:0] SS_IDX_S4 = SS_BASE + 10'd4;
    wire             ss_hit_S4 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_S4;
    localparam [9:0] SS_IDX_S5 = SS_BASE + 10'd5;
    wire             ss_hit_S5 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_S5;
    localparam [9:0] SS_IDX_S6 = SS_BASE + 10'd6;
    wire             ss_hit_S6 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_S6;
localparam [9:0] SS_IDX_RAM = SS_BASE + 10'd8;
wire [63:0] ss_dout_ram;
logic       old_reset;      // WP19: was declared inside the clear block (it is state)
logic  [4:0] ff_wr;             // frequency written: restart the current byte at the next clkena
logic  [4:0] ff_rst;            // ... and deform bit 5: restart the wave
logic  [4:0] ff_ptr[5];
logic  [2:0] ff_ch_num;
logic        ff_req_dl;
logic  [7:0] ff_wave_dat;
logic  [2:0] ff_ch_num_dl;
logic [14:0] ff_mix;
logic [14:0] ff_wave;

assign ack = ff_req_dl;
wire mode = sccPlusMode & sccPlusChip;

// Frequency write: new 12 bit value of the channel and the period it plays. Deform bit 1 keeps
// bits 7-0, bit 0 (without bit 1) bits 11-8 (openMSX SCC::setFreqVol).
wire  [2:0] freq_ch  = adr[3:1] > 3'd4 ? 3'd4 : adr[3:1];
wire [11:0] freq_new = adr[0] ? {dbo[3:0], reg_freq[freq_ch][7:0]} : {reg_freq[freq_ch][11:8], dbo};
wire [11:0] per_new  = reg_mode_sel[1] ? {4'd0, freq_new[7:0]} :
                       reg_mode_sel[0] ? {8'd0, freq_new[11:8]} : freq_new;

wire       access     = req & ~ff_req_dl;
wire       freq_wr    = access & wrt & adr[7:5] == {2'b10, mode} & adr[3:0] < 4'd10;
// Deformation register: SCC E0-FF, SCC+ C0-DF; a read writes FFh (openMSX SCC::readMem)
wire       deform_acc = access & adr[7:5] == {2'b11, ~sccPlusChip};
wire [7:0] deform_new = wrt ? dbo : 8'hFF;
// The rotation restarts when the deformation value changes or bit 5 restarts a wave
// (openMSX deformTimer.advance)
wire       rot_restart = (deform_acc & deform_new != reg_mode_sel) | (freq_wr & reg_mode_sel[5]);

// scc register access
always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S0) reg_freq[0] <= SaveStateBus_Din[11:0];
      if (ss_hit_S0) reg_freq[1] <= SaveStateBus_Din[23:12];
      if (ss_hit_S0) reg_freq[2] <= SaveStateBus_Din[35:24];
      if (ss_hit_S0) reg_freq[3] <= SaveStateBus_Din[47:36];
      if (ss_hit_S0) reg_freq[4] <= SaveStateBus_Din[59:48];
      if (ss_hit_S0) reg_vol[0] <= SaveStateBus_Din[63:60];
      if (ss_hit_S1) reg_per[0] <= SaveStateBus_Din[11:0];
      if (ss_hit_S1) reg_per[1] <= SaveStateBus_Din[23:12];
      if (ss_hit_S1) reg_per[2] <= SaveStateBus_Din[35:24];
      if (ss_hit_S1) reg_per[3] <= SaveStateBus_Din[47:36];
      if (ss_hit_S1) reg_per[4] <= SaveStateBus_Din[59:48];
      if (ss_hit_S1) reg_vol[1] <= SaveStateBus_Din[63:60];
      if (ss_hit_S2) reg_vol[2] <= SaveStateBus_Din[63:60];
      if (ss_hit_S3) reg_vol[3] <= SaveStateBus_Din[63:60];
      if (ss_hit_S4) reg_vol[4] <= SaveStateBus_Din[63:60];
      if (ss_hit_S5) ff_wr <= SaveStateBus_Din[54:50];
      if (ss_hit_S5) ff_rst <= SaveStateBus_Din[59:55];
      if (ss_hit_S6) reg_ch_sel <= SaveStateBus_Din[4:0];
      if (ss_hit_S6) reg_mode_sel <= SaveStateBus_Din[12:5];
      if (ss_hit_S6) ff_req_dl <= SaveStateBus_Din[13];
   end else if (reset) begin
      reg_freq     <= '{12'd0, 12'd0, 12'd0, 12'd0, 12'd0};
      reg_per      <= '{12'd0, 12'd0, 12'd0, 12'd0, 12'd0};
      reg_vol      <= '{ 4'd0,  4'd0,  4'd0,  4'd0,  4'd0};
      reg_ch_sel   <= 5'd0;
      reg_mode_sel <= 8'd0;
      ff_wr        <= 5'd0;
      ff_rst       <= 5'd0;
      ff_req_dl    <= 1'd0;
   end else begin
      if (clkena) begin
         ff_wr  <= 5'd0;
         ff_rst <= 5'd0;
      end
      if (freq_wr) begin
         reg_freq[freq_ch] <= freq_new;
         reg_per[freq_ch]  <= per_new;
         ff_wr[freq_ch]    <= 1'b1;
         ff_rst[freq_ch]   <= reg_mode_sel[5];
      end
      if (access & wrt & adr[7:5] == {2'b10, mode}) begin
         case(adr[3:0])
            4'b1010: begin reg_vol[0] [3:0]  <= dbo[3:0]; end
            4'b1011: begin reg_vol[1] [3:0]  <= dbo[3:0]; end
            4'b1100: begin reg_vol[2] [3:0]  <= dbo[3:0]; end
            4'b1101: begin reg_vol[3] [3:0]  <= dbo[3:0]; end
            4'b1110: begin reg_vol[4] [3:0]  <= dbo[3:0]; end
            4'b1111: begin reg_ch_sel [4:0]  <= dbo[4:0]; end
            default: ;
         endcase
      end
      if (deform_acc) begin
         reg_mode_sel <= deform_new;
      end
      ff_req_dl <= req;
   end
end

// tone generator (openMSX SCC::generateChannels): a step every period + 1 ticks. A period of
// 8 or less holds the channel at its position. A frequency write restarts the current byte.
logic [11:0] ff_cnt[5];
logic  [4:0] ff_new;            // the channel takes a new sample: step or frequency write
always_comb
   for (int i = 0; i < 5; i++) ff_new[i] = clkena & (ff_wr[i] | (reg_per[i] > 12'd8 & ff_cnt[i] == 12'd0));

always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S2) ff_cnt[0] <= SaveStateBus_Din[11:0];
      if (ss_hit_S2) ff_cnt[1] <= SaveStateBus_Din[23:12];
      if (ss_hit_S2) ff_cnt[2] <= SaveStateBus_Din[35:24];
      if (ss_hit_S2) ff_cnt[3] <= SaveStateBus_Din[47:36];
      if (ss_hit_S2) ff_cnt[4] <= SaveStateBus_Din[59:48];
      if (ss_hit_S5) ff_ptr[0] <= SaveStateBus_Din[4:0];
      if (ss_hit_S5) ff_ptr[1] <= SaveStateBus_Din[9:5];
      if (ss_hit_S5) ff_ptr[2] <= SaveStateBus_Din[14:10];
      if (ss_hit_S5) ff_ptr[3] <= SaveStateBus_Din[19:15];
      if (ss_hit_S5) ff_ptr[4] <= SaveStateBus_Din[24:20];
   end else if (reset) begin
      ff_ptr <= '{ 5'd0,  5'd0,  5'd0,  5'd0,  5'd0};
      ff_cnt <= '{12'd0, 12'd0, 12'd0, 12'd0, 12'd0};
   end else if (clkena) begin
      for (int i = 0; i < 5; i++) begin
         if (ff_wr[i]) begin
            ff_cnt[i] <= reg_per[i];
            if (ff_rst[i]) ff_ptr[i] <= 5'd0;
         end else if (reg_per[i] > 12'd8) begin
            if (ff_cnt[i] == 12'd0) begin
               ff_ptr[i] <= ff_ptr[i] + 5'd1;
               ff_cnt[i] <= reg_per[i];
            end else begin
               ff_cnt[i] <= ff_cnt[i] - 12'd1;
            end
         end
      end
   end
end

// Deform bits 7-6 (bit 7 only in the SCC, not the SCC+), openMSX SCC::setDeformRegHelper:
//   00 none, 01 all waves rotate, 10 waves 4-5 rotate, 11 waves 1-3 rotate.
// A rotating wave is write protected, with 11 all are. The rotation shows only to CPU reads
// (openMSX SCC::readWave), the sound is not affected. A wave moves by one every period + 1
// ticks; with 01 wave 4 of the SCC (and the SCC+ in SCC mode) moves at the channel 5 speed.
wire [1:0] rot_mode = {reg_mode_sel[7] & ~sccPlusChip, reg_mode_sel[6]};
wire [4:0] rotate   = rot_mode == 2'b01 ? 5'b11111 : rot_mode == 2'b10 ? 5'b11000 :
                      rot_mode == 2'b11 ? 5'b00111 : 5'b00000;
wire [4:0] wprot    = rot_mode == 2'b11 ? 5'b11111 : rotate;
wire       rot_4at5 = ~mode & reg_mode_sel[7:6] == 2'b01;

logic [11:0] rot_cnt[5];
logic  [4:0] rot_shift[5];
always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S3) rot_cnt[0] <= SaveStateBus_Din[11:0];
      if (ss_hit_S3) rot_cnt[1] <= SaveStateBus_Din[23:12];
      if (ss_hit_S3) rot_cnt[2] <= SaveStateBus_Din[35:24];
      if (ss_hit_S3) rot_cnt[3] <= SaveStateBus_Din[47:36];
      if (ss_hit_S3) rot_cnt[4] <= SaveStateBus_Din[59:48];
      if (ss_hit_S5) rot_shift[0] <= SaveStateBus_Din[29:25];
      if (ss_hit_S5) rot_shift[1] <= SaveStateBus_Din[34:30];
      if (ss_hit_S5) rot_shift[2] <= SaveStateBus_Din[39:35];
      if (ss_hit_S5) rot_shift[3] <= SaveStateBus_Din[44:40];
      if (ss_hit_S5) rot_shift[4] <= SaveStateBus_Din[49:45];
   end else if (reset | rot_restart) begin
      rot_cnt   <= '{12'd0, 12'd0, 12'd0, 12'd0, 12'd0};
      rot_shift <= '{ 5'd0,  5'd0,  5'd0,  5'd0,  5'd0};
   end else if (clkena) begin
      for (int i = 0; i < 5; i++) begin
         if (rot_cnt[i] >= ((i == 3 && rot_4at5) ? reg_per[4] : reg_per[i])) begin
            rot_cnt[i]   <= 12'd0;
            rot_shift[i] <= rot_shift[i] + 5'd1;
         end else begin
            rot_cnt[i]   <= rot_cnt[i] + 12'd1;
         end
      end
   end
end

// wave memory control
assign     dbi             = ram_ce ? ram_dbi : 8'hFF;
wire       ram_ce          = req & (wave5_rd | ram_adr < (mode ? 8'hA0 : 8'h80));
wire       ram_we          = ram_ce & ~ff_req_dl & wrt & ~wprot[ram_wave];
wire [2:0] ff_ch_num_max   = ff_ch_num > 3'd4 ? 3'd4 : ff_ch_num;
wire [7:0] w_wave_adr = {ff_ch_num_max, ff_ptr[ff_ch_num_max]};
// Wave 5 is always its own data, channel 5 plays it. Outside the SCC+ mode a wave 4 write is
// copied to it on the next clock (openMSX SCC::writeWave), the SCC+ in SCC mode reads it at A0-BF.
wire       wave5_rd        = ~wrt & sccPlusChip & ~sccPlusMode & adr[7:5] == 3'b101;
wire [7:0] ram_adr         = wave5_rd ? {3'b100,adr[4:0]} : adr;
wire [2:0] ram_wave        = wave5_rd ? 3'd4 : adr[7:5] > 3'd4 ? 3'd4 : adr[7:5];       // wave of the access
wire [4:0] ram_shift       = ~wrt & rotate[ram_wave] ? rot_shift[ram_wave] : 5'd0;
wire [7:0] ram_adr_rot     = {ram_adr[7:5], ram_adr[4:0] + ram_shift};

logic       copy_wr;
logic [7:0] copy_adr, copy_dat;
always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S6) copy_wr <= SaveStateBus_Din[14];
      if (ss_hit_S6) copy_adr <= SaveStateBus_Din[22:15];
      if (ss_hit_S6) copy_dat <= SaveStateBus_Din[30:23];
   end else begin
      copy_wr  <= ~reset & ram_we & ~mode & ram_adr[7:5] == 3'd3;
      copy_adr <= {3'b100, ram_adr[4:0]};
      copy_dat <= dbo;
   end
end

// Channel output latch (openMSX out[]): wave x volume is taken when the channel takes a new
// sample (ff_new). A volume change or a write to the sample being played waits for it; a
// disabled channel outputs 0 and stays silent after enabling until its next sample.
// lat_req is taken with the wave address (ff_ch_num) and follows the data (ff_lat2).
logic  [4:0] lat_req;
logic        ff_lat1, ff_lat2;
logic signed [11:0] out_mul[5];

always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S6) lat_req <= SaveStateBus_Din[35:31];
      if (ss_hit_S6) ff_lat1 <= SaveStateBus_Din[36];
      if (ss_hit_S6) ff_lat2 <= SaveStateBus_Din[37];
   end else if (reset) begin
      lat_req <= 5'd0;
      ff_lat1 <= 1'b0;
      ff_lat2 <= 1'b0;
   end else begin
      for (int i = 0; i < 5; i++)
         if (ff_new[i])                lat_req[i] <= 1'b1;
         else if (ff_ch_num == 3'(i))  lat_req[i] <= 1'b0;
      ff_lat1 <= ff_ch_num <= 3'd4 ? lat_req[ff_ch_num] : 1'b0;
      ff_lat2 <= ff_lat1;
   end
end

// delay signal
always @(posedge clk) begin
   if (reset) begin
      ff_wave_dat   <= 8'd0;
      ff_ch_num_dl  <= 3'd0;
   end else begin
      ff_wave_dat   <= wave_dbi;
      ff_ch_num_dl  <= ff_ch_num;
   end
end

wire [2:0] ff_ch_num_dl_sel = ff_ch_num_dl - 3'd1;
wire       w_sel_ok         = ff_ch_num_dl_sel <= 3'd4;
wire [2:0] w_sel            = w_sel_ok ? ff_ch_num_dl_sel : 3'd0;
wire       w_ch_bit         = w_sel_ok & reg_ch_sel[w_sel];
wire [3:0] w_ch_vol         = reg_vol[w_sel];
wire signed [11:0] w_out    = ~w_ch_bit ? 12'sd0 : ff_lat2 ? w_mul : out_mul[w_sel];

always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S4) out_mul[0] <= SaveStateBus_Din[11:0];
      if (ss_hit_S4) out_mul[1] <= SaveStateBus_Din[23:12];
      if (ss_hit_S4) out_mul[2] <= SaveStateBus_Din[35:24];
      if (ss_hit_S4) out_mul[3] <= SaveStateBus_Din[47:36];
      if (ss_hit_S4) out_mul[4] <= SaveStateBus_Din[59:48];
   end else if (reset)
      out_mul <= '{12'sd0, 12'sd0, 12'sd0, 12'sd0, 12'sd0};
   else if (w_sel_ok)
      if (~w_ch_bit)    out_mul[w_sel] <= 12'sd0;
      else if (ff_lat2) out_mul[w_sel] <= w_mul;
end


always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S6) ff_ch_num <= SaveStateBus_Din[40:38];
   end else if (reset) 
      ff_ch_num <= 3'd0;
   else 
      if (ff_ch_num == 3'd5)
         ff_ch_num <= 3'd0;
      else
         ff_ch_num <= ff_ch_num + 3'd1;
end

// mixer
always @(posedge clk) begin
   if (reset)
      ff_mix <= 15'd0;
   else
      if (ff_ch_num_dl == 3'd0)
         ff_mix <= 15'd0;
      else
         ff_mix <= {w_out[11], w_out[11], w_out[11], w_out} + ff_mix;
end

// wave out
always @(posedge clk) begin
   if (reset)
      ff_wave <= 15'd0;
   else
      if (ff_ch_num_dl == 3'd0)
         ff_wave <= ff_mix;
end

assign wave = ff_wave;

// Clear waveform ram
logic [7:0] clear_cnt;
logic       clear_wr;
logic       clear_wave;
always @(posedge clk) begin
   if (SaveStateBus_act) begin
      if (ss_hit_S6) clear_cnt <= SaveStateBus_Din[48:41];
      if (ss_hit_S6) clear_wr <= SaveStateBus_Din[49];
      if (ss_hit_S6) clear_wave <= SaveStateBus_Din[50];
      if (ss_hit_S6) old_reset <= SaveStateBus_Din[51];
   end else begin
   clear_wr <= 1'b0;
   if (clear_wr) clear_cnt <= clear_cnt - 8'b1;
   if (reset & ~old_reset) begin
      clear_cnt <= 8'h9F;
      clear_wave <= 1'b1;
   end
   else
      if (~clear_wr)
         if (clear_cnt != 8'hFF)
            clear_wr <= 1'b1;
         else 
            clear_wave <= 1'b0;
   old_reset <= reset;
   end
end

wire [7:0] wave_dbi, ram_dbi;
wave_ram #(.SS_IDX(SS_IDX_RAM)) wavemem
(
   .adr_a(clear_wave ? clear_cnt : copy_wr ? copy_adr : ram_adr_rot),
   .adr_b(w_wave_adr), 
   .clk(clk),
   .we_a(clear_wave ? clear_wr : ram_we | copy_wr),
   .data_a(clear_wave ? 8'hFF : copy_wr ? copy_dat : dbo),
   .q_a(ram_dbi),
   .q_b(wave_dbi),
   .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren),
   .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_ram)
);

// WP19: read side
    wire [63:0] ss_wS0 = {reg_vol[0], reg_freq[4], reg_freq[3], reg_freq[2], reg_freq[1], reg_freq[0]};
    wire [63:0] ss_wS1 = {reg_vol[1], reg_per[4], reg_per[3], reg_per[2], reg_per[1], reg_per[0]};
    wire [63:0] ss_wS2 = {reg_vol[2], ff_cnt[4], ff_cnt[3], ff_cnt[2], ff_cnt[1], ff_cnt[0]};
    wire [63:0] ss_wS3 = {reg_vol[3], rot_cnt[4], rot_cnt[3], rot_cnt[2], rot_cnt[1], rot_cnt[0]};
    wire [63:0] ss_wS4 = {reg_vol[4], out_mul[4], out_mul[3], out_mul[2], out_mul[1], out_mul[0]};
    wire [63:0] ss_wS5 = {4'd0, ff_rst, ff_wr, rot_shift[4], rot_shift[3], rot_shift[2], rot_shift[1], rot_shift[0], ff_ptr[4], ff_ptr[3], ff_ptr[2], ff_ptr[1], ff_ptr[0]};
    wire [63:0] ss_wS6 = {12'd0, old_reset, clear_wave, clear_wr, clear_cnt, ff_ch_num, ff_lat2, ff_lat1, lat_req, copy_dat, copy_adr, copy_wr, ff_req_dl, reg_mode_sel, reg_ch_sel};
    wire [63:0] ss_dout_S = (SaveStateBus_Adr == SS_IDX_S0) ? ss_wS0 :
        (SaveStateBus_Adr == SS_IDX_S1) ? ss_wS1 :
        (SaveStateBus_Adr == SS_IDX_S2) ? ss_wS2 :
        (SaveStateBus_Adr == SS_IDX_S3) ? ss_wS3 :
        (SaveStateBus_Adr == SS_IDX_S4) ? ss_wS4 :
        (SaveStateBus_Adr == SS_IDX_S5) ? ss_wS5 :
        (SaveStateBus_Adr == SS_IDX_S6) ? ss_wS6 :
        64'd0;
assign SaveStateBus_Dout = ss_dout_S | ss_dout_ram;

wire signed [11:0] w_mul;
scc_wave_mul u_mul
(
   .a(ff_wave_dat),
   .b(w_ch_vol),
   .c(w_mul)
);
endmodule

module wave_ram #(parameter [9:0] SS_IDX = 10'h288)
(
   input  [7:0] adr_a,
   input  [7:0] adr_b,
   input        clk,
   input        we_a,
   input  [7:0] data_a,
   output [7:0] q_a,
   output [7:0] q_b,
   input  logic [63:0] SaveStateBus_Din,
   input  logic  [9:0] SaveStateBus_Adr,
   input  logic        SaveStateBus_wren,
   input  logic        SaveStateBus_act,
   output logic [63:0] SaveStateBus_Dout
);

// WP19: the 256 bytes as eight banks of 32 (bank k = addresses with adr[2:0] == k, row = adr[7:3]), so that one state word (8 bytes)
// is one row of all eight banks. A bank is a distributed RAM with one write address and two read addresses, as the former single array.
// The row of port A is the state row while SaveStateBus_Adr names one of the 20 RAM words (the machine is held then; the app parks the
// bus address outside the range, 0x3FF, when it lets the machine run): the same read serves the state read and the state write.
// A machine write (we_a) is ignored while act is high. Only rows 0..19 (addresses 0..159) are state: the SCC and SCC+ use nothing above 0x9F.
logic [7:0] iadr_b;
wire        ss_sel = SaveStateBus_Adr >= SS_IDX && SaveStateBus_Adr < SS_IDX + 10'd20;
wire  [4:0] ss_row = 5'(SaveStateBus_Adr - SS_IDX);
wire  [4:0] row_a  = ss_sel ? ss_row : adr_a[7:3];
wire  [7:0] bq_a[8], bq_b[8];

genvar k;
generate
   for (k = 0; k < 8; k++) begin : bank
      logic [7:0] mem[32];
      always @(posedge clk) begin
         if (SaveStateBus_act) begin
            if (SaveStateBus_wren && ss_sel) mem[row_a] <= SaveStateBus_Din[8*k +: 8];
         end
         else if (we_a && adr_a[2:0] == 3'(k)) mem[row_a] <= data_a;
      end
      assign bq_a[k] = mem[row_a];
      assign bq_b[k] = mem[iadr_b[7:3]];
   end
endgenerate

always @(posedge clk) iadr_b <= adr_b;

assign q_a = bq_a[adr_a[2:0]];
assign q_b = bq_b[iadr_b[2:0]];
assign SaveStateBus_Dout = ss_sel ? {bq_a[7], bq_a[6], bq_a[5], bq_a[4], bq_a[3], bq_a[2], bq_a[1], bq_a[0]} : 64'd0;
endmodule

module scc_wave_mul
(
   input  signed  [7:0] a,
   input          [3:0] b,
   output signed [11:0] c
);

// The SCC drops the lower 4 bits of each channel before adding them (openMSX SCC.cc, measured)
wire signed [12:0] w_mul = a * signed'({1'b0,b});
assign c = {w_mul[11:4], 4'b0000};
endmodule