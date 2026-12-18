// SPDX-License-Identifier: GPL-3.0-or-later
// Measurement stub (cores/msx/measure/variants.tcl): NOT part of the core, never in the `rtl` list of core.toml, only swapped in for an OOC variant of msx_top.
// Same module name and ports as the vendored module it replaces; outputs at the value the vendored module gives when it is not enabled.
module dev_WD2793 #(parameter sysCLK)
(
   cpu_bus_if.device_mp    cpu_bus,
   input             [2:0] model,
   input             [1:0] floppy_drive_en,
   input                   density,
   FDD_if.FDC_mp           FDD_bus,
   input                   cs,
   output logic      [7:0] data,
   output logic            data_oe_rq
);
   fdc_if_idle idle (.FDC_bus(FDD_bus));   // defined in vendor/msx_mister/rtl/msx/devices/fdc.sv
   assign data       = 8'hFF;
   assign data_oe_rq = 1'b0;
endmodule
