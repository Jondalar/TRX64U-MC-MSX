// SPDX-License-Identifier: GPL-3.0-or-later
// The equivalence bench of WP-R1 (docs/specs/msx-architecture.md 9.5, "The equivalence bench"): the vendored memory_upload (the copy as compiled until R1, rtl/patched/memory_upload.sv) with the
// real ddram.sv behind it, fed by a model of the DDR3 (tb_loader.cpp), and our msx_loader fed by the app's writes (msxload), side by side. Both show msx_system the same ports; this file
// flattens what msx_system reads into bit vectors, one section each, in the same layout for both, so that the C++ side compares them. Nothing here is part of the core.
module tb_loader (
    input             clk,
    // msx_loader's write side
    input             ld_we,
    input      [11:0] ld_addr,
    input       [7:0] ld_wdata,
    input             load_hold,
    // what both are asked
    input       [5:0] layout_id,
    input             firmware_sw,
    // memory_upload's inputs
    input             ioctl_download,
    input      [15:0] ioctl_index,
    input      [26:0] ioctl_addr,
    input             rom_eject,
    input             reload,
    input       [3:0] cart_a,
    input       [3:0] cart_b,
    input      [15:0] sdram_sz,
    // the Avalon side of ddram.sv
    input      [63:0] DDRAM_DOUT,
    input             DDRAM_DOUT_READY,
    output            DDRAM_RD,
    output     [28:0] DDRAM_ADDR,
    // what memory_upload writes into system memory
    output            mem_cs,
    output     [26:0] mem_addr,
    output      [7:0] mem_data,
    output            up_done,
    output            up_busy,
    output      [3:0] up_error,
    output            up_fw_switch,
    output    [255:0] up_machine_id,
    output     [63:0] up_rom_crc,
    output      [4:0] up_main_ram,
    output logic [271:0] up_flash,
    // the sections, both sides
    output     [65:0] up_slot, ld_slot,
    output logic [171:0] up_sram, ld_sram,
    output logic [2975:0] up_iodev, ld_iodev,
    output logic [279:0] up_iomem, ld_iomem,
    output logic [39:0] up_exp, ld_exp,
    output     [15:0] up_cfg, ld_cfg
);
    // ---- the vendored side
    memory_bus_if mb ();
    assign mb.sdram_ready = 1'b1;
    assign mb.sdram_done  = 1'b1;
    assign mb.q           = 8'h00;
    assign mem_cs   = mb.ram_cs;
    assign mem_addr = mb.addr;
    assign mem_data = mb.data;

    MSX::config_cart_t cart_conf[2];
    assign cart_conf[0].typ = cart_typ_t'(cart_a);
    assign cart_conf[1].typ = cart_typ_t'(cart_b);

    wire [27:0] ddr3_addr;
    wire        ddr3_rd, ddr3_request, ddr3_ready;
    wire  [7:0] ddr3_dout;
    MSX::kb_memory_t       kb;
    MSX::slot_expander_t   u_exp[4];
    MSX::block_t           u_block;
    MSX::lookup_RAM_t      u_ram, u_main_ram_mem;
    MSX::lookup_SRAM_t     u_sram[4];
    MSX::main_ram_t        u_main_ram;
    MSX::io_device_t       u_io[32][3];
    MSX::io_device_mem_ref_t u_iomem[8];
    MSX::msx_config_t      u_cfg;
    MSX::flash_area_t      u_flash[4];
    error_t                u_error;
    MSX::cart_report_t     u_report[2];
    wire        u_reset, u_upload, u_load_sram, u_pending, u_done;
    wire [255:0] u_machine_id;
    wire  [31:0] u_rom_crc[2];

    memory_upload memory_upload (
        .clk(clk), .upload(u_upload), .ioctl_download(ioctl_download), .ioctl_index(ioctl_index), .ioctl_addr(ioctl_addr),
        .rom_eject(rom_eject), .reload(reload), .ddr3_addr(ddr3_addr), .ddr3_rd(ddr3_rd), .ddr3_dout(ddr3_dout), .ddr3_ready(ddr3_ready),
        .ddr3_request(ddr3_request), .memory_bus(mb), .kb_upload_memory(kb), .slot_expander(u_exp), .layout_id(layout_id), .active_block(u_block),
        .active_RAM(u_ram), .main_RAM(u_main_ram_mem), .firmware_sw(firmware_sw), .fw_switch(up_fw_switch), .lookup_SRAM(u_sram), .main_ram(u_main_ram),
        .cart_conf(cart_conf), .sdram_sz(sdram_sz), .io_device(u_io), .io_memory(u_iomem), .msx_config(u_cfg), .load_sram(u_load_sram), .nv_wait(1'b0),
        .upload_pending(u_pending), .upload_busy(up_busy), .machine_id(u_machine_id), .rom_crc(u_rom_crc), .flash_area(u_flash), .error(u_error),
        .reset(u_reset), .done(u_done), .cart_report(u_report));
    assign up_done = u_done;
    assign up_error = u_error;
    assign up_machine_id = u_machine_id;
    assign up_rom_crc = {u_rom_crc[1], u_rom_crc[0]};
    assign up_main_ram = {u_main_ram.en, u_main_ram.ref_ram};

    // msx_system gives ddram the registered core reset (it includes memory_upload's reset)
    logic reset_q = 1'b1;
    always_ff @(posedge clk) reset_q <= u_reset;
    ddram ddram (
        .reset(reset_q), .DDRAM_CLK(clk), .DDRAM_BUSY(1'b0), .DDRAM_BURSTCNT(), .DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
        .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(), .DDRAM_BE(), .DDRAM_WE(), .addr(ddr3_addr), .dout(ddr3_dout), .din(8'h00), .we(1'b0), .rd(ddr3_rd), .ready(ddr3_ready), .dout64());

    // ---- our side
    MSX::slot_expander_t   l_exp[4];
    MSX::block_t           l_block;
    MSX::lookup_RAM_t      l_ram;
    MSX::lookup_SRAM_t     l_sram[4];
    MSX::io_device_t       l_io[32][3];
    MSX::io_device_mem_ref_t l_iomem[8];
    MSX::msx_config_t      l_cfg;
    wire l_reset;
    msx_loader msx_loader (
        .wclk(clk), .ld_we(ld_we), .ld_addr(ld_addr), .ld_wdata(ld_wdata), .load_hold(load_hold), .reset(l_reset), .layout_id(layout_id), .firmware_sw(firmware_sw),
        .active_block(l_block), .active_RAM(l_ram), .slot_expander(l_exp), .lookup_SRAM(l_sram), .io_device(l_io), .io_memory(l_iomem), .msx_config(l_cfg));

    // ---- the sections
    function automatic logic [65:0]  f_slot(input MSX::block_t b, input MSX::lookup_RAM_t r);
        return {b.ref_ram, b.ref_sram, b.offset_ram, b.device_ref, b.mapper, b.mapper_param, b.cart_num, b.external, r.addr, r.size, r.ro};
    endfunction
    function automatic logic [15:0] f_cfg(input MSX::msx_config_t c);
        return {c.cpu, c.wait_count, c.cpu_clock_sel, c.cmos_z80, c.vdp_io_wait, c.fdd};
    endfunction
    assign up_slot = f_slot(u_block, u_ram);
    assign ld_slot = f_slot(l_block, l_ram);
    assign up_cfg  = f_cfg(u_cfg);
    assign ld_cfg  = f_cfg(l_cfg);
    always_comb begin
        for (int i = 0; i < 4; i++) begin
            up_sram[43*i +: 43] = {u_sram[i].addr, u_sram[i].size};
            ld_sram[43*i +: 43] = {l_sram[i].addr, l_sram[i].size};
            up_exp[10*i +: 10]  = {u_exp[i].en, u_exp[i].wo, u_exp[i].init};
            ld_exp[10*i +: 10]  = {l_exp[i].en, l_exp[i].wo, l_exp[i].init};
            up_flash[68*i +: 68] = {u_flash[i].en, u_flash[i].addr, u_flash[i].lo, u_flash[i].size};
        end
        for (int i = 0; i < 8; i++) begin
            up_iomem[35*i +: 35] = {u_iomem[i].memory, u_iomem[i].memory_size};
            ld_iomem[35*i +: 35] = {l_iomem[i].memory, l_iomem[i].memory_size};
        end
        for (int t = 0; t < 32; t++)
            for (int k = 0; k < 3; k++) begin
                up_iodev[31*(3*t+k) +: 31] = {u_io[t][k].enable, u_io[t][k].mem_ref, u_io[t][k].device_ref, u_io[t][k].param, u_io[t][k].port, u_io[t][k].mask};
                ld_iodev[31*(3*t+k) +: 31] = {l_io[t][k].enable, l_io[t][k].mem_ref, l_io[t][k].device_ref, l_io[t][k].param, l_io[t][k].port, l_io[t][k].mask};
            end
    end
endmodule
