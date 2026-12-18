// SPDX-License-Identifier: GPL-3.0-or-later
// The SystemVerilog shell of the MSX core (docs/specs/msx-architecture.md 2.1): msx_system's ports are interfaces, interface arrays and package structs
// (msx_system.sv:22,44-45,64-67), and tools/build_core.tcl reads a .v without -sv and layer2 as plain Verilog, so this module holds the interface
// instances, the patched msx_system, blockDevMux, clock.sv and ddram.sv, and shows flat ports. layer2_msx.v and the Verilog blocks (WP3a ...) sit on these ports.
//
// What MiSTer's MSX.sv did around msx_system and what stays out of this file:
//   clk            the machine clock, 21.477273 MHz, the gated one (the gate is WP3a). clock.sv makes the clock enables from it; clk_mem is the same clock
//                  (flash.sv takes it as clk_sdram and never uses it).
//   status ...     hps_io's status word, OSD flags, keys, mouse, joysticks, download, RTC: inputs, the registers of WP3a / WP11 / WP12 drive them.
//                  sdram_sz is fixed here: bit 15 valid, bit 14 clear, size code 1 = 32 MiB (memory_upload.sv:164-167); the SD card image, the UART and
//                  the ext. SD card of MiSTer are tied idle (uart_rx is instantiated by msx_system.sv:247; uart_speed 115200, rx high).
//   hps_ext_*      Main_MiSTer's EXT_BUS port of nvram_hps (the NV protocol, WP3a / WP10).
//   hps_sd_*       blockDevMux's HPS side: VD 0 = SD card (tied idle here), 1..2*N_FDC = the FDD drives, the last 3 = the SRAM images (WP7 / WP10).
//   video_*, audio the machine's picture and sound (WP5, WP6), `pause` and the LEDs.
//   ch1..ch3       system_memory's three request channels, byte wide; ch4 (the OPL4 sample memory) is idle: dev_opl4 is a stub (WP4).
//   DDRAM_*        ddram.sv's Avalon master (the cassette image and the configuration upload read the DDR2 through it); `ddram` is unchanged (3.5).
//   nv_busy, upload_busy, nv_dirty  the patched outputs of msx_system (rtl/patched/msx_system.sv.diff): the save window and the load sequence (4.2, 4.5).
module msx_top #(
    parameter int VDNUM = 6                 // 1 + 2*MSX::N_FDC + 3, checked below
) (
    input                          clk,
    input                          rst_core_async,
    output                         reset,

    // the register bundle of docs/specs/msx-architecture.md 9.5 (WP3a): the loader bus on cpu_clk (write side of the tables WP-R1 builds, written only under
    // the load hold, read on `clk`: two asynchronous groups, quasi-static, rtl/msx_clk.v and msx.xdc) and the load hold (CTRL b2 on `clk`: upload_reset).
    // status, ps2_key, led_kana and led_caps below are its other four members. The loader bus and the load hold go to msx_loader (inside msx_system, WP-R1).
    input                          cpu_clk,
    input                          ld_we,
    input                   [11:0] ld_addr,
    input                    [7:0] ld_wdata,
    input                          load_hold,

    input                  [127:0] status,
    output                  [15:0] status_menumask,
    output                         info_req,
    output                   [7:0] info,
    input                   [10:0] ps2_key,
    input                   [24:0] ps2_mouse,
    input                    [5:0] joy_a,
    input                    [5:0] joy_b,
    input                          ioctl_download,
    input                   [15:0] ioctl_index,
    input                   [26:0] ioctl_addr,
    input                   [64:0] rtc,
    input                          osd_status,
    input                          tape_adc,

    input                   [15:0] hps_ext_din,
    input                          hps_ext_strobe,
    input                          hps_ext_enable,
    output                  [15:0] hps_ext_dout,
    output                         hps_ext_dout_en,

    output       [32*VDNUM-1:0]    hps_sd_lba,
    output       [6*VDNUM-1:0]     hps_sd_blk_cnt,
    output       [VDNUM-1:0]       hps_sd_rd,
    output       [VDNUM-1:0]       hps_sd_wr,
    input        [VDNUM-1:0]       hps_sd_ack,
    input                   [13:0] hps_sd_buff_addr,
    input                    [7:0] hps_sd_buff_dout,
    output       [8*VDNUM-1:0]     hps_sd_buff_din,
    input                          hps_sd_buff_wr,
    input        [VDNUM-1:0]       hps_img_mounted,
    input                   [63:0] hps_img_size,
    input                          hps_img_readonly,

    output                   [7:0] video_r,
    output                   [7:0] video_g,
    output                   [7:0] video_b,
    output                         video_de,
    output                         video_hs,
    output                         video_vs,
    output                         video_hblank,
    output                         video_vblank,
    output                         video_ce_pix,
    output                         video_interlace,
    output                         video_f1,
    output                  [15:0] audio_l,
    output                  [15:0] audio_r,
    output                         led_turbo,
    output                         led_pause,
    output                         led_fdd,
    output                         led_caps,
    output                         led_kana,
    output                         led_r800,
    output                         pause,

    output                  [26:0] ch1_addr,
    output                   [7:0] ch1_data,
    output                         ch1_rnw,
    output                         ch1_sram_cs,
    output                         ch1_ram_cs,
    input                    [7:0] ch1_q,
    input                          ch1_ready,
    input                          ch1_done,
    output                  [26:0] ch2_addr,
    output                   [7:0] ch2_data,
    output                         ch2_rnw,
    output                         ch2_sram_cs,
    output                         ch2_ram_cs,
    input                    [7:0] ch2_q,
    input                          ch2_ready,
    input                          ch2_done,
    output                  [26:0] ch3_addr,
    output                   [7:0] ch3_data,
    output                         ch3_rnw,
    output                         ch3_sram_cs,
    output                         ch3_ram_cs,
    input                    [7:0] ch3_q,
    input                          ch3_ready,
    input                          ch3_done,
    output                         cpu_phase,
    output                         cpu_phase_next,
    output                         cpu_acc_start,
    output                         cpu_mem_free,

    input                          DDRAM_BUSY,
    output                   [7:0] DDRAM_BURSTCNT,
    output                  [28:0] DDRAM_ADDR,
    input                   [63:0] DDRAM_DOUT,
    input                          DDRAM_DOUT_READY,
    output                         DDRAM_RD,
    output                  [63:0] DDRAM_DIN,
    output                   [7:0] DDRAM_BE,
    output                         DDRAM_WE,

    output                         nv_busy,
    output                         upload_busy,
    output                         nv_dirty,

    // the sector side (msx_secbuf in layer2_msx; docs/handover/m1-r4a.md): the drives the machine has, the timebase of a spinning disk, the drives' state, the sector port of the floppy face
    output                   [1:0] fdd_en,
    input                          fdd_t_ms,
    input                          fdd_t_byte,
    input                          fdd_t_rot0,
    input                          fdd_t_idxw,
    input                    [1:0] fdd_d_present,
    input                    [1:0] fdd_d_ds,
    input                    [1:0] fdd_d_spt8,
    input                    [1:0] fdd_d_ro,
    input                    [1:0] fdd_d_gen,
    output                         fdd_sp_req,
    output                   [1:0] fdd_sp_op,
    output                         fdd_sp_drv,
    output                  [11:0] fdd_sp_lba,
    input                          fdd_sp_ack,
    output                   [8:0] fdd_sp_ra,
    input                    [7:0] fdd_sp_rq,
    output                         fdd_sp_we,
    output                   [8:0] fdd_sp_wa,
    output                   [7:0] fdd_sp_wd
);

    // blockDevMux numbers 1 SD card, then the FDD drives (2 per FDC position: msx_system's block_device_FDD[2*N_FDC]), then NVNUM = 3 SRAM images
    // (msx_system's block_device_NV[3]; nvram_hps VD_BASE = 1 + 2*N_FDC)
    localparam int NVNUM = 3;
    localparam int FDNUM = 2 * MSX::N_FDC;
    generate
        if (VDNUM != 1 + FDNUM + NVNUM) begin : g_vdnum
            msx_top_vdnum_is_not_1_plus_drives_plus_3 vdnum_mismatch ();
        end
    endgenerate

    // ---- clock ----
    clock_bus_if clock_bus (.clk(clk), .clk_mem(clk));
    clock clock_gen (.clock_bus(clock_bus));

    // ---- interfaces of msx_system's ports ----
    block_device_if block_device_FDD[FDNUM] ();
    block_device_if block_device_NV[NVNUM] ();
    block_device_if block_device_SD ();
    ext_sd_card_if  ext_SD_card_bus ();
    memory_bus_if   memory_bus_ch1 ();
    memory_bus_if   memory_bus_ch2 ();
    memory_bus_if   memory_bus_ch3 ();
    wave_bus_if     wave_bus_ch4 ();

    // no SD card, no OPL4 memory: what the MiSTer framework gave an absent SD card and SDRAM channel
    assign ext_SD_card_bus.data_from_SD = 8'hFF;
    assign ext_SD_card_bus.busy         = 1'b0;
    assign wave_bus_ch4.ack             = 1'b0;
    assign wave_bus_ch4.rdata           = 16'h0000;

    // no machine drives block_device_FDD any more (the floppy is msx_secbuf's); blockDevMux keeps its slots until WP-R2 takes the NV side out and with it the mux
    genvar gd;
    generate
        for (gd = 0; gd < FDNUM; gd++) begin : g_fdd_idle
            assign block_device_FDD[gd].rd       = 1'b0;
            assign block_device_FDD[gd].wr       = 1'b0;
            assign block_device_FDD[gd].lba      = 32'd0;
            assign block_device_FDD[gd].blk_cnt  = 6'd0;
            assign block_device_FDD[gd].buff_din = 8'd0;
        end
    endgenerate

    assign block_device_SD.rd       = 1'b0;
    assign block_device_SD.wr       = 1'b0;
    assign block_device_SD.lba      = 32'd0;
    assign block_device_SD.blk_cnt  = 6'd0;
    assign block_device_SD.buff_din = 8'd0;

    assign memory_bus_ch1.q           = ch1_q;
    assign memory_bus_ch1.sdram_ready = ch1_ready;
    assign memory_bus_ch1.sdram_done  = ch1_done;
    assign ch1_addr = memory_bus_ch1.addr;  assign ch1_data = memory_bus_ch1.data;  assign ch1_rnw = memory_bus_ch1.rnw;
    assign ch1_sram_cs = memory_bus_ch1.sram_cs;  assign ch1_ram_cs = memory_bus_ch1.ram_cs;
    assign memory_bus_ch2.q           = ch2_q;
    assign memory_bus_ch2.sdram_ready = ch2_ready;
    assign memory_bus_ch2.sdram_done  = ch2_done;
    assign ch2_addr = memory_bus_ch2.addr;  assign ch2_data = memory_bus_ch2.data;  assign ch2_rnw = memory_bus_ch2.rnw;
    assign ch2_sram_cs = memory_bus_ch2.sram_cs;  assign ch2_ram_cs = memory_bus_ch2.ram_cs;
    assign memory_bus_ch3.q           = ch3_q;
    assign memory_bus_ch3.sdram_ready = ch3_ready;
    assign memory_bus_ch3.sdram_done  = ch3_done;
    assign ch3_addr = memory_bus_ch3.addr;  assign ch3_data = memory_bus_ch3.data;  assign ch3_rnw = memory_bus_ch3.rnw;
    assign ch3_sram_cs = memory_bus_ch3.sram_cs;  assign ch3_ram_cs = memory_bus_ch3.ram_cs;

    // ---- the machine ----
    wire        [5:0] joy[2];
    assign joy[0] = joy_a;
    assign joy[1] = joy_b;

    MSX::msx_config_t msx_config;
    MSX::video_t      video_bus;
    MSX::leds_t       leds;
    wire              uart_txd;

    wire       [27:0] ddr3_addr;
    wire              ddr3_rd, ddr3_we;
    wire        [7:0] ddr3_din, ddr3_dout;
    wire              ddr3_ready;

    msx_system msx_system (
        .clock_bus(clock_bus),
        .rst_core_async(rst_core_async),
        .reset(reset),
        .status(status),
        .status_menumask(status_menumask),
        .info_req(info_req),
        .info(info),
        .ps2_key(ps2_key),
        .ps2_mouse(ps2_mouse),
        .joy(joy),
        .ioctl_download(ioctl_download),
        .ioctl_index(ioctl_index),
        .ioctl_addr(ioctl_addr),
        .rtc(rtc),
        .sdram_sz(16'h8001),
        .uart_speed(32'd115200),
        .img_readonly(1'b0),
        .img_size(64'd0),
        .sd_img_mounted(1'b0),
        .osd_status(osd_status),
        .fdd_t_ms(fdd_t_ms), .fdd_t_byte(fdd_t_byte), .fdd_t_rot0(fdd_t_rot0), .fdd_t_idxw(fdd_t_idxw),
        .fdd_d_present(fdd_d_present), .fdd_d_ds(fdd_d_ds), .fdd_d_spt8(fdd_d_spt8), .fdd_d_ro(fdd_d_ro), .fdd_d_gen(fdd_d_gen),
        .fdd_sp_req(fdd_sp_req), .fdd_sp_op(fdd_sp_op), .fdd_sp_drv(fdd_sp_drv), .fdd_sp_lba(fdd_sp_lba), .fdd_sp_ack(fdd_sp_ack),
        .fdd_sp_ra(fdd_sp_ra), .fdd_sp_rq(fdd_sp_rq), .fdd_sp_we(fdd_sp_we), .fdd_sp_wa(fdd_sp_wa), .fdd_sp_wd(fdd_sp_wd),
        .block_device_NV(block_device_NV),
        .hps_ext_din(hps_ext_din),
        .hps_ext_strobe(hps_ext_strobe),
        .hps_ext_enable(hps_ext_enable),
        .hps_ext_dout(hps_ext_dout),
        .hps_ext_dout_en(hps_ext_dout_en),
        .msx_config(msx_config),
        .video_bus(video_bus),
        .audio_L(audio_l),
        .audio_R(audio_r),
        .led_turbo(led_turbo),
        .led_pause(led_pause),
        .leds(leds),
        .pause(pause),
        .uart_rxd(1'b1),
        .uart_txd(uart_txd),
        .tape_adc(tape_adc),
        .ext_SD_card_bus(ext_SD_card_bus),
        .memory_bus_sdram_ch1(memory_bus_ch1),
        .memory_bus_sdram_ch2(memory_bus_ch2),
        .memory_bus_sdram_ch3(memory_bus_ch3),
        .wave_bus_sdram_ch4(wave_bus_ch4),
        .cpu_phase(cpu_phase),
        .cpu_phase_next(cpu_phase_next),
        .cpu_acc_start(cpu_acc_start),
        .cpu_mem_free(cpu_mem_free),
        .ddr3_addr(ddr3_addr),
        .ddr3_rd(ddr3_rd),
        .ddr3_we(ddr3_we),
        .ddr3_din(ddr3_din),
        .ddr3_dout(ddr3_dout),
        .ddr3_ready(ddr3_ready),
        .nv_busy(nv_busy),
        .upload_busy(upload_busy),
        .nv_dirty(nv_dirty),
        .ld_clk(cpu_clk),
        .ld_we(ld_we),
        .ld_addr(ld_addr),
        .ld_wdata(ld_wdata),
        .load_hold(load_hold)
    );

    assign video_r         = video_bus.R;
    assign video_g         = video_bus.G;
    assign video_b         = video_bus.B;
    assign video_de        = video_bus.DE;
    assign video_hs        = video_bus.HS;
    assign video_vs        = video_bus.VS;
    assign video_hblank    = video_bus.hblank;
    assign video_vblank    = video_bus.vblank;
    assign video_ce_pix    = video_bus.ce_pix;
    assign video_interlace = video_bus.interlace;
    assign video_f1        = video_bus.f1;
    assign led_fdd         = leds.fdd;
    assign fdd_en          = msx_config.fdd[1:0];
    assign led_caps        = leds.caps;
    assign led_kana        = leds.kana;
    assign led_r800        = leds.r800;

    // ---- DDR2 staging: ddram.sv unchanged, on the machine clock ----
    ddram ddram (
        .reset(reset),
        .DDRAM_CLK(clk),
        .DDRAM_BUSY(DDRAM_BUSY),
        .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
        .DDRAM_ADDR(DDRAM_ADDR),
        .DDRAM_DOUT(DDRAM_DOUT),
        .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
        .DDRAM_RD(DDRAM_RD),
        .DDRAM_DIN(DDRAM_DIN),
        .DDRAM_BE(DDRAM_BE),
        .DDRAM_WE(DDRAM_WE),
        .addr(ddr3_addr),
        .dout(ddr3_dout),
        .din(ddr3_din),
        .we(ddr3_we),
        .rd(ddr3_rd),
        .ready(ddr3_ready),
        .dout64()
    );

    // ---- the sector side: blockDevMux, its unpacked arrays shown as flat vectors ----
    logic [31:0] sd_lba[VDNUM];
    wire   [5:0] sd_blk_cnt[VDNUM];
    wire   [7:0] sd_buff_din[VDNUM];

    blockDevMux #(.VDNUM(VDNUM), .NVNUM(NVNUM)) block_dev_mux (
        .clk(clk),
        .reset(reset),
        .msx_config(msx_config),
        .sd_lba(sd_lba),
        .sd_blk_cnt(sd_blk_cnt),
        .sd_rd(hps_sd_rd),
        .sd_wr(hps_sd_wr),
        .sd_ack(hps_sd_ack),
        .sd_buff_addr(hps_sd_buff_addr),
        .sd_buff_dout(hps_sd_buff_dout),
        .sd_buff_din(sd_buff_din),
        .sd_buff_wr(hps_sd_buff_wr),
        .img_mounted(hps_img_mounted),
        .img_size(hps_img_size),
        .img_readonly(hps_img_readonly),
        .block_device_FDD(block_device_FDD),
        .block_device_SD(block_device_SD),
        .block_device_NV(block_device_NV)
    );

    genvar g;
    generate
        for (g = 0; g < VDNUM; g++) begin : g_hps
            assign hps_sd_lba[32*g +: 32]     = sd_lba[g];
            assign hps_sd_blk_cnt[6*g +: 6]   = sd_blk_cnt[g];
            assign hps_sd_buff_din[8*g +: 8]  = sd_buff_din[g];
        end
    endgenerate
endmodule
