// SPDX-License-Identifier: GPL-3.0-or-later
// Replaces vendor rtl/nvram.sv and rtl/nvram_hps.sv (they stay vendored; nvram.sv also as a patched copy, which only benches build: sim/nv/)
// msx_devram: the device RAMs of the machine (RTC, Matsushita SRAM, S1985 backup RAM) reached by the app, and the dirty and flash bookkeeping that nvram kept
// (docs/specs/msx-architecture.md 4.5 form (a), 9.1 block 7, 9.5). nvram walked the images through Main_MiSTer's EXT_BUS and the HPS' sector protocol; the app
// does that now, through the window below. Written from the interface of nvram (its ports; nvram.sv:98-122 for the flash hit, nvram.sv:259-266 for the dirty bits),
// GPL-3.0-or-later. The save images the app writes are nvram.sv's (header sector, SRAM, RTC 1 sector, Matsushita 4, S1985 1; flash: header + marked blocks): the
// layout lives in app/lib/msxnv.cc, this file only holds the RAMs' ports.
//
// WHAT IT IS. The three RAMs sit in the devices on msx_clk and have a port for nvram: `nvram_dev` (address, select, we, data) in, `nvram_q` out one clock after
// the address (devices.sv:276-363). This module drives that port from a request / acknowledge pair with the app, inside a window: the gate is open under the
// menu's freeze (dev_win -> msx_clk.v's `run`), the CPU is held by `pause` (system_memory's cpu_held, which withdraws a pending SDRAM request after
// HOLD_IN = 32 clocks and keeps /WAIT HOLD_TAIL = 16 clocks after the hold, system_memory.sv:75-91), so the RAM does not change while it is read: ~2.2k machine
// clocks per save, VDP and sound running, as upstream's own saves. The same window loads the RAMs (under the reset hold, after STATUS b3 has fallen: sram_init
// has to be low, else it wipes what is written: `lost` below says so) and gives S's restore (savestates) its path: nothing of the three RAMs is in S's ports.
//
// THE REGISTERS (cpu_clk, offsets 140-17F of page 0; msx_regs.v forwards the range as bus `nv`: nv_we, nv_re, nv_addr, nv_wdata, nv_rdata):
//   140 CTRL    RW  b0 OPEN: open the window. The app sets it, waits for STATUS b0, makes its accesses, clears it, waits for STATUS b7.
//   141 STATUS  R   b0 READY (open, the CPU settled), b1 BUSY (an access is in flight), b2 LOST (a write reached a RAM while sram_init was high; cleared by a
//                   window write to 3:0021), b3 INIT (sram_init now: diagnosis), b4..b6 DIRTY of owner 0..2 (live, whether the window is open or not),
//                   b7 CLOSED (the machine side has left the window: the app may let the freeze stop the clock)
//   142 SEL     RW  b1:0 the space: 0 RTC (64 bytes), 1 Matsushita SRAM (2048), 2 S1985 backup RAM (16), 3 this module's own space (below)
//   144 ADDR    RW  11 bits, 144 the low byte, 145 b2:0 the high bits
//   146 DIN     RW  the byte of a write
//   147 DOUT    R   the byte of the last read
//   148 GO      W   the write starts an access: b0 = 1 write (DIN to SEL:ADDR), 0 read (into DOUT); b1 INC: ADDR + 1 after it. R: the last b1:0.
//                   SEL, ADDR, DIN and GO are ignored while BUSY. An access while READY is 0 is acknowledged and does nothing (DOUT = FFh).
//   14F VERSION R   1
// OWN SPACE (SEL = 3), byte addresses:
//   0000-001F FLMAP   the marked 64 KiB chip blocks of cartridge A (0000-000F) and B (0010-001F), bit b of byte k = block 8k+b: set by a flash write (as
//                     nvram's fl_map), RW (the app presets it from the image header at a load and clears it at a new load)
//   0020 DIRTY  R bits 2:0 owner 0 (machine: SRAM of lookup_SRAM[3], RTC, Matsushita, S1985), 1, 2 (cartridges: SRAM, flash); W a 1 clears the bit (a set in the same clock wins)
//   0021 LOST   R b0; W any byte clears it
//   0040-007F FLASH   the table flash_area[4] (package.sv flash_area_t), entry n at 0040 + 16n: byte 0 en (b0), 1..4 addr[26:0], 5..7 lo[22:0], 8..10 size[16:0]
//                     (little endian); nothing else reads it: the app writes it at a load (the loader, R1, ties its own flash_area off)
// Two clocks and a third: cpu_clk (the registers), msx_free (the gate's term: dev_win), clk = msx_clk (everything that touches the machine). Crossings, each of them
// a toggle or a level through two flops on the receiving clock; the data beside a toggle is set a clock before it and kept until its acknowledge; msx.xdc's one
// asynchronous group covers the paths. dev_win stays up while the machine side is busy (LEAVE counts advanced clocks), so the gate never closes under the FSM.
module msx_devram (
    // cpu_clk: the register window
    input                       cpu_clk,
    input                       nv_we,                 // msx_regs' forwarded bus `nv` (integrator plan 0): a write is taken at the clock nv_we is high,
    input                       nv_re,                 // a read registers nv_rdata at the clock nv_re is high; no ack
    input                [12:0] nv_addr,               // fw_addr: offset inside page 0, bit 12 set for page 2 (0x2000-0x2FFF, unused in form (a): reads 0)
    input                 [7:0] nv_wdata,
    output logic          [7:0] nv_rdata = 8'd0,
    // msx_free
    input                       msx_free,
    output logic                dev_win = 1'b0,        // msx_clk.v's term: the window keeps the gate open under halt
    // msx_clk
    input                       clk,
    input                       sram_init,             // the pack-load fill of the RAMs (msx_system: upload_reset registered)
    input                 [3:0] sram_wr,               // the CPU wrote the SRAM of lookup_SRAM[n]
    input                       dev_wr,                // the CPU wrote one of the RAMs of the devices (nvram_wr)
    input                       fl_we,                 // the flash engine writes the memory of a cartridge (flash_req)
    input                [26:0] fl_addr,
    output MSX::nvram_dev_t     nvram_dev,
    input                 [7:0] nvram_q,
    output                      pause,                 // hold the CPU (system_memory cpu_held)
    output                      busy,                  // the window is not idle (was nv_busy)
    output                [2:0] dirty_o                // was nv_dirty, per owner
);

    // ---------------------------------------------------------------- cpu_clk: registers and the request side
    logic       open_r = 1'b0, busy_r = 1'b0, we_r = 1'b0, inc_r = 1'b0, req_tgl = 1'b0;
    logic [1:0] sel_r = 2'd0, g_st = 2'd0;
    logic [10:0] addr_r = 11'd0;
    logic [7:0] din_r = 8'd0, dout_c = 8'd0;
    (* ASYNC_REG = "TRUE" *) logic [1:0] ack_s = 2'b00, rdy_s = 2'b00, bsy_s = 2'b00, lost_s = 2'b00, init_s = 2'b00;
    (* ASYNC_REG = "TRUE" *) logic [1:0] dirty_s0 = 2'b00, dirty_s1 = 2'b00, dirty_s2 = 2'b00;
    logic       ack_tgl;                                   // msx_clk's
    logic       ready_m, lost_m, busy_m, init_m;
    logic [2:0] dirty_m;
    logic [7:0] dout_m;

    wire  [5:0] nv_off = nv_addr[12] ? 6'h3F : nv_addr[5:0];   // 140-17F: the integrator forwards that range only; page 2 gets an offset nothing decodes
    wire        wr = nv_we && !busy_r && !nv_addr[12];            // SEL, ADDR, DIN, GO: not while an access runs
    logic [7:0] rd_q;
    always_ff @(posedge cpu_clk) begin
        ack_s    <= {ack_s[0], ack_tgl};
        rdy_s    <= {rdy_s[0], ready_m};
        bsy_s    <= {bsy_s[0], busy_m};
        lost_s   <= {lost_s[0], lost_m};
        init_s   <= {init_s[0], init_m};
        dirty_s0 <= {dirty_s0[0], dirty_m[0]};
        dirty_s1 <= {dirty_s1[0], dirty_m[1]};
        dirty_s2 <= {dirty_s2[0], dirty_m[2]};
        if (nv_re) nv_rdata <= nv_addr[12] ? 8'h00 : rd_q;
        if (nv_we && !nv_addr[12] && nv_off == 6'h00) open_r <= nv_wdata[0];
        if (wr) begin
            case (nv_off)
                6'h02: sel_r <= nv_wdata[1:0];
                6'h04: addr_r[7:0] <= nv_wdata;
                6'h05: addr_r[10:8] <= nv_wdata[2:0];
                6'h06: din_r <= nv_wdata;
                6'h08: begin we_r <= nv_wdata[0]; inc_r <= nv_wdata[1]; busy_r <= 1'b1; g_st <= 2'd1; end
                default: ;
            endcase
        end
        case (g_st)
            2'd1: begin req_tgl <= ~req_tgl; g_st <= 2'd2; end      // one clock after the data
            2'd2: if (ack_s[1] == req_tgl) begin
                dout_c <= dout_m;                                    // stable: set before the acknowledge toggled
                if (inc_r) addr_r <= addr_r + 11'd1;
                busy_r <= 1'b0;
                g_st   <= 2'd0;
            end
            default: ;
        endcase
    end

    always_comb begin
        rd_q = 8'h00;
        case (nv_off)
            6'h00: rd_q = {7'd0, open_r};
            6'h01: rd_q = {~bsy_s[1] & ~open_r, dirty_s2[1], dirty_s1[1], dirty_s0[1], init_s[1], lost_s[1], busy_r, rdy_s[1]};
            6'h02: rd_q = {6'd0, sel_r};
            6'h04: rd_q = addr_r[7:0];
            6'h05: rd_q = {5'd0, addr_r[10:8]};
            6'h06: rd_q = din_r;
            6'h07: rd_q = dout_c;
            6'h08: rd_q = {6'd0, inc_r, we_r};
            6'h0F: rd_q = 8'd1;
            default: ;
        endcase
    end

    // ---------------------------------------------------------------- msx_free: the gate's term
    // up from the app's OPEN on, and while the machine side has not left (its LEAVE needs advanced clocks)
    (* ASYNC_REG = "TRUE" *) logic [1:0] open_f = 2'b00, busy_f = 2'b00;
    always_ff @(posedge msx_free) begin
        open_f  <= {open_f[0], open_r};
        busy_f  <= {busy_f[0], busy_m};
        dev_win <= open_f[1] | busy_f[1];
    end

    // ---------------------------------------------------------------- msx_clk: the window FSM
    localparam logic [6:0] ENTER_N = 7'd64;                // advanced clocks the CPU gets to stand in /WAIT: > HOLD_IN (32), system_memory.sv:75
    localparam logic [6:0] LEAVE_N = 7'd32;                // after the hold: > HOLD_TAIL (16), system_memory.sv:76
    typedef enum logic [2:0] {S_IDLE, S_ENTER, S_READY, S_A0, S_A1, S_A2, S_LEAVE} state_t;
    state_t st = S_IDLE;
    logic [6:0] cnt = 7'd0;
    (* ASYNC_REG = "TRUE" *) logic [1:0] open_s = 2'b00;
    (* ASYNC_REG = "TRUE" *) logic [2:0] req_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) logic [1:0] init_x = 2'b00;
    logic        ack_m = 1'b0;
    logic [1:0]  c_sel = 2'd0;
    logic [10:0] c_addr = 11'd0;
    logic  [7:0] c_din = 8'd0;
    logic        c_we = 1'b0;
    logic        dev_we = 1'b0;
    logic  [7:0] own_q;
    logic        lost = 1'b0;
    logic  [2:0] dirty = 3'd0;
    logic  [7:0] c_dout = 8'd0;
    initial nvram_dev = '0;

    assign ack_tgl = ack_m;
    assign ready_m = st == S_READY;
    assign busy_m  = st != S_IDLE;
    assign busy    = busy_m;
    assign pause   = st != S_IDLE && st != S_LEAVE;
    assign lost_m  = lost;
    assign init_m  = sram_init;
    assign dout_m  = c_dout;
    assign dirty_m = dirty;
    assign dirty_o = dirty;

    // ---- own space: marks, dirty bits, the flash table
    logic [127:0] fl_map[2] = '{default: '0};
    MSX::flash_area_t fa[4];
    initial for (int n = 0; n < 4; n++) fa[n] = '0;

    // the flash engine's write against the cartridge's areas (nvram.sv:98-122): memory address -> chip block. Registered once, as there.
    logic        fl_we_q = 1'b0;
    logic [26:0] fl_addr_q = 27'd0;
    logic  [3:0] fl_hit;
    logic  [6:0] fl_blk[4];
    logic [26:0] fl_off[4];
    logic [22:0] fl_chip[4];
    always_comb
        for (int n = 0; n < 4; n++) begin
            fl_off[n]  = fl_addr_q - fa[n].addr;
            fl_chip[n] = fa[n].lo + fl_off[n][22:0];
            fl_hit[n]  = fa[n].en && fl_addr_q >= fa[n].addr && {3'd0, fl_off[n]} < {fa[n].size, 13'd0};
            fl_blk[n]  = fl_chip[n][22:16];
        end

    wire       own    = c_sel == 2'd3;
    wire       a_map  = own && c_addr[10:5] == 6'd0;                 // 0000-001F
    wire       a_ctl  = own && c_addr[10:5] == 6'd1;                 // 0020-003F
    wire       a_fa   = own && c_addr[10:6] == 5'd1;                 // 0040-007F
    wire [1:0] a_n    = c_addr[5:4];
    wire [3:0] a_k    = c_addr[3:0];
    wire       wr_own = st == S_A0 && own && c_we;
    // flash_area as bytes, for the read
    logic [7:0] fa_byte;
    always_comb begin
        MSX::flash_area_t e;
        e = fa[a_n];
        case (a_k)
            4'd0:  fa_byte = {7'd0, e.en};
            4'd1:  fa_byte = e.addr[7:0];
            4'd2:  fa_byte = e.addr[15:8];
            4'd3:  fa_byte = e.addr[23:16];
            4'd4:  fa_byte = {5'd0, e.addr[26:24]};
            4'd5:  fa_byte = e.lo[7:0];
            4'd6:  fa_byte = e.lo[15:8];
            4'd7:  fa_byte = {1'b0, e.lo[22:16]};
            4'd8:  fa_byte = e.size[7:0];
            4'd9:  fa_byte = e.size[15:8];
            4'd10: fa_byte = {7'd0, e.size[16]};
            default: fa_byte = 8'd0;
        endcase
    end
    always_comb begin
        own_q = 8'd0;
        if (a_map)                         own_q = fl_map[c_addr[4]][{c_addr[3:0], 3'd0} +: 8];
        else if (a_ctl && c_addr[4:0] == 5'd0) own_q = {5'd0, dirty};
        else if (a_ctl && c_addr[4:0] == 5'd1) own_q = {7'd0, lost};
        else if (a_fa)                     own_q = fa_byte;
    end

    always_ff @(posedge clk) begin
        open_s <= {open_s[0], open_r};
        req_s  <= {req_s[1:0], req_tgl};
        fl_we_q   <= fl_we;
        fl_addr_q <= fl_addr;
        dev_we    <= 1'b0;

        // dirty: the owners' writes (nvram.sv:259-266); a window write clears first, so a set in the same clock wins
        if (wr_own && a_ctl && c_addr[4:0] == 5'd0) dirty <= dirty & ~c_din[2:0];
        if (wr_own && a_ctl && c_addr[4:0] == 5'd1) lost <= 1'b0;
        if (sram_wr[3] || dev_wr) dirty[0] <= 1'b1;
        if (sram_wr[1])           dirty[1] <= 1'b1;
        if (sram_wr[2])           dirty[2] <= 1'b1;

        // marks and the table: a window write first, the flash engine's marks after (they win)
        if (wr_own && a_map) fl_map[c_addr[4]][{c_addr[3:0], 3'd0} +: 8] <= c_din;
        if (wr_own && a_fa)
            case (a_k)
                4'd0:  fa[a_n].en <= c_din[0];
                4'd1:  fa[a_n].addr[7:0]   <= c_din;
                4'd2:  fa[a_n].addr[15:8]  <= c_din;
                4'd3:  fa[a_n].addr[23:16] <= c_din;
                4'd4:  fa[a_n].addr[26:24] <= c_din[2:0];
                4'd5:  fa[a_n].lo[7:0]     <= c_din;
                4'd6:  fa[a_n].lo[15:8]    <= c_din;
                4'd7:  fa[a_n].lo[22:16]   <= c_din[6:0];
                4'd8:  fa[a_n].size[7:0]   <= c_din;
                4'd9:  fa[a_n].size[15:8]  <= c_din;
                4'd10: fa[a_n].size[16]    <= c_din[0];
                default: ;
            endcase
        if (fl_we_q)
            for (int n = 0; n < 4; n++)
                if (fl_hit[n]) begin
                    fl_map[n / 2][fl_blk[n]] <= 1'b1;
                    dirty[1 + n / 2]         <= 1'b1;
                end

        // a write that reaches a RAM while sram_init runs is wiped by the fill
        if (st == S_A1 && c_we && !own && sram_init) lost <= 1'b1;

        case (st)
            S_IDLE: begin
                if (req_s[2] != req_s[1]) ack_m <= req_s[1];        // a request outside the window: acknowledged, nothing done
                if (open_s[1]) begin st <= S_ENTER; cnt <= 7'd0; end
            end
            S_ENTER: begin
                if (req_s[2] != req_s[1]) ack_m <= req_s[1];
                cnt <= cnt + 7'd1;
                if (!open_s[1]) begin st <= S_LEAVE; cnt <= 7'd0; end
                else if (cnt == ENTER_N - 7'd1) st <= S_READY;
            end
            S_READY: begin
                if (!open_s[1]) begin st <= S_LEAVE; cnt <= 7'd0; end
                else if (req_s[2] != req_s[1]) begin
                    c_sel <= sel_r; c_addr <= addr_r; c_din <= din_r; c_we <= we_r;   // set a cpu_clk clock before the toggle: stable here
                    st <= S_A0;
                end
            end
            S_A0: begin                                              // the port gets its address
                nvram_dev.addr <= c_addr;
                nvram_dev.sel  <= c_sel;
                nvram_dev.din  <= c_din;
                nvram_dev.we   <= c_we && !own;
                st <= S_A1;
            end
            S_A1: begin                                              // the device takes the address (and the write) at this edge
                nvram_dev.we <= 1'b0;
                st <= S_A2;
            end
            S_A2: begin                                              // nvram_q is valid, one clock after the address (devices.sv:274)
                c_dout <= own ? own_q : c_we ? 8'hFF : nvram_q;
                ack_m  <= req_s[1];
                st <= S_READY;
            end
            S_LEAVE: begin
                if (req_s[2] != req_s[1]) ack_m <= req_s[1];
                cnt <= cnt + 7'd1;
                if (cnt == LEAVE_N - 7'd1) st <= S_IDLE;
            end
            default: st <= S_IDLE;
        endcase
        if (st == S_IDLE || st == S_ENTER || st == S_LEAVE) c_dout <= 8'hFF;
    end
endmodule
