// Modified 2026-12-18 for TRX64U-MC-MSX (GPL-3.0 section 5(a)): the WD2793 chain (dev_WD2793, wd279x, fdd, fdd_if_mux) is replaced by msx_wdface (rtl/own/msx_wdface.sv), which takes the drive, the timebase and the sector port from FDD_if (msx_secbuf); see fdc.sv.diff
// virtual FDC device
//
// Copyright (c) 2025-2026 Molekula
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

// One floppy controller per FDC position (MSX::N_FDC; 0 internal, 1 cartridge in slot A),
// position i drives FDD unit i. The TC8566AF (MSX::N_TC8566AF) sits at position 0 and takes
// the unit over when enabled.
// The WD279x face (msx_wdface) is the controller and the drive: it reads the sector side of FDD_bus[i] (timebase t_*, drives d_*, sector port sp_*, msx_secbuf's), and reports MOTORn and BUSY
// on it. The TC8566AF chain (MSX::N_TC8566AF > 0, the msx2 build) has no drive behind it until its face replaces it: its drive inputs are tied idle.
module dev_FDC #(parameter sysCLK)
(
   cpu_bus_if.device_mp    cpu_bus,
   input  MSX::device_bus_t device_bus,
   input  MSX::block_info_t block_info,
   input MSX::io_device_t  io_device[32][3],
   FDD_if.FDC_mp           FDD_bus[MSX::N_FDC],
   output            [7:0] data,
   output                  data_oe_rq
);

   logic [7:0] fdc_data[MSX::N_FDC];
   logic       fdc_oe_rq[MSX::N_FDC];

   // N_FDC is 1 or 2
   assign data       = fdc_data[0] & fdc_data[MSX::N_FDC-1];
   assign data_oe_rq = fdc_oe_rq[0] | fdc_oe_rq[MSX::N_FDC-1];

   genvar i;
   generate
      for (i = 0; i < MSX::N_FDC; i++) begin : FDC_INSTANCES
         FDD_if tc_bus();
         wire [7:0] wd_data, tc_data;
         wire       wd_oe_rq, tc_oe_rq, tc_enable;
         wire       wd_busy, wd_motor;

         begin : wd
            wire cs_dev = (io_device[DEV_WD2793][i].device_ref == device_bus.device_ref && io_device[DEV_WD2793][i].enable);
            msx_wdface wdface (
               .clk(cpu_bus.clk),
               .reset(cpu_bus.reset),
               .mreq(cpu_bus.mreq),
               .req(cpu_bus.req),
               .rd(cpu_bus.rd),
               .wr(cpu_bus.wr),
               .addr(cpu_bus.addr),
               .din(cpu_bus.data),
               .cs(cs_dev),
               .param(io_device[DEV_WD2793][i].param),
               .data(wd_data),
               .data_oe_rq(wd_oe_rq),
               .busy(wd_busy),
               .motor_on(wd_motor),
               .t_ms(FDD_bus[i].t_ms),
               .t_byte(FDD_bus[i].t_byte),
               .t_rot0(FDD_bus[i].t_rot0),
               .t_idxw(FDD_bus[i].t_idxw),
               .d_present(FDD_bus[i].d_present),
               .d_ds(FDD_bus[i].d_ds),
               .d_spt8(FDD_bus[i].d_spt8),
               .d_ro(FDD_bus[i].d_ro),
               .d_gen(FDD_bus[i].d_gen),
               .sp_req(FDD_bus[i].sp_req),
               .sp_op(FDD_bus[i].sp_op),
               .sp_drv(FDD_bus[i].sp_drv),
               .sp_lba(FDD_bus[i].sp_lba),
               .sp_ack(FDD_bus[i].sp_ack),
               .sp_ra(FDD_bus[i].sp_ra),
               .sp_rq(FDD_bus[i].sp_rq),
               .sp_we(FDD_bus[i].sp_we),
               .sp_wa(FDD_bus[i].sp_wa),
               .sp_wd(FDD_bus[i].sp_wd),
               .SaveStateBus_Din(64'd0),
               .SaveStateBus_Adr(10'd0),
               .SaveStateBus_wren(1'b0),
               .SaveStateBus_act(1'b0),
               .SaveStateBus_Dout()
            );
         end

         if (i == 0 && MSX::N_TC8566AF > 0) begin : tc
            wire cs_dev = (io_device[DEV_TC8566AF][i].device_ref == device_bus.device_ref && io_device[DEV_TC8566AF][i].enable);
            dev_TC8566AF #(.sysCLK(sysCLK)) TC8566AF (
               .cpu_bus(cpu_bus),
               .block_info(block_info),
               .model(io_device[DEV_TC8566AF][i].param[1:0]),
               .twoside(!io_device[DEV_TC8566AF][i].param[4]),
               .FDD_bus(tc_bus),
               .cs(cs_dev),
               .data(tc_data),
               .data_oe_rq(tc_oe_rq)
            );
            assign tc_enable = io_device[DEV_TC8566AF][i].enable;
            // no drive behind the TC8566AF until its face is in: not ready, no index, no track 0, write protected, no data, no disk change
            assign tc_bus.READYn     = 1'b1;
            assign tc_bus.INDEXn     = 1'b1;
            assign tc_bus.TRACK0n    = 1'b1;
            assign tc_bus.WPROTn     = 1'b0;
            assign tc_bus.READ_DATAn = 1'b1;
            assign tc_bus.DSKCHGn    = 2'b11;
         end else begin : no_tc
            assign tc_data   = 8'hFF;
            assign tc_oe_rq  = 1'b0;
            assign tc_enable = 1'b0;
            fdc_if_idle idle (.FDC_bus(tc_bus));
         end

         // the drive's report to msx_system (fdd_motor, fdc_busy): the controller in use
         assign FDD_bus[i].USEL        = 1'b0;
         assign FDD_bus[i].MOTORn      = ~(tc_enable ? ~tc_bus.MOTORn : wd_motor);
         assign FDD_bus[i].STEPn       = 1'b1;
         assign FDD_bus[i].SDIRn       = 1'b1;
         assign FDD_bus[i].SIDEn       = 1'b1;
         assign FDD_bus[i].WRITE_GATEn = 1'b1;
         assign FDD_bus[i].WRITE_DATAn = 1'b1;
         assign FDD_bus[i].MFM         = 1'b1;
         assign FDD_bus[i].DSKCHG_ACK  = 2'b00;
         assign FDD_bus[i].BUSY        = tc_enable ? tc_bus.BUSY : wd_busy;
         assign fdc_data[i]  = wd_data & tc_data;
         assign fdc_oe_rq[i] = wd_oe_rq | tc_oe_rq;
      end
   endgenerate

endmodule

// No controller: drive interface idle
module fdc_if_idle (FDD_if.FDC_mp FDC_bus);
   assign FDC_bus.USEL       = 1'b0;
   assign FDC_bus.MOTORn     = 1'b1;
   assign FDC_bus.STEPn      = 1'b1;
   assign FDC_bus.SDIRn      = 1'b1;
   assign FDC_bus.SIDEn      = 1'b1;
   assign FDC_bus.WRITE_GATEn = 1'b1;
   assign FDC_bus.WRITE_DATAn = 1'b1;
   assign FDC_bus.MFM        = 1'b1;
   assign FDC_bus.DSKCHG_ACK = 2'b00;
   assign FDC_bus.BUSY       = 1'b0;
endmodule
