// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of WP5 (docs/specs/msx-architecture.md 6.5.2, 9): TV80a with a 64 KiB memory, an I/O port model and random WAIT, INT and NMI, one hash over every clock.
// The same file is built twice by run.sh: once over the vendored TV80 files, once over the patched ones (N1 TV80_Reg as a RAM, N2 R800_MULU 0). If the two
// builds print the same checkpoints, the two CPUs did the same on every clock: bus (A, DO, strobes), T state and machine cycle, HINT, MULU, REG (accumulator,
// F, shadow A/F, I, R, SP, PC, IFF), all eight register pairs of the file by their physical index, EXX state, MEMPTR and the interrupt state.
// It also prints how many opcodes of every table the program ran (the coverage), counted from the bus alone, and how many interrupts, NMIs and
// block I/O repeats there were.
//   +hex=<file>   memory image ($readmemh, 65536 bytes)    +seed=<n>   random WAIT / INT / NMI / port data
//   +cycles=<n>   clocks to run (default 1000000)           +r800=<0|1> R800_mode (default 0)       +cmos=<0|1> CMOS input
//   +bio=1        a BIO line per executed block I/O instruction (bio_check.py)
//   +trace=<file> one line per clock, for the first difference when two runs disagree
`timescale 1ns/1ps
module tb #(parameter MULU = 1);
    logic clk = 1'b0;
    always #5 clk = ~clk;

    // clock enables as msx_cpu makes them: ce_p one clock in four, ce_n the clock after it
    logic [1:0] ph = 2'd0;
    wire  ce_p = ph == 2'd0;
    wire  ce_n = ph == 2'd1;

    logic [7:0] mem [0:65535];
    logic [63:0] rng = 64'h9E3779B97F4A7C15;
    integer cycles_max = 1000000;
    integer cyc = 0;
    integer seed = 1;
    logic   r800 = 1'b0, cmos_i = 1'b0;
    string  hexfile;
    string  tracefile;
    integer tf = 0;

    logic        resetn = 1'b0;
    logic        wait_n = 1'b1, int_n = 1'b1, nmi_n = 1'b1;
    wire         m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, halt_n, busak_n;
    wire  [15:0] a;
    wire  [7:0]  dout, di;
    wire  [2:0]  mc, ts;
    wire         intcycle_n, data_free, acc_start;
    wire  [1:0]  mulu;
    wire  [14:0] hint;
    wire [211:0] reg_o;

    TV80a #(.Mode(0), .R800_MULU(MULU), .IOWait(1)) dut (
        .RESET_n(resetn), .R800_mode(r800), .CMOS(cmos_i), .CLK(clk), .CE_p(ce_p), .CE_n(ce_n),
        .WAIT_n(wait_n), .INT_n(int_n), .NMI_n(nmi_n), .BUSRQ_n(1'b1),
        .M1_n(m1_n), .MREQ_n(mreq_n), .IORQ_n(iorq_n), .RD_n(rd_n), .WR_n(wr_n), .RFSH_n(rfsh_n), .HALT_n(halt_n), .BUSAK_n(busak_n),
        .A(a), .DI(di), .DO(dout), .MC(mc), .TS(ts), .IntCycle_n(intcycle_n), .MULU(mulu),
        .FAST(1'b0), .DATA_FREE(data_free), .TRIM(1'b0), .HOLD(1'b0), .ACC_START(acc_start), .HINT(hint),
        .REG(reg_o), .DIRSet(1'b0), .DIR(212'd0)
    );

    // memory, port and interrupt-acknowledge data
    wire [7:0] iodata = rng[15:8] ^ a[7:0];
    assign di = (!iorq_n && !m1_n) ? 8'hFF :           // interrupt acknowledge: the byte of RST 38 (IM 0), the vector low byte FF (IM 2)
                (!iorq_n)          ? iodata : mem[a];
    always @(posedge clk) if (!mreq_n && !wr_n && iorq_n) mem[a] <= dout;

    function automatic logic [63:0] next_rng(input logic [63:0] x);
        x = x ^ (x << 13); x = x ^ (x >> 7); x = x ^ (x << 17);
        return x;
    endfunction

    // random WAIT (short runs), INT (until acknowledged or dropped) and NMI (short pulse)
    integer wait_left = 0, int_left = 0, int_gap = 0, nmi_left = 0;
    integer n_ack = 0, n_nmi = 0;
    always @(posedge clk) begin
        ph  <= ph + 2'd1;
        rng <= next_rng(rng);
        if (cyc == 24) resetn <= 1'b1;
        if (wait_left > 0) begin wait_left <= wait_left - 1; wait_n <= 1'b0; if (wait_left == 1) wait_n <= 1'b1; end
        else if (rng[7:0] < 8'd6) begin wait_left <= 1 + rng[11:8]; wait_n <= 1'b0; end
        if (!int_n) begin
            if (!iorq_n && !m1_n) begin int_n <= 1'b1; int_gap <= 4 + rng[21:16]; n_ack <= n_ack + 1; end
            else if (int_left == 0) int_n <= 1'b1;
            else int_left <= int_left - 1;
        end else begin
            if (int_gap > 0) int_gap <= int_gap - 1;
            else if (rng[47:32] < 16'd14) begin int_n <= 1'b0; int_left <= 2 + rng[27:20]; end
        end
        if (nmi_left > 0) begin nmi_left <= nmi_left - 1; if (nmi_left == 1) nmi_n <= 1'b1; end
        else if (rng[63:48] < 16'd4) begin nmi_n <= 1'b0; nmi_left <= 8; n_nmi <= n_nmi + 1; end
    end

    // ---- the hash and the trace
    logic [63:0] h = 64'hCBF29CE484222325;
    function automatic logic [63:0] mix(input logic [63:0] x, input logic [63:0] w);
        return (x ^ w) * 64'h100000001B3 + (x >> 29);
    endfunction

    wire [127:0] regs_phys = {dut.u0_inst.Regs.RegsH[7], dut.u0_inst.Regs.RegsL[7], dut.u0_inst.Regs.RegsH[6], dut.u0_inst.Regs.RegsL[6],
                              dut.u0_inst.Regs.RegsH[5], dut.u0_inst.Regs.RegsL[5], dut.u0_inst.Regs.RegsH[4], dut.u0_inst.Regs.RegsL[4],
                              dut.u0_inst.Regs.RegsH[3], dut.u0_inst.Regs.RegsL[3], dut.u0_inst.Regs.RegsH[2], dut.u0_inst.Regs.RegsL[2],
                              dut.u0_inst.Regs.RegsH[1], dut.u0_inst.Regs.RegsL[1], dut.u0_inst.Regs.RegsH[0], dut.u0_inst.Regs.RegsL[0]};
    wire [63:0] w0 = {a, dout, di, mc, ts, 5'd0, intcycle_n, data_free, acc_start, mulu};
    wire [63:0] w1 = {m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, halt_n, busak_n, wait_n, int_n, nmi_n, 5'd0, hint, dut.u0_inst.Alternate, dut.u0_inst.XY_State, 28'd0};
    wire [79:0] w2 = reg_o[79:0];                                  // A, F, A', F', I, R, SP, PC
    wire [3:0]  w3 = reg_o[211:208];                               // IFF2, IFF1, IM
    wire [15:0] w4 = dut.u0_inst.MEMPTR;

    // ---- coverage from the bus: the prefix state of an instruction stream
    logic [255:0] cov [0:6];            // base, CB, ED, DD, FD, DDCB, FDCB
    integer st = 0;                     // 0 none, 1 CB, 2 ED, 3 DD, 4 FD, 5 DD CB d?, 6 FD CB d?, 7 DD CB, 8 FD CB (the displacement was read)
    logic m1_seen = 1'b0, rd_seen = 1'b0;
    integer n_blk = 0, n_blk_rep = 0, n_instr = 0;
    // block I/O log (+bio=1): one line per executed INI/IND/OUTI/OUTD/INIR/INDR/OTIR/OTDR, for bio_check.py: the opcode, BC and HL before, the byte
    // that went through the port, and F, BC, HL and MEMPTR at T3 of the next M1 (an interrupt acknowledge or NMI came in between: MEMPTR then holds its vector: flagged 1 in the last field, MEMPTR not compared)
    integer bio_on = 0;
    logic        bio_act = 1'b0, bio_pend = 1'b0, bio_ack = 1'b0;
    logic  [7:0] bio_op, bio_val;
    logic [15:0] bio_bc, bio_hl;
    wire  [15:0] cur_bc = dut.u0_inst.Alternate ? {dut.u0_inst.Regs.RegsH[4], dut.u0_inst.Regs.RegsL[4]} : {dut.u0_inst.Regs.RegsH[0], dut.u0_inst.Regs.RegsL[0]};
    wire  [15:0] cur_hl = dut.u0_inst.Alternate ? {dut.u0_inst.Regs.RegsH[6], dut.u0_inst.Regs.RegsL[6]} : {dut.u0_inst.Regs.RegsH[2], dut.u0_inst.Regs.RegsL[2]};
    wire m1_fetch = !m1_n && !mreq_n && !rd_n;
    wire d_read   = m1_n && !mreq_n && !rd_n && iorq_n;
    always @(posedge clk) if (resetn) begin
        if (m1_fetch && !m1_seen) begin
            automatic logic [7:0] b = mem[a];
            n_instr <= n_instr + 1;
            if (bio_act) begin bio_act <= 1'b0; bio_pend <= 1'b1; end   // the next instruction has started: MEMPTR is set at T3 of its M1
            if (st == 2 && (b == 8'hA2 || b == 8'hA3 || b == 8'hAA || b == 8'hAB || b == 8'hB2 || b == 8'hB3 || b == 8'hBA || b == 8'hBB)) begin
                bio_act <= 1'b1; bio_op <= b; bio_bc <= cur_bc; bio_hl <= cur_hl;
            end
            case (st)
                0: if (b == 8'hCB) st <= 1; else if (b == 8'hED) st <= 2; else if (b == 8'hDD) st <= 3; else if (b == 8'hFD) st <= 4; else cov[0][b] <= 1'b1;
                1: begin cov[1][b] <= 1'b1; st <= 0; end
                2: begin cov[2][b] <= 1'b1; st <= 0; n_blk <= n_blk + (b[7:5] == 3'b101 && b[2] == 1'b0 && b[1] ? 1 : 0);
                         n_blk_rep <= n_blk_rep + (b[7:5] == 3'b101 && b[4] && b[2] == 1'b0 && b[1] ? 1 : 0); end
                3: if (b == 8'hCB) st <= 5; else if (b == 8'hED) st <= 2; else if (b == 8'hDD) st <= 3; else if (b == 8'hFD) st <= 4; else begin cov[3][b] <= 1'b1; st <= 0; end
                4: if (b == 8'hCB) st <= 6; else if (b == 8'hED) st <= 2; else if (b == 8'hDD) st <= 3; else if (b == 8'hFD) st <= 4; else begin cov[4][b] <= 1'b1; st <= 0; end
                default: ;
            endcase
        end
        m1_seen <= m1_fetch;
        if (bio_pend && mc == 3'd1 && ts == 3'd3) begin
            if (bio_on != 0) $display("BIO %02h %04h %04h %02h %02h %04h %04h %04h %0d", bio_op, bio_bc, bio_hl, bio_val, reg_o[15:8], cur_bc, cur_hl, w4, bio_ack || dut.u0_inst.p_int);
            bio_pend <= 1'b0; bio_ack <= 1'b0;
        end
        if ((bio_act || bio_pend) && !iorq_n && !m1_n) bio_ack <= 1'b1;   // an interrupt acknowledge (it has no MREQ, so it is no fetch above)
        if (bio_act && !iorq_n && m1_n) begin
            if (!rd_n) bio_val <= di;
            if (!wr_n) bio_val <= dout;
        end
        if (d_read && !rd_seen) begin
            case (st)
                5: st <= 7;
                6: st <= 8;
                7: begin cov[5][mem[a]] <= 1'b1; st <= 0; end
                8: begin cov[6][mem[a]] <= 1'b1; st <= 0; end
                default: ;
            endcase
        end
        rd_seen <= d_read;
    end

    function automatic integer popc(input logic [255:0] v);
        integer i, n; n = 0;
        for (i = 0; i < 256; i++) n = n + (v[i] ? 1 : 0);
        return n;
    endfunction

    always @(posedge clk) begin
        h <= mix(mix(mix(mix(mix(mix(h, w0), w1), w2[63:0]), {w2[79:64], w3, w4, 28'd0}), regs_phys[63:0]), regs_phys[127:64]);
        if (tf != 0) $fwrite(tf, "%0d a=%04h do=%02h di=%02h mc=%0d ts=%0d ic=%b m1=%b mreq=%b iorq=%b rd=%b wr=%b halt=%b w=%b i=%b hint=%04h alt=%b xy=%0d mp=%04h reg=%020h f=%032h\n",
                              cyc, a, dout, di, mc, ts, intcycle_n, m1_n, mreq_n, iorq_n, rd_n, wr_n, halt_n, wait_n, int_n, {1'b0, hint}, dut.u0_inst.Alternate,
                              dut.u0_inst.XY_State, w4, w2, regs_phys);
        cyc <= cyc + 1;
        if (cyc % 65536 == 65535) $display("CK %0d %016h", cyc + 1, h);
        if (cyc == cycles_max - 1) begin
            $display("END %0d %016h", cyc + 1, h);
            $display("COV base %0d cb %0d ed %0d dd %0d fd %0d ddcb %0d fdcb %0d", popc(cov[0]), popc(cov[1]), popc(cov[2]), popc(cov[3]), popc(cov[4]), popc(cov[5]), popc(cov[6]));
            $display("EVT instr %0d int_ack %0d nmi %0d block_io %0d block_io_repeating %0d", n_instr, n_ack, n_nmi, n_blk, n_blk_rep);
            $finish;
        end
    end

    integer ci;
    initial begin
        for (ci = 0; ci < 7; ci++) cov[ci] = '0;
        for (ci = 0; ci < 65536; ci++) mem[ci] = 8'h00;
        if ($value$plusargs("hex=%s", hexfile)) $readmemh(hexfile, mem);
        if ($value$plusargs("cycles=%d", cycles_max)) ;
        if ($value$plusargs("seed=%d", seed)) rng = rng ^ (64'(seed) * 64'h2545F4914F6CDD1D);
        if ($value$plusargs("r800=%d", ci)) r800 = ci[0];
        if ($value$plusargs("cmos=%d", ci)) cmos_i = ci[0];
        if ($value$plusargs("bio=%d", bio_on)) ;
        if ($value$plusargs("trace=%s", tracefile)) tf = $fopen(tracefile, "w");
    end
endmodule
