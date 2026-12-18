// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): WP19: SaveStateBus port, words 0x058-0x05A (one per instance); see dac.sv.diff
// DAC device
//
// Copyright (c) 2025 Molekula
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


// 8-bit DAC in the memory of its block. Written by any write to 4000-7FFF with address bit 4
// = 0 (Konami Synthesizer), or with param bit 0 by the strobe of the mapper (KUC: device_bus.we).
module dev_dac (
    cpu_bus_if.device_mp   cpu_bus,
    clock_bus_if.base_mp   clock_bus,
    input  MSX::block_info_t block_info,
    input  MSX::device_bus_t device_bus,
    input MSX::io_device_t io_device[3],
    output MSX::sound_t    sound,

    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

    localparam [9:0] SS_IDX_DAC0 = 10'h058;     // + instance 0..2

function automatic signed [15:0] scale(input logic [7:0] v);
    return ($signed({8'b0, v}) - 16'sd128) <<< 7; 
endfunction

    logic [7:0] audio_dac[3];
    logic [63:0] ss_dout_ar[3];
    logic [63:0] ss_or;
    logic cs;

    always_comb begin
        sound = '0;
        for (int i = 0; i < MSX::N_DAC; i++)
            if (io_device[i].enable) sound += scale(audio_dac[i]);
    end

    assign cs = cpu_bus.addr[15:14] == 2'b01 && ~cpu_bus.addr[4] && cpu_bus.mreq && cpu_bus.wr && cpu_bus.req;

    always_comb begin : ss_dout_mux
        ss_or = 64'd0;
        for (int k = 0; k < MSX::N_DAC; k++) ss_or |= ss_dout_ar[k];
    end
    assign SaveStateBus_Dout = ss_or;

    genvar i;
    generate for (i=0; i<MSX::N_DAC; i++) begin : g_dac
        // SaveStateBus word 0x058 + i: [7:0] audio_dac[i]
        assign ss_dout_ar[i] = SaveStateBus_Adr == SS_IDX_DAC0 + 10'(i) ? {56'd0, audio_dac[i]} : 64'd0;
        always_ff @(posedge cpu_bus.clk) begin
            if (SaveStateBus_act) begin
                if (SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_DAC0 + 10'(i)) audio_dac[i] <= SaveStateBus_Din[7:0];
            end else
            if (cpu_bus.reset)
                audio_dac[i] <= 8'h80;                          // silence, as openMSX
            else if ((io_device[i].param[0] ? device_bus.we && cpu_bus.req : cs) &&
                     io_device[i].enable && io_device[i].device_ref == block_info.device_ref)
                audio_dac[i] <= cpu_bus.data;
        end
    end endgenerate   

endmodule
