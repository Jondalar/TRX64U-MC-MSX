// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): WP19: SaveStateBus state port (bank, sramBank, sramEnable, sramShown); see ascii8.sv.diff
// ASCII8 mapper
//
// Copyright (c) 2024-2025 Molekula
//
// This program is free software: you can redistribute it and/or modify it under the terms of
// the GNU General Public License as published by the Free Software Foundation, either version 3
// of the License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
// without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
// See the GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along with this program.
// If not, see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

module mapper_ascii8 (
    cpu_bus_if.device_mp    cpu_bus,
    output MSX::mapper_out_t out,
    input  MSX::block_info_t block_info,
    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

    localparam [9:0] SS_IDX_BANK = 10'h080;
    localparam [9:0] SS_IDX_SRAMBANK = 10'h081;
    localparam [9:0] SS_IDX_FLAGS = 10'h082;

    wire cs, mapped, mode_wizardy, mode_koei, mapper_en;

    assign mapped       = ^cpu_bus.addr[15:14];

    assign mapper_en    = (block_info.typ == MAPPER_ASCII8) |
                          (block_info.typ == MAPPER_KOEI) |
                          (block_info.typ == MAPPER_WIZARDY);

    assign mode_wizardy = (block_info.typ == MAPPER_WIZARDY);
    assign mode_koei    = (block_info.typ == MAPPER_KOEI);

    assign cs           = mapped & mapper_en & cpu_bus.mreq;

    logic [7:0] bank[2][4];
    logic [7:0] sramBank[2][4];
    logic [7:0] sramEnable[2];      // regions with the SRAM writable (sramPages)
    logic [7:0] sramShown[2];       // regions showing the SRAM (openMSX setBank: also read-only)

    wire        sram_exists   = (block_info.sram_size > 0);
    wire  [7:0] sram_mask     = (block_info.sram_size[10:3] > 0) ?
                                (block_info.sram_size[10:3] - 8'd1) : 8'd0;

    wire  [7:0] sramEnableBit = mode_wizardy ? 8'h80 : block_info.rom_size[20:13];
    wire  [7:0] sramPages     = mode_koei ? 8'h34 : 8'h30;
    wire  [1:0] region        = cpu_bus.addr[12:11];
    wire  [7:0] bank_base     = bank[block_info.id][{cpu_bus.addr[15], cpu_bus.addr[13]}];
    wire  [7:0] sram_bank_base = sramBank[block_info.id][{cpu_bus.addr[15], cpu_bus.addr[13]}];

    always_ff @(posedge cpu_bus.clk) begin
        if (SaveStateBus_act) begin
            if (SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_BANK) begin
                bank[0][0] <= SaveStateBus_Din[7:0];
                bank[0][1] <= SaveStateBus_Din[15:8];
                bank[0][2] <= SaveStateBus_Din[23:16];
                bank[0][3] <= SaveStateBus_Din[31:24];
                bank[1][0] <= SaveStateBus_Din[39:32];
                bank[1][1] <= SaveStateBus_Din[47:40];
                bank[1][2] <= SaveStateBus_Din[55:48];
                bank[1][3] <= SaveStateBus_Din[63:56];
            end
            if (SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_SRAMBANK) begin
                sramBank[0][0] <= SaveStateBus_Din[7:0];
                sramBank[0][1] <= SaveStateBus_Din[15:8];
                sramBank[0][2] <= SaveStateBus_Din[23:16];
                sramBank[0][3] <= SaveStateBus_Din[31:24];
                sramBank[1][0] <= SaveStateBus_Din[39:32];
                sramBank[1][1] <= SaveStateBus_Din[47:40];
                sramBank[1][2] <= SaveStateBus_Din[55:48];
                sramBank[1][3] <= SaveStateBus_Din[63:56];
            end
            if (SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_FLAGS) begin
                sramEnable[0] <= SaveStateBus_Din[7:0];
                sramEnable[1] <= SaveStateBus_Din[15:8];
                sramShown[0] <= SaveStateBus_Din[23:16];
                sramShown[1] <= SaveStateBus_Din[31:24];
            end
        end else begin
        if (cpu_bus.reset) begin
            bank       <= '{'{default: '0},'{default: '0}};
            sramBank   <= '{'{default: '0},'{default: '0}};
            sramEnable <= '{default: '0};
            sramShown  <= '{default: '0};
        end else if (cs & cpu_bus.wr & (cpu_bus.addr[15:13] == 3'b011) && cpu_bus.req) begin
            if (((cpu_bus.data & sramEnableBit) != 0) && sram_exists) begin
                sramEnable[block_info.id] <= sramEnable[block_info.id] |
                                        ((8'b00000100 << region) & sramPages);
                sramShown[block_info.id]  <= sramShown[block_info.id] | (8'b00000100 << region);
                sramBank[block_info.id][region] <= cpu_bus.data & sram_mask;
            end else begin
                sramEnable[block_info.id] <= sramEnable[block_info.id] &
                                        ~(8'b00000100 << region);
                sramShown[block_info.id]  <= sramShown[block_info.id] & ~(8'b00000100 << region);
                bank[block_info.id][region] <= cpu_bus.data;
            end
        end
        end
    end

    wire        sram_en   = |((8'b00000001 << cpu_bus.addr[15:13]) & sramEnable[block_info.id]);
    wire        sram_show = |((8'b00000001 << cpu_bus.addr[15:13]) & sramShown[block_info.id]);
    // SRAM smaller than 8 KB is mirrored in the region (sram_size in KB)
    wire [12:0] sram_off  = block_info.sram_size >= 16'd8 ? cpu_bus.addr[12:0]
                                                          : cpu_bus.addr[12:0] & ({block_info.sram_size[2:0], 10'd0} - 13'd1);
    wire [26:0] sram_addr = {6'b0, sram_bank_base, sram_off};
    // a bank past the ROM end wraps (openMSX RomBlocks::setRom)
    wire [12:0] blocks    = {1'b0, block_info.rom_size[24:13]};
    wire [12:0] blk_mask  = blocks - 13'd1;
    wire  [7:0] rom_bank  = {5'd0, bank_base} < blocks ? bank_base : bank_base & blk_mask[7:0];
    wire [26:0] ram_addr  = {6'b0, rom_bank, cpu_bus.addr[12:0]};
    wire        ram_valid = (ram_addr < {2'b00, block_info.rom_size});

    wire sram_cs   = cs & ((sram_show & cpu_bus.rd) | (sram_en & cpu_bus.wr));
    wire ram_cs    = cs & ram_valid & ~sram_show & cpu_bus.rd;

    assign out.sram_cs = sram_cs;
    assign out.main_cs = 1'b0;
    assign out.ram_cs  = ram_cs;
    assign out.rnw     = ~(sram_cs & cpu_bus.wr);
    assign out.addr    = cs ? (sram_show ? sram_addr : ram_addr) : {27{1'b1}};

    // outputs not used by this mapper: neutral for the merge in mappers.sv
    assign out.data    = 8'hFF;


    // WP19: state words (spec docs/specs/msx-savestate.md)
    wire [63:0] ss_bank = {bank[1][3], bank[1][2], bank[1][1], bank[1][0], bank[0][3], bank[0][2], bank[0][1], bank[0][0]};
    wire [63:0] ss_srambank = {sramBank[1][3], sramBank[1][2], sramBank[1][1], sramBank[1][0], sramBank[0][3], sramBank[0][2], sramBank[0][1], sramBank[0][0]};
    wire [63:0] ss_flags = {32'd0, sramShown[1], sramShown[0], sramEnable[1], sramEnable[0]};
    assign SaveStateBus_Dout = (SaveStateBus_Adr == SS_IDX_BANK) ? ss_bank :
                               (SaveStateBus_Adr == SS_IDX_SRAMBANK) ? ss_srambank :
                               (SaveStateBus_Adr == SS_IDX_FLAGS) ? ss_flags : 64'd0;

endmodule
