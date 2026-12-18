// SPDX-License-Identifier: GPL-3.0-or-later
// The equivalence bench of WP-R2 (docs/specs/msx-architecture.md 4.5, 9.2): two arms over the same stimulus, one shown to the other only through the images it writes.
//   arm A  the vendored nvram (the copy as compiled until R2: rtl/patched/nvram.sv) + nvram_hps + the real device modules (nv_devs.sv), on one free-running clock; its outside is a scripted
//          Main_MiSTer and HPS in tb_nv.cpp (EXT_BUS words, sector transfers) and a system-memory model behind its backup channel.
//   arm B  msx_devram + the same device modules, on three clocks: cpu_clk (the registers), msx_free, and msx_clk, gated by the term of msx_clk.v's `run` (copied below); its outside is the
//          app model (nv_app.cc) on the register window.
// Both are flattened to ports for the C++ side. Nothing here is part of the core.
module tb_nv (
    input             cpu_clk,
    input             msx_free,
    input             clk_b,                  // msx_clk: msx_free gated by `run`, made in C++ from the run this file shows
    input             clk_a,
    input             halt,
    input             hold,
    input             force_win0,             // control: the window term of the gate tied 0
    input             force_pause0,           // control: the CPU hold not shown to the check
    output            run,
    // the configuration both arms are given
    input             rtc_en,
    input             matsu_en,
    input             s1985_en,
    input     [107:0] sr_addr,                // lookup_SRAM[n].addr, 27 bits each
    input      [63:0] sr_size,                // lookup_SRAM[n].size, 16 bits each (kB)
    input     [271:0] fl_area,                // flash_area[n], 68 bits each: {en, addr[26:0], lo[22:0], size[16:0]}
    // the stimulus, a CPU I/O cycle per arm and the write notices
    input             sram_init,
    input             reset,
    input             a_iorq, a_wr, b_iorq, b_wr,
    input      [15:0] a_addr, b_addr,
    input       [7:0] a_data, b_data,
    input       [3:0] a_sram_wr, b_sram_wr,
    input             a_fl_we, b_fl_we,
    input      [26:0] a_fl_addr, b_fl_addr,
    // arm B: the register window
    input             nv_we,
    input             nv_re,
    input       [5:0] nv_off,
    input       [7:0] nv_wdata,
    output      [7:0] nv_rdata,
    output            b_pause, b_busy, b_acc,
    output      [2:0] b_dirty,
    // arm A: the HPS and Main
    input             a_load_sram, a_save_all, a_save_dirty,
    input      [15:0] a_ext_din,
    input             a_ext_strobe, a_ext_enable,
    output     [15:0] a_ext_dout,
    output            a_ext_dout_en,
    output      [2:0] a_rd, a_wr_o,
    output     [31:0] a_lba,
    output      [7:0] a_buff_din,
    input       [2:0] a_ack,
    input      [13:0] a_buff_addr,
    input       [7:0] a_buff_dout,
    input             a_buff_wr,
    input       [2:0] a_img_mounted,
    input      [63:0] a_img_size,
    input             a_img_ro,
    output     [26:0] a_ram_addr,
    output            a_ram_req, a_ram_rnw,
    output      [7:0] a_ram_din,
    input       [7:0] a_ram_dout,
    output            a_busy, a_dirty, a_saved, a_hps_ok,
    output      [2:0] a_present,
    output      [7:0] a_gen
);
    // ---- the gate, as msx_clk.v makes it (run = locked && !stall && !(halt && !hold && !dev_win)), with the same two flops
    logic [1:0] halt_s = 2'b00, hold_s = 2'b00;
    logic       dev_win;
    always_ff @(posedge msx_free) begin halt_s <= {halt_s[0], halt}; hold_s <= {hold_s[0], hold}; end
    assign run = ~(halt_s[1] & ~hold_s[1] & ~(dev_win & ~force_win0));

    // ---- the configuration as the types of the machine
    MSX::lookup_SRAM_t lookup_SRAM[4];
    MSX::flash_area_t  flash_area[4];
    always_comb
        for (int n = 0; n < 4; n++) begin
            lookup_SRAM[n].addr = sr_addr[27*n +: 27];
            lookup_SRAM[n].size = sr_size[16*n +: 16];
            flash_area[n]       = fl_area[68*n +: 68];
        end

    // ---------------------------------------------------------------- arm B
    MSX::nvram_dev_t b_nvdev;
    wire [7:0] b_nvq;
    wire       b_nvwr, b_pause_i;
    msx_devram devram (
        .cpu_clk(cpu_clk), .nv_we(nv_we), .nv_re(nv_re), .nv_addr({1'b0, 12'h140 | {6'd0, nv_off}}), .nv_wdata(nv_wdata), .nv_rdata(nv_rdata),
        .msx_free(msx_free), .dev_win(dev_win),
        .clk(clk_b), .sram_init(sram_init), .sram_wr(b_sram_wr), .dev_wr(b_nvwr), .fl_we(b_fl_we), .fl_addr(b_fl_addr),
        .nvram_dev(b_nvdev), .nvram_q(b_nvq), .pause(b_pause_i), .busy(b_busy), .dirty_o(b_dirty)
    );
    assign b_pause = b_pause_i & ~force_pause0;
    assign b_acc   = b_nvdev.we;
    nv_devs devs_b (
        .clk(clk_b), .reset(reset), .sram_init(sram_init), .iorq(b_iorq), .wr(b_wr), .addr(b_addr), .data(b_data),
        .rtc_en(rtc_en), .matsu_en(matsu_en), .s1985_en(s1985_en), .nvram_dev(b_nvdev), .nvram_q(b_nvq), .nvram_wr(b_nvwr)
    );

    // ---------------------------------------------------------------- arm A
    MSX::nvram_dev_t a_nvdev;
    wire [7:0] a_nvq;
    wire       a_nvwr;
    nv_devs devs_a (
        .clk(clk_a), .reset(reset), .sram_init(sram_init), .iorq(a_iorq), .wr(a_wr), .addr(a_addr), .data(a_data),
        .rtc_en(rtc_en), .matsu_en(matsu_en), .s1985_en(s1985_en), .nvram_dev(a_nvdev), .nvram_q(a_nvq), .nvram_wr(a_nvwr)
    );
    block_device_if bd[3] ();
    genvar g;
    generate
        for (g = 0; g < 3; g++) begin : g_bd
            assign a_rd[g]   = bd[g].rd;
            assign a_wr_o[g] = bd[g].wr;
            assign bd[g].ack          = a_ack[g];
            assign bd[g].buff_addr    = a_buff_addr;
            assign bd[g].buff_dout    = a_buff_dout;
            assign bd[g].buff_wr      = a_buff_wr;
            assign bd[g].img_mounted  = a_img_mounted[g];
            assign bd[g].img_size     = a_img_size;
            assign bd[g].img_readonly = a_img_ro;
        end
    endgenerate
    assign a_lba      = bd[0].lba;
    assign a_buff_din = bd[0].buff_din;

    wire        a_hold, a_pause, a_upload_ok, a_ack_wr, a_hello;
    wire  [7:0] a_ack_gen;
    wire [15:0] a_sectors[3];
    wire  [10:0] a_dev_addr;
    wire  [1:0]  a_dev_sel;
    wire         a_dev_we;
    wire  [7:0]  a_dev_din;
    assign a_nvdev = {a_dev_addr, a_dev_sel, a_dev_we, a_dev_din};
    assign a_busy  = a_hold | a_pause;
    nvram #(.CLK_HZ(21_477_270)) nvram (
        .clk(clk_a), .lookup_SRAM(lookup_SRAM), .rtc_en(rtc_en), .matsu_en(matsu_en), .s1985_en(s1985_en),
        .upload_busy(1'b0), .upload_pending(1'b0), .upload_ok(a_upload_ok), .load_sram(a_load_sram), .hold(a_hold), .pause(a_pause),
        .saved(a_saved), .nv_dirty(a_dirty), .save_all(a_save_all), .save_dirty(a_save_dirty), .disk_busy(1'b0), .sram_wr(a_sram_wr), .dev_wr(a_nvwr),
        .flash_area(flash_area), .fl_we(a_fl_we), .fl_addr(a_fl_addr), .gen(a_gen), .present(a_present), .sectors(a_sectors),
        .ack_wr(a_ack_wr), .ack_gen(a_ack_gen), .hello(a_hello), .hps_ok(a_hps_ok), .nv_dev(bd),
        .ram_addr(a_ram_addr), .ram_req(a_ram_req), .ram_rnw(a_ram_rnw), .ram_ready(1'b1), .ram_dout(a_ram_dout), .ram_din(a_ram_din),
        .dev_addr(a_dev_addr), .dev_sel(a_dev_sel), .dev_we(a_dev_we), .dev_din(a_dev_din), .dev_q(a_nvq)
    );
    // as msx_system.sv builds them (the machine's images only: generation 0 mounts nothing)
    wire   [2:0] nv_own = a_gen == 8'd0 ? 3'd0 : a_present;
    wire   [1:0] nv_kind[3];
    assign nv_kind[0] = nv_own[0] ? 2'd1 : 2'd0;
    assign nv_kind[1] = nv_own[1] ? 2'd2 : 2'd0;
    assign nv_kind[2] = nv_own[2] ? 2'd2 : 2'd0;
    wire  [31:0] nv_key[3];
    wire [255:0] nv_id[3];
    assign nv_key[0] = 32'd0; assign nv_key[1] = 32'd0; assign nv_key[2] = 32'd0;
    assign nv_id[0] = 256'd0; assign nv_id[1] = 256'd0; assign nv_id[2] = 256'd0;
    nvram_hps #(.VD_BASE(8'd3)) nvram_hps (
        .clk(clk_a), .io_din(a_ext_din), .io_strobe(a_ext_strobe), .io_enable(a_ext_enable), .io_dout(a_ext_dout), .dout_en(a_ext_dout_en),
        .gen(a_gen), .kind(nv_kind), .sectors(a_sectors), .key(nv_key), .id(nv_id), .ack_wr(a_ack_wr), .ack_gen(a_ack_gen), .hello(a_hello)
    );
endmodule
