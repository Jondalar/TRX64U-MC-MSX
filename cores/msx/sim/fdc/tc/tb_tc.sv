// SPDX-License-Identifier: GPL-3.0-only
// The equivalence bench of WP-R4b (docs/specs/msx-architecture.md 9.2): the vendored TC chain (dev_TC8566AF + tc8566af + fdd + the HPS sector protocol, here a model of hps_io) beside msx_tcface
// (+ a model of the sector window of msx_secbuf), both on the same CPU bus, each with its own image of 2 drives made by the same function. tb_tc.cpp runs one script against A, then
// the same against B, and compares what the Z80 sees (status, data, results) and the images. Nothing here is part of the core.
module tb_tc #(parameter int SYSCLK = 21477270) (
   input             clk,
   input             reset,
   // the CPU bus (shared); sel_b picks the controller addressed
   input      [15:0] addr,
   input       [7:0] wdata,
   input             rd,
   input             wr,
   input             sel_b,
   output      [7:0] rdata,
   // media: 0 none, 1 720K, 2 640K, 3 360K, 4 320K
   input       [2:0] geo0,
   input       [2:0] geo1,
   input       [1:0] ro,
   input             mount,              // level: both images (re)mounted
   // controls (the bench must turn red for each): [0] B flips a byte of every sector it loads, [1] B drops its stores, [2] B's image starts different
   input       [7:0] ctl,
   input             cmp_go,
   output reg [31:0] img_diff,
   output reg        cmp_done,
   output            busy_a,
   output            busy_b,
   output reg [31:0] b_loads,
   output reg [31:0] b_stores
);
   localparam int IMG = 737280;

   function automatic logic [63:0] size_of(input logic [2:0] g);
      case (g)
         3'd1: return 64'd737280;
         3'd2: return 64'd655360;
         3'd3: return 64'd368640;
         3'd4: return 64'd327680;
         default: return 64'd0;
      endcase
   endfunction
   function automatic logic [7:0] pat(input logic d, input int i);
      logic [31:0] x;
      x = 32'(i) * 32'h9E3779B1 + (d ? 32'h7F4A7C15 : 32'h1234567);
      return x[27:20] ^ x[11:4];
   endfunction

   logic [7:0] imgA [2][IMG];
   logic [7:0] imgB [2][IMG];
   initial begin
      for (int d = 0; d < 2; d++)
         for (int i = 0; i < IMG; i++) begin
            imgA[d][i] = pat(1'(d), i);
            imgB[d][i] = pat(1'(d), i);
         end
      imgB[0][1000] = imgB[0][1000] ^ (ctl[2] ? 8'h01 : 8'h00);
   end

   // ---- the bus
   cpu_bus_if ba (.clk(clk), .reset(reset));
   cpu_bus_if bb (.clk(clk), .reset(reset));
   assign ba.mreq = 1'b1;  assign ba.iorq = 1'b0; assign ba.rd = rd; assign ba.wr = wr; assign ba.m1 = 1'b0; assign ba.halt = 1'b0; assign ba.rfsh = 1'b0;
   assign ba.addr = addr;  assign ba.data = wdata; assign ba.req = rd | wr; assign ba.int_rq = 1'b0;
   assign bb.mreq = 1'b1;  assign bb.iorq = 1'b0; assign bb.rd = rd; assign bb.wr = wr; assign bb.m1 = 1'b0; assign bb.halt = 1'b0; assign bb.rfsh = 1'b0;
   assign bb.addr = addr;  assign bb.data = wdata; assign bb.req = rd | wr; assign bb.int_rq = 1'b0;
   MSX::block_info_t bi;
   assign bi = '0;

   // ---- A: the vendored chain
   FDD_if fa ();
   block_device_if bd [2] ();
   wire [7:0] da; wire oa;
   dev_TC8566AF #(.sysCLK(SYSCLK)) dut_a (.cpu_bus(ba), .block_info(bi), .model(2'd2), .twoside(1'b1), .FDD_bus(fa), .cs(!sel_b), .data(da), .data_oe_rq(oa));
   fdd #(.sysCLK(SYSCLK), .ID("FDD0")) fdd_a (.clk(clk), .reset(reset), .FDD_bus(fa), .block_device(bd), .drive_ds(2'b11), .need_motor(1'b1), .motor_off_ms(16'd0));
   assign busy_a = fa.BUSY;

   // image state of the two drives as the HPS reports it
   logic [1:0] mounted_q;
   always_ff @(posedge clk) mounted_q <= {2{mount}};
   assign bd[0].img_size = size_of(geo0);  assign bd[1].img_size = size_of(geo1);
   assign bd[0].img_readonly = ro[0];      assign bd[1].img_readonly = ro[1];
   assign bd[0].img_mounted = mounted_q[0]; assign bd[1].img_mounted = mounted_q[1];

   // the HPS sector protocol (hps_io): a read request is acknowledged and streamed, a write request is acknowledged and read back
   logic        h_busy, h_isrd, h_drv, h_ackq;
   logic [31:0] h_lba;
   logic [5:0]  h_cnt;
   logic [4:0]  h_wait;
   logic [22:0] h_n, h_end;
   logic        h_buff_wr;
   logic [13:0] h_addr;
   logic [7:0]  h_dout;
   logic [1:0]  h_pw;                  // pipeline of the write read-back (address -> data two edges later)
   logic [22:0] h_n1, h_n2;
   assign bd[0].ack = h_ackq && !h_drv;  assign bd[1].ack = h_ackq && h_drv;
   assign bd[0].buff_wr = h_buff_wr;     assign bd[1].buff_wr = h_buff_wr;
   assign bd[0].buff_addr = h_addr;      assign bd[1].buff_addr = h_addr;
   assign bd[0].buff_dout = h_dout;      assign bd[1].buff_dout = h_dout;
   wire [7:0] h_din = bd[0].buff_din;
   logic h_issue;
   always_ff @(posedge clk) begin
      h_buff_wr <= 1'b0;
      h_issue = 1'b0;
      if (reset) begin
         h_busy <= 1'b0; h_ackq <= 1'b0;
      end else if (!h_busy) begin
         if (bd[0].rd || bd[1].rd || bd[0].wr || bd[1].wr) begin
            h_busy <= 1'b1;
            h_isrd <= bd[0].rd || bd[1].rd;
            h_drv  <= bd[1].rd || bd[1].wr;
            h_lba  <= (bd[1].rd || bd[1].wr) ? bd[1].lba : bd[0].lba;
            h_cnt  <= ((bd[1].rd || bd[1].wr) ? bd[1].blk_cnt : bd[0].blk_cnt) + 6'd1;
            h_wait <= 5'd12;
            h_n    <= '0;
         end
      end else if (h_wait != 0) begin
         h_wait <= h_wait - 5'd1;
         if (h_wait == 5'd1) begin
            h_ackq <= 1'b1;
            h_end  <= {h_cnt, 9'd0};
         end
      end else if (h_ackq) begin
         if (h_n < h_end) begin
            h_addr <= 14'(h_n);
            if (h_isrd) begin
               h_dout    <= h_drv ? imgA[1][int'(h_lba) * 512 + int'(h_n)] : imgA[0][int'(h_lba) * 512 + int'(h_n)];
               h_buff_wr <= 1'b1;
            end else begin
               h_issue = 1'b1;
            end
            h_n1 <= h_n;
            h_n  <= h_n + 23'd1;
         end else if (!h_pw[0] && !h_pw[1]) begin
            h_ackq <= 1'b0;
            h_busy <= 1'b0;
         end
         if (h_pw[1]) imgA[h_drv][int'(h_lba) * 512 + int'(h_n2)] <= h_din;
      end
      h_pw <= {h_pw[0], h_issue};
      h_n2 <= h_n1;
   end

   // ---- B: msx_tcface and a model of msx_secbuf's sector port, time base and media (the page model: RD loads a sector into the page, WR gives a page that the face fills, CM stores it)
   wire [1:0] d_present = {geo1 != 3'd0, geo0 != 3'd0};
   wire [1:0] d_ds      = {geo1 == 3'd1 || geo1 == 3'd2, geo0 == 3'd1 || geo0 == 3'd2};
   wire [1:0] d_spt8    = {geo1 == 3'd2 || geo1 == 3'd4, geo0 == 3'd2 || geo0 == 3'd4};
   logic [1:0] d_gen = 2'b00;
   logic       mount_q = 1'b0;
   always_ff @(posedge clk) begin
      mount_q <= mount;
      if (mount && !mount_q) d_gen <= ~d_gen;                     // every mount event toggles it
   end
   // the time base of msx_secbuf (phase accumulators of clockEnabler; rotation 200 ms; index window 4 ms)
   localparam int W = $clog2(SYSCLK + 1);
   localparam int ROT = SYSCLK / 5;
   localparam int INDEX_LEN = ROT / 50;
   logic [W-1:0] acc_ms = '0, acc_b = '0;
   logic [$clog2(ROT)-1:0] angle = '0;
   wire  [W-1:0] wrap_ms = W'(SYSCLK - 1000), wrap_b = W'(SYSCLK - 31250);
   wire t_ms = acc_ms >= wrap_ms, t_byte = acc_b >= wrap_b;
   wire t_rot0 = angle == '0, t_idxw = angle < ($clog2(ROT))'(INDEX_LEN);
   always_ff @(posedge clk) begin
      acc_ms <= t_ms ? acc_ms - wrap_ms : acc_ms + W'(1000);
      acc_b  <= t_byte ? acc_b - wrap_b : acc_b + W'(31250);
      angle  <= angle == ($clog2(ROT))'(ROT - 1) ? '0 : angle + 1'b1;
   end

   wire [7:0] db; wire ob;
   wire        f_req, f_drv, f_we;
   wire  [1:0] f_op;
   wire [11:0] f_lba;
   wire  [8:0] f_ra, f_wa;
   wire  [7:0] f_wd;
   logic [7:0] win [512];
   logic [7:0] f_rq;
   logic       f_ack = 1'b0;
   logic [3:0] s_wait;
   logic       s_pend;
   logic       w_drv;
   logic [11:0] w_lba;
   wire motor_b;
   msx_tcface #(.sysCLK(SYSCLK)) dut_b (
      .cpu_bus(bb), .block_info(bi), .model(2'd2), .twoside(1'b1), .cs(sel_b), .data(db), .data_oe_rq(ob),
      .t_ms(t_ms), .t_byte(t_byte), .t_rot0(t_rot0), .t_idxw(t_idxw),
      .d_present(d_present), .d_ds(d_ds), .d_spt8(d_spt8), .d_ro(ro), .d_gen(d_gen),
      .f_req(f_req), .f_op(f_op), .f_drv(f_drv), .f_lba(f_lba), .f_ack(f_ack), .f_ra(f_ra), .f_rq(f_rq), .f_we(f_we), .f_wa(f_wa), .f_wd(f_wd),
      .busy(busy_b), .motor_led(motor_b),
      .SaveStateBus_Din(64'd0), .SaveStateBus_Adr(10'd0), .SaveStateBus_wren(1'b0), .SaveStateBus_act(1'b0), .SaveStateBus_Dout());
   always_ff @(posedge clk) begin
      f_rq <= win[f_ra];
      if (f_we) win[f_wa] <= f_wd;
      if (reset) begin f_ack <= 1'b0; s_pend <= 1'b0; b_loads <= '0; b_stores <= '0; end
      else if (!f_req) begin f_ack <= 1'b0; s_pend <= 1'b0; end
      else if (!f_ack && !s_pend) begin s_pend <= 1'b1; s_wait <= 4'd9; end            // a request is taken, answered after a few clocks
      else if (s_pend) begin
         if (s_wait != 0) s_wait <= s_wait - 4'd1;
         else begin
            s_pend <= 1'b0;
            f_ack  <= 1'b1;
            case (f_op)
               2'd0: begin
                  b_loads <= b_loads + 32'd1;
                  for (int k = 0; k < 512; k++) win[k] <= imgB[f_drv][int'(f_lba) * 512 + k] ^ ((ctl[0] && k == 7) ? 8'h5A : 8'h00);
               end
               2'd1: begin w_drv <= f_drv; w_lba <= f_lba; end
               default: begin
                  b_stores <= b_stores + 32'd1;
                  if (!ctl[1]) for (int k = 0; k < 512; k++) imgB[w_drv][int'(w_lba) * 512 + k] <= win[k];
               end
            endcase
         end
      end
   end

   assign rdata = sel_b ? (ob ? db : 8'hFF) : (oa ? da : 8'hFF);

   // ---- the image compare (A against B), on demand
   int acc;
   always @(posedge clk) begin
      cmp_done <= 1'b0;
      if (cmp_go) begin
         acc = 0;
         for (int d = 0; d < 2; d++)
            for (int i = 0; i < IMG; i++)
               if (imgA[d][i] != imgB[d][i]) acc = acc + 1;
         img_diff <= 32'(acc);
         cmp_done <= 1'b1;
      end
   end
endmodule
