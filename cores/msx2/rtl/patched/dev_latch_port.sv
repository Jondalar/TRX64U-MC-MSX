// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): output data_to_mapper declared logic (Vivado refuses a bare output driven in an always block); WP19: state port, words 0x051-0x053 (one per instance); see dev_latch_port.sv.diff
// Latch port device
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

module dev_latch_port (
    cpu_bus_if.device_mp    cpu_bus,
    input  MSX::device_bus_t device_bus,
    input  MSX::io_device_t io_device[3],
    output logic            [7:0] data_to_mapper,

    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

    localparam [9:0] SS_IDX_LATCH0 = 10'h051;     // + instance 0..2

    logic [7:0] data_to_mapper_ar[0:2];
    logic [63:0] ss_dout_ar[0:2];
    
    always_comb begin : output_mux
        data_to_mapper = 8'hFF;
        for (int i = 0; i < MSX::N_LATCH_PORT; i++) begin
            if (io_device[i].enable && io_device[i].device_ref == device_bus.device_ref ) begin
                data_to_mapper = data_to_mapper_ar[i];
            end
        end        
    end

    wire io_en = cpu_bus.iorq && ~cpu_bus.m1;

    genvar i;
    generate
        for (i = 0; i < MSX::N_LATCH_PORT; i++) begin : LATCH_PORT_DEV_INSTANCES
            wire cs_active = (cpu_bus.addr[7:0] & io_device[i].mask) == io_device[i].port;
            wire cs_enable = io_device[i].enable && cs_active && io_en;

            latch_port #(.SS_IDX(SS_IDX_LATCH0 + 10'(i))) latch_port_i (
                .clk(cpu_bus.clk),
                .reset(cpu_bus.reset),
                .data(cpu_bus.data),
                .wr(cs_enable && cpu_bus.wr && cpu_bus.req),
                .data_to_mapper(data_to_mapper_ar[i]),
                .SaveStateBus_Din(SaveStateBus_Din),
                .SaveStateBus_Adr(SaveStateBus_Adr),
                .SaveStateBus_wren(SaveStateBus_wren),
                .SaveStateBus_act(SaveStateBus_act),
                .SaveStateBus_Dout(ss_dout_ar[i])
            );
        end
    endgenerate

    logic [63:0] ss_or;
    always_comb begin : ss_dout_mux
        ss_or = 64'd0;
        for (int i = 0; i < MSX::N_LATCH_PORT; i++) ss_or |= ss_dout_ar[i];
    end
    assign SaveStateBus_Dout = ss_or;

endmodule

module latch_port #(parameter [9:0] SS_IDX = 10'h051) (
    input              clk,
    input              reset,
    input        [7:0] data,
    input              wr,
    output logic [7:0] data_to_mapper,

    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);

    // SaveStateBus word SS_IDX: [7:0] data_to_mapper
    assign SaveStateBus_Dout = SaveStateBus_Adr == SS_IDX ? {56'd0, data_to_mapper} : 64'd0;

    always_ff @(posedge clk) begin
        if (SaveStateBus_act) begin
            if (SaveStateBus_wren && SaveStateBus_Adr == SS_IDX) data_to_mapper <= SaveStateBus_Din[7:0];
        end else
        if (reset) begin
            data_to_mapper <= 8'd0;
        end else if (wr) begin
            data_to_mapper <= data;
        end
    end

endmodule
