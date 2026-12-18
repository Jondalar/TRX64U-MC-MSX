// SPDX-License-Identifier: GPL-3.0-or-later
// WP-R4a equivalence bench (docs/specs/msx-architecture.md 9.2): the vendored (patched, N4) dev_WD2793 + fdd on a .DSK, behind a model of hps_io's sd_* service,
// against msx_wdface + msx_secbuf behind a model of the app (the base's sector mailbox, the DDR2 staging sector, the hub). Both get the same script (gen.py)
// from a CPU model that drives the Z80 bus; each logs every read and every byte; run.sh compares the logs (values equal, times within a tolerance) and the images.
// Plusargs: +script=<file> +log=<file> +img=<file: the image's initial bytes, hex per line> +dump=<file: the image at the end> +style=<0..6> +kind=<0 ref, 1 new> +ro=<0/1>
`timescale 1ns / 1ps
module tb_fdc;
    int kind, style, ro;
    string script, logf, imgf, dumpf;
    initial begin
        if (!$value$plusargs("kind=%d", kind)) kind = 0;
        if (!$value$plusargs("style=%d", style)) style = 0;
        if (!$value$plusargs("ro=%d", ro)) ro = 0;
        if (!$value$plusargs("script=%s", script)) $fatal(1, "+script");
        if (!$value$plusargs("log=%s", logf)) $fatal(1, "+log");
        if (!$value$plusargs("img=%s", imgf)) $fatal(1, "+img");
        if (!$value$plusargs("dump=%s", dumpf)) dumpf = "";
    end

    logic clk = 0, ui_clk = 0, cpu_clk = 0, reset = 1;
    always #23.28 clk = ~clk;          // 21.477 MHz
    always #6.67 ui_clk = ~ui_clk;     // 75 MHz
    always #5 cpu_clk = ~cpu_clk;      // 100 MHz

    // ---- the Z80 bus
    logic [15:0] addr = 16'h7FF8;
    logic [7:0]  wdata = 8'd0;
    logic        mreq = 0, rd = 0, wr = 0, req = 0;
    wire  [7:0]  rdata_ref, rdata_new;
    wire         oe_ref, oe_new;
    wire  [7:0]  rdata = kind == 0 ? rdata_ref : rdata_new;
    wire         oe    = kind == 0 ? oe_ref : oe_new;
    wire         busy_new, busy_ref;

    // the machine definition: param = style[1:0] | style[2]<<6
    wire [7:0] param = {1'b0, style[2], 4'd0, style[1:0]} | 8'h00;

    // ================================================================ reference: dev_WD2793 + fdd + the hps model (module ref_side)
    logic dump_ref = 0, dump_new = 0;
    ref_side u_ref (.clk(clk), .reset(reset), .addr(addr), .wdata(wdata), .mreq(mreq), .rd(rd), .wr(wr), .req(req), .param(param), .rdata(rdata_ref), .oe(oe_ref), .busy(busy_ref),
                    .ro(ro != 0), .imgf(imgf), .dumpf(dumpf), .dump_now(dump_ref));

    // ================================================================ new: msx_wdface + msx_secbuf + the app model
    wire t_ms, t_byte, t_rot0, t_idxw;
    wire [1:0] d_present, d_ds, d_spt8, d_ro, d_gen;
    wire sp_req, sp_ack, sp_drv, sp_we; wire [1:0] sp_op; wire [11:0] sp_lba; wire [8:0] sp_ra, sp_wa; wire [7:0] sp_rq, sp_wd;
    wire h_req, h_we, h_done; wire [22:0] h_line; wire [127:0] h_wdata, h_rdata; wire [15:0] h_mask;
    logic dk_we = 0, dk_re = 0; logic [5:0] fw_addr = 0; logic [7:0] fw_wdata = 0; wire [7:0] dk_rdata;
    msx_secbuf sb (.clk(clk), .clk_free(clk), .rst_free(reset), .t_ms(t_ms), .t_byte(t_byte), .t_rot0(t_rot0), .t_idxw(t_idxw), .fdd_en(2'b11),
        .d_present(d_present), .d_ds(d_ds), .d_spt8(d_spt8), .d_ro(d_ro), .d_gen(d_gen),
        .f_req(sp_req), .f_op(sp_op), .f_drv(sp_drv), .f_lba(sp_lba), .f_ack(sp_ack), .f_ra(sp_ra), .f_rq(sp_rq), .f_we(sp_we), .f_wa(sp_wa), .f_wd(sp_wd),
        .cpu_clk(cpu_clk), .dk_we(dk_we), .dk_re(dk_re), .fw_addr(fw_addr), .fw_wdata(fw_wdata), .dk_rdata(dk_rdata),
        .ui_clk(ui_clk), .ui_rst(reset), .sb_req(h_req), .sb_we(h_we), .sb_line(h_line), .sb_wdata(h_wdata), .sb_mask(h_mask), .sb_done(h_done), .sb_rdata(h_rdata));
    msx_wdface face (.clk(clk), .reset(reset), .mreq(mreq), .req(req), .rd(rd), .wr(wr), .addr(addr), .din(wdata), .cs(1'b1), .param(param), .data(rdata_new), .data_oe_rq(oe_new),
        .busy(busy_new), .motor_on(), .t_ms(t_ms), .t_byte(t_byte), .t_rot0(t_rot0), .t_idxw(t_idxw), .d_present(d_present), .d_ds(d_ds), .d_spt8(d_spt8), .d_ro(d_ro), .d_gen(d_gen),
        .sp_req(sp_req), .sp_op(sp_op), .sp_drv(sp_drv), .sp_lba(sp_lba), .sp_ack(sp_ack), .sp_ra(sp_ra), .sp_rq(sp_rq), .sp_we(sp_we), .sp_wa(sp_wa), .sp_wd(sp_wd),
        .SaveStateBus_Din(64'd0), .SaveStateBus_Adr(10'd0), .SaveStateBus_wren(1'b0), .SaveStateBus_act(1'b0), .SaveStateBus_Dout());

    // the hub model: 64 KiB region, a line a request, answered after a few ui clocks
    logic [127:0] region [0:4095];
    logic [2:0] hs = 0; logic [11:0] hl; logic hw; logic [127:0] hd;
    assign h_done = hs == 3'd2;
    assign h_rdata = region[hl];
    always_ff @(posedge ui_clk) begin
        case (hs)
            0: if (h_req) begin hl <= 12'(h_line - 23'h1B1000); hw <= h_we; hd <= h_wdata; hs <= 3'd1; end
            1: hs <= 3'd2;
            2: begin if (hw) region[hl] <= hd; hs <= 0; end
            default: hs <= 0;
        endcase
    end

    // the app model: the image, the mount registers, the mailbox
    byte img [0:737279];
    task automatic dkw(input [5:0] a, input [7:0] d);
        @(posedge cpu_clk); fw_addr <= a; fw_wdata <= d; dk_we <= 1; @(posedge cpu_clk); dk_we <= 0;
    endtask
    task automatic dkr(input [5:0] a, output [7:0] d);
        @(posedge cpu_clk); fw_addr <= a; dk_re <= 1; @(posedge cpu_clk); dk_re <= 0; @(posedge cpu_clk); @(posedge cpu_clk); d = dk_rdata;
    endtask
    bit app_up = 0;
    initial if (kind == 1) begin : app
        int fd; string l; int n;
        logic [7:0] st, b; logic [31:0] lba; bit wrq; bit unit;
        // image from file: hex bytes, 32 a line
        fd = $fopen(imgf, "r"); n = 0;
        while (!$feof(fd) && n < 737280) begin int c; c = $fscanf(fd, "%h", b); if (c == 1) begin img[n] = b; n++; end else break; end
        $fclose(fd);
        #200000;
        dkw(6'h04, 8'(1440)); dkw(6'h05, 8'(1440 >> 8)); dkw(6'h06, 0); dkw(6'h07, 0);
        dkw(6'h01, ro != 0); dkw(6'h00, 1);
        app_up = 1;
        forever begin
            dkr(6'h14, st);
            if (st[0]) begin
                wrq = st[1]; unit = st[2];
                lba = 0; for (int i = 0; i < 4; i++) begin dkr(6'h18 + 6'(i), b); lba |= 32'(b) << (8 * i); end
                if (wrq) begin for (int i = 0; i < 32; i++) for (int k = 0; k < 16; k++) img[lba * 512 + i * 16 + k] = region[i][8 * k +: 8]; end
                else     begin for (int i = 0; i < 32; i++) begin logic [127:0] w; for (int k = 0; k < 16; k++) w[8 * k +: 8] = img[lba * 512 + i * 16 + k]; region[i] = w; end end
                #3000;                                          // the app's file access
                dkw(6'h1C, st & 8'hF0);
            end else #2000;
        end
    end

    // ================================================================ the CPU model: the script
    int fdc, fl; string cmd; int t0;
    function automatic [15:0] abase();
        case (style) 1: return 16'h3F80; 5: return 16'h3FF0; default: return 16'h7FF8; endcase
    endfunction
    function automatic [2:0] irqa();
        case (style) 0, 2, 5: return 3'd7; default: return 3'd4; endcase
    endfunction
    task automatic busw(input [2:0] a, input [7:0] d);
        @(posedge clk); addr <= abase() | a; wdata <= d; mreq <= 1; req <= 1; wr <= 1; repeat (8) @(posedge clk); wr <= 0; req <= 0; mreq <= 0; repeat (4) @(posedge clk);
    endtask
    task automatic busr(input [2:0] a, output [7:0] d);
        @(posedge clk); addr <= abase() | a; mreq <= 1; rd <= 1; repeat (6) @(posedge clk); d = oe ? rdata : 8'hFF; repeat (2) @(posedge clk); rd <= 0; mreq <= 0; repeat (4) @(posedge clk);
    endtask
    task automatic logl(input string what, input int v);
        $fdisplay(fl, "%0d %s %0d", ($time - t0) / 1000, what, v);
    endtask
    task automatic setup(input int drive, input int side, input int motor);
        case (style)
            0, 2: begin busw(4, side); busw(5, (motor << 7) | drive); end
            1, 4: busw(4, (motor << 3) | (side << 2) | (drive + 1));
            3:    busw(4, (motor << 3) | (side << 2) | drive);
            5:    begin busw(4, (motor << 1) | side); busw(5, drive); end
            6:    busw(4, (motor ? (drive ? 8'h02 : 8'h01) : 0) | (drive << 2) | (side << 3));
        endcase
    endtask
    initial begin : cpu
        int fs, a, d, n, seed, to; logic [7:0] v, s2; string w; int c;
        if (kind == 0) begin end
        reset = 1; #1000; repeat (10) @(posedge clk); reset = 0;
        if (kind == 1) wait (app_up);
        fl = $fopen(logf, "w"); t0 = $time;
        fs = $fopen(script, "r");
        while (!$feof(fs)) begin
            c = $fscanf(fs, "%s", w);
            if (c != 1) break;
            case (w)
                "W":     begin c = $fscanf(fs, "%d %h", a, d); busw(3'(a), 8'(d)); end
                "R":     begin c = $fscanf(fs, "%d", a); busr(3'(a), v); logl($sformatf("R%0d", a), v); end
                "RI":    begin busr(irqa(), v); logl("RI", v & 8'hC0); end
                "SETUP": begin c = $fscanf(fs, "%d %d %d", a, d, n); setup(a, d, n); end
                "WAIT":  begin                               // until the busy bit falls, at most N ms
                            c = $fscanf(fs, "%d", to);
                            repeat (to) begin busr(0, v); if (!v[0]) break; #1000000; end
                            busr(0, v); logl("WAIT", v);
                         end
                "RD":    begin c = $fscanf(fs, "%d", n);       // n bytes through DRQ, polled at the status
                            for (int i = 0; i < n; i++) begin
                                to = 0; do begin busr(0, v); to++; end while (!v[1] && v[0] && to < 2000);
                                if (!v[1]) begin logl("RDEND", v); break; end
                                busr(3, s2); logl("D", s2);
                            end
                            busr(0, v); logl("RDS", v);
                         end
                "WRB":   begin c = $fscanf(fs, "%d %d", n, seed);   // n bytes through DRQ, byte i = (seed + i * 7) & ff, an F7 as a plain byte is not generated
                            for (int i = 0; i < n; i++) begin
                                to = 0; do begin busr(0, v); to++; end while (!v[1] && v[0] && to < 2000);
                                if (!v[1]) begin logl("WREND", v); break; end
                                busw(3, 8'((seed + i * 7) & 255));
                            end
                         end
                "WRX":   begin c = $fscanf(fs, "%h %d", d, n);      // the byte d, n times, through DRQ (a track stream)
                            for (int i = 0; i < n; i++) begin
                                to = 0; do begin busr(0, v); to++; end while (!v[1] && v[0] && to < 2000);
                                if (!v[1]) begin logl("WREND", v); break; end
                                busw(3, 8'(d));
                            end
                         end
                "DELAY": begin c = $fscanf(fs, "%d", n); #(n * 1000); end
                default: $fatal(1, "script: %s", w);
            endcase
        end
        logl("END", 0);
        $fclose(fl);
        if (dumpf != "") begin dump_ref = (kind == 0); dump_new = (kind == 1); #100000; end
        if (kind == 1 && dumpf != "") begin int fo; fo = $fopen(dumpf, "w"); for (int i = 0; i < 737280; i++) $fdisplay(fo, "%02x", img[i]); $fclose(fo); end
        #10000; $finish;
    end
endmodule

// the reference side: the vendored controller and drive, a model of hps_io's sector service on the two drives
module ref_side (
    input logic clk, input logic reset, input logic [15:0] addr, input logic [7:0] wdata, input logic mreq, input logic rd, input logic wr, input logic req,
    input logic [7:0] param, output logic [7:0] rdata, output logic oe, output logic busy,
    input logic ro, input string imgf, input string dumpf, input logic dump_now
);
    cpu_bus_if cb (.clk(clk), .reset(reset));
    assign cb.addr = addr; assign cb.data = wdata; assign cb.mreq = mreq; assign cb.rd = rd; assign cb.wr = wr; assign cb.req = req;
    assign cb.iorq = 1'b0; assign cb.m1 = 1'b0; assign cb.halt = 1'b0; assign cb.rfsh = 1'b0; assign cb.int_rq = 1'b0;
    FDD_if fb ();
    block_device_if bd [2] ();
    dev_WD2793 #(.sysCLK(21477270)) wd (.cpu_bus(cb), .model({param[6], param[1:0]}), .floppy_drive_en(2'b11), .density(1'b0), .FDD_bus(fb), .cs(1'b1), .data(rdata), .data_oe_rq(oe));
    fdd #(.sysCLK(21477270), .ID("FDD0")) drv (.clk(clk), .reset(reset), .FDD_bus(fb), .block_device(bd), .drive_ds(2'b11), .need_motor({param[6], param[1:0]} == 3'd0), .motor_off_ms({param[6], param[1:0]} == 3'd2 ? 16'd4000 : 16'd0));
    assign busy = fb.BUSY;
    // hps model
    byte img [0:737279];
    logic [7:0] bd_dout [2]; logic [13:0] bd_addr [2]; logic bd_wr [2]; logic bd_ack [2]; logic bd_mnt [2]; logic [63:0] bd_size [2];
    for (genvar i = 0; i < 2; i++) begin : g
        assign bd[i].ack = bd_ack[i]; assign bd[i].buff_addr = bd_addr[i]; assign bd[i].buff_dout = bd_dout[i]; assign bd[i].buff_wr = bd_wr[i];
        assign bd[i].img_mounted = bd_mnt[i]; assign bd[i].img_size = bd_size[i]; assign bd[i].img_readonly = ro;
    end
    initial begin
        int fd, n; logic [7:0] b;
        for (int i = 0; i < 2; i++) begin bd_ack[i] = 0; bd_addr[i] = 0; bd_dout[i] = 0; bd_wr[i] = 0; bd_mnt[i] = 0; bd_size[i] = (i == 0) ? 64'd737280 : 64'd0; end
        fd = $fopen(imgf, "r"); n = 0;
        while (!$feof(fd) && n < 737280) begin int c; c = $fscanf(fd, "%h", b); if (c == 1) begin img[n] = b; n++; end else break; end
        $fclose(fd);
        #1000; bd_mnt[0] = 1; repeat (200) @(posedge clk); bd_mnt[0] = 0;
    end
    // the drive's request: blk_cnt + 1 sectors from lba, ack up, data one byte per clock, ack down
    always @(posedge clk) if (!reset) begin                      // drive A's image only: drive B has none (bd_size[1] = 0)
        if (!bd_ack[0] && (bd[0].rd || bd[0].wr)) begin
            automatic int lba = bd[0].lba; automatic int cnt = bd[0].blk_cnt + 1; automatic bit w = bd[0].wr;
            repeat (20) @(posedge clk);
            bd_ack[0] <= 1;
            for (int s = 0; s < cnt; s++) for (int k = 0; k < 512; k++) begin
                @(posedge clk);
                bd_addr[0] <= 14'(s * 512 + k);
                if (!w) begin bd_dout[0] <= img[(lba + s) * 512 + k]; bd_wr[0] <= 1; end
                else begin @(posedge clk); img[(lba + s) * 512 + k] = bd[0].buff_din; end
            end
            @(posedge clk); bd_wr[0] <= 0; bd_ack[0] <= 0;
            repeat (20) @(posedge clk);
        end
    end
    always @(posedge dump_now) begin int fo; fo = $fopen(dumpf, "w"); for (int i = 0; i < 737280; i++) $fdisplay(fo, "%02x", img[i]); $fclose(fo); end
endmodule
