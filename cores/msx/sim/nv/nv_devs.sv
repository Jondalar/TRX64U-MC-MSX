// SPDX-License-Identifier: GPL-3.0-or-later
// The bench's copy of the nvram section of the vendored devices.sv (devices.sv:274-307, 357-366): the three real device modules with their nvram port, the select
// register and the mux of nvram_q, driven by CPU I/O cycles from the bench. Both arms of sim/nv/ use one each, so the two see the same devices. Nothing here is part of the core.
module nv_devs (
    input             clk,
    input             reset,
    input             sram_init,
    // CPU I/O cycle (one clock = one cycle)
    input             iorq,
    input             wr,
    input      [15:0] addr,
    input       [7:0] data,
    // which devices answer
    input             rtc_en,
    input             matsu_en,
    input             s1985_en,
    // the nvram port
    input MSX::nvram_dev_t nvram_dev,
    output      [7:0] nvram_q,
    output            nvram_wr
);
    cpu_bus_if cpu_bus (.clk(clk), .reset(reset));
    assign cpu_bus.mreq = 1'b0;
    assign cpu_bus.iorq = iorq;
    assign cpu_bus.rd   = 1'b0;
    assign cpu_bus.wr   = wr;
    assign cpu_bus.m1   = 1'b0;
    assign cpu_bus.halt = 1'b0;
    assign cpu_bus.rfsh = 1'b0;
    assign cpu_bus.addr = addr;
    assign cpu_bus.data = data;
    assign cpu_bus.req  = iorq;
    assign cpu_bus.int_rq = 1'b0;

    clock_bus_if clock_bus (.clk(clk), .clk_mem(clk));
    assign clock_bus.ce_10m7_p = 1'b0; assign clock_bus.ce_10m7_n = 1'b0;
    assign clock_bus.ce_5m39_p = 1'b0; assign clock_bus.ce_5m39_n = 1'b0;
    assign clock_bus.ce_3m58_p = 1'b0; assign clock_bus.ce_3m58_n = 1'b0;
    assign clock_bus.ce_7m16_n = 1'b0; assign clock_bus.ce_1m79_n = 1'b0;
    assign clock_bus.ce_1k = 1'b0;     assign clock_bus.ce_10hz = 1'b0;

    MSX::io_device_t io_rtc[3], io_matsu[3], io_s1985[3];
    always_comb begin
        for (int i = 0; i < 3; i++) begin io_rtc[i] = '0; io_matsu[i] = '0; io_s1985[i] = '0; end
        io_rtc[0].mask   = 8'hFE; io_rtc[0].port   = 8'hB4; io_rtc[0].enable   = rtc_en;
        io_matsu[0].mask = 8'hF0; io_matsu[0].port = 8'h40; io_matsu[0].enable = matsu_en; io_matsu[0].param = 8'h02;   // SRAM present, no turbo
        io_s1985[0].mask = 8'hF0; io_s1985[0].port = 8'h40; io_s1985[0].enable = s1985_en;
    end

    wire  [7:0] matsushita_nv_q, rtc_nv_q, s1985_nv_q;
    wire        matsushita_nv_wr, rtc_nv_wr, s1985_nv_wr;
    logic [1:0] nvram_sel_q;
    always_ff @(posedge clk) nvram_sel_q <= nvram_dev.sel;
    assign nvram_q  = nvram_sel_q == 2'd2 ? s1985_nv_q : nvram_sel_q == 2'd1 ? matsushita_nv_q : rtc_nv_q;
    assign nvram_wr = matsushita_nv_wr || rtc_nv_wr || s1985_nv_wr;

    wire [7:0] d_matsu, d_s1985, d_rtc;
    MSX::cpu_speed_t speed;
    dev_matsushita dev_matsushita (
        .cpu_bus(cpu_bus), .io_device(io_matsu), .hard_reset(reset), .sram_init(sram_init), .firmware_sw(1'b0),
        .data(d_matsu), .cpu_speed(speed),
        .nv_addr(nvram_dev.addr), .nv_we(nvram_dev.we && nvram_dev.sel == 2'd1), .nv_din(nvram_dev.din),
        .nv_q(matsushita_nv_q), .nv_wr(matsushita_nv_wr)
    );
    dev_s1985 dev_s1985 (
        .cpu_bus(cpu_bus), .io_device(io_s1985), .sram_init(sram_init), .data(d_s1985),
        .nv_addr(nvram_dev.addr[3:0]), .nv_we(nvram_dev.we && nvram_dev.sel == 2'd2), .nv_din(nvram_dev.din),
        .nv_q(s1985_nv_q), .nv_wr(s1985_nv_wr)
    );
    dev_rtc dev_rtc (
        .cpu_bus(cpu_bus), .clock_bus(clock_bus), .io_device(io_rtc), .rtc_time(65'd0), .sram_init(sram_init), .data(d_rtc),
        .nv_addr(nvram_dev.addr[5:0]), .nv_we(nvram_dev.we && nvram_dev.sel == 2'd0), .nv_din(nvram_dev.din),
        .nv_q(rtc_nv_q), .nv_wr(rtc_nv_wr)
    );
endmodule
