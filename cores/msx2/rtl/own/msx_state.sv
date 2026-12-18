// SPDX-License-Identifier: GPL-3.0-or-later
// New file, replaces no vendored module (WP19: the save-state controller of MiSTer's SaveStateBus is not in the vendored tree; docs/specs/msx-savestate.md 1)
// msx_state: the cpu_clk side of the state bus (WP19, docs/specs/msx-savestate.md sections 2, 4, 5, 6). Pages 3 (the bus) and 4 (VRAM port B) of the
// register window; msx_regs forwards `we`/`re`/`off[11:0]`/`wdata` of a page and samples `rdata` on the edge of `re` (as it samples page 1 and 6).
// Everything here is on cpu_clk. The bus signals (ss_*) are quasi-static for the machine: they change only while the machine is held, and a
// step crosses by a toggle (msx_clk.v: step_tgl -> msx_free -> one forced run -> step_ack_tgl). The integrator constrains ss_adr/ss_din/ss_wren/
// ss_act -> machine and machine -> ss_q as false paths (spec 2).
module msx_state #(
    parameter [15:0] WORDS = 16'h0300,     // the highest used word index + 1 of this bitstream (the integrator sets it from the notes)
    parameter [15:0] VARIANT = 16'd1       // 1 MSX1, 2 MSX2/2+
) (
    input  wire        clk,                // cpu_clk
    // the forwarded register bus of msx_regs.v (integrator-plan.md section 0): ss_we/ss_re, shared fw_addr[12:0] (offset in page 0), fw_wdata[7:0]; this block
    // owns offsets 0x200-0x27F (0x200-0x21F the bus, 0x220-0x227 VRAM). A read registers ss_rdata at the clock ss_re is high; no ack.
    input  wire        ss_we,
    input  wire        ss_re,
    input  wire [12:0] fw_addr,
    input  wire  [7:0] fw_wdata,
    output reg   [7:0] ss_rdata = 8'd0,
    // the machine side of the bus
    output wire [63:0] ss_din,
    output wire  [9:0] ss_adr,
    output wire        ss_wren,
    output wire        ss_act,
    input  wire [63:0] ss_dout,            // combinational from the held machine (OR of every module)
    // the step (msx_clk.v)
    output reg         step_tgl = 1'b0,
    input  wire        step_ack_tgl,       // synchronised into cpu_clk by the caller (two flops)
    input  wire        act_ack,            // ss_act as seen on msx_free, synchronised back
    input  wire        held,               // STATUS b1
    // VRAM port B (msx_vram.sv)
    output wire [16:0] vb_addr,
    output wire  [7:0] vb_din,
    output wire        vb_we,
    input  wire  [7:0] vb_q
);
    wire        in_st = fw_addr[12:5] == 8'h10;               // 0x200-0x21F
    wire        in_vr = fw_addr[12:3] == 10'h044;             // 0x220-0x227
    wire        st_we = ss_we && in_st, st_re = ss_re && in_st;
    wire        vr_we = ss_we && in_vr, vr_re = ss_re && in_vr;
    wire [11:0] st_off = {7'd0, fw_addr[4:0]};
    wire [11:0] vr_off = {9'd0, fw_addr[2:0]};
    wire  [7:0] st_wdata = fw_wdata, vr_wdata = fw_wdata;
    reg   [7:0] st_rdata, vr_rdata;
    localparam [11:0] O_CTRL = 12'h000, O_STAT = 12'h001, O_ADR = 12'h002, O_DIN = 12'h008, O_CMD = 12'h010, O_DOUT = 12'h018;
    reg        act_r = 1'b0, wren_r = 1'b0;
    reg  [9:0] adr_r = 10'h3FF;
    reg [63:0] din_r = 64'd0, q_r = 64'd0;
    reg  [2:0] st_s = 3'd0;               // 0 idle, 1..2 settle (wren_r and the data are stable before the toggle), 3 waiting for the acknowledge
    reg        ack_seen = 1'b0;
    wire       busy = st_s != 3'd0;
    assign ss_din = din_r;
    assign ss_adr = adr_r;
    assign ss_wren = wren_r;
    assign ss_act = act_r;

    // the step: refused unless the machine is held (STATUS b1)
    wire cmd_wr = st_we && st_off == O_CMD && !busy && held;
    always @(posedge clk) begin
        q_r <= ss_dout | (adr_r == 10'h3FF ? {16'd0, VARIANT, 16'd1, WORDS} : 64'd0);                   // sampled every clock; valid >= 4 clocks after ss_adr changed (the machine is stopped)
        case (st_s)
            3'd0: if (cmd_wr) begin wren_r <= st_wdata[0]; st_s <= 3'd1; end
            3'd1: st_s <= 3'd2;
            3'd2: begin step_tgl <= ~step_tgl; st_s <= 3'd3; end
            3'd3: if (step_ack_tgl == step_tgl) begin st_s <= 3'd0; wren_r <= 1'b0; end
            default: st_s <= 3'd0;
        endcase
        if (st_we) begin
            if (st_off == O_CTRL) act_r <= st_wdata[0];
            if (st_off == O_ADR)   adr_r[7:0] <= st_wdata;
            if (st_off == O_ADR + 12'd1) adr_r[9:8] <= st_wdata[1:0];
            if (st_off >= O_DIN && st_off < O_DIN + 12'd8) din_r[{st_off[2:0], 3'b000} +: 8] <= st_wdata;
        end
    end

    always @(*) begin
        st_rdata = 8'd0;
        case (1'b1)
            st_off == O_CTRL: st_rdata = {7'd0, act_r};
            st_off == O_STAT: st_rdata = {5'd0, held, act_ack, busy};
            st_off == O_ADR: st_rdata = adr_r[7:0];
            st_off == O_ADR + 12'd1: st_rdata = {6'd0, adr_r[9:8]};
            st_off >= O_DIN && st_off < O_DIN + 12'd8: st_rdata = din_r[{st_off[2:0], 3'b000} +: 8];
            st_off >= O_DOUT && st_off < O_DOUT + 12'd8: st_rdata = q_r[{st_off[2:0], 3'b000} +: 8];
            default: st_rdata = 8'd0;
        endcase
    end

    // page 4: VRAM through port B; VDATA prefetched (vb_q follows vb_addr after 2 clocks)
    reg [16:0] vadr = 17'd0;
    assign vb_addr = vadr;
    assign vb_din  = vr_wdata;
    assign vb_we   = vr_we && vr_off == 12'h004 && held;
    always @(posedge clk) begin
        if (vr_we) begin
            if (vr_off == 12'h000) vadr[7:0]   <= vr_wdata;
            if (vr_off == 12'h001) vadr[15:8]  <= vr_wdata;
            if (vr_off == 12'h002) vadr[16]    <= vr_wdata[0];
        end
        if ((vr_we || vr_re) && vr_off == 12'h004) vadr <= vadr + 17'd1;
    end
    always @(*) begin
        case (vr_off)
            12'h000: vr_rdata = vadr[7:0];
            12'h001: vr_rdata = vadr[15:8];
            12'h002: vr_rdata = {7'd0, vadr[16]};
            12'h004: vr_rdata = vb_q;
            default: vr_rdata = 8'd0;
        endcase
    end
    always @(posedge clk) begin
        if (st_re) ss_rdata <= st_rdata;
        else if (vr_re) ss_rdata <= vr_rdata;
    end
endmodule
