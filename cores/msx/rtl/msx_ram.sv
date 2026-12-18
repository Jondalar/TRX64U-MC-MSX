// SPDX-License-Identifier: GPL-3.0-or-later
// The RAM modules of MSX_MiSTer's rtl/peripheral/bram.vhd (an Altera altsyncram wrapper, not vendored), written to be inferred as block RAM.
// Names, generics and ports are those of the instances in the vendored tree (nvram.sv:156, system_memory.sv:214, keyboard.sv:73-92,
// msx_system.sv:385-400, track_buffer.sv:143). `mem_name` names a RAM for Altera's in-system editor and has no use here.
//
// Read: the address is registered at the clock edge and the memory is read behind that register (altsyncram without an output register).
// A read after a write of the same address gives the new data (WRITE_FIRST); a read of the other port at the same address during a write is
// not defined, as in altsyncram. One write port per array: spram one, dpram two (one per port, each its own data and enable, in one process),
// which is true dual port, so at most 36 bits a port at any depth (docs/upstream skill c64u-gateware, section 3).
//
// Initial contents: zero, or the file of `mem_init_file`. Upstream names Altera .mif files; the build reads $readmemh files made from them by
// app/tools/mif2mem.py (rtl/gen/kbd.mem, kbd_pc.mem, regenerated and compared by sim/lint.sh). The path is relative to the working directory of
// Vivado (stage/host, where `../cores/msx/` is this core) and of the l2 bench; MSX_KBD_MEM and MSX_KBD_PC_MEM override it. A file name that is
// not in the list below instantiates a module that does not exist, so a new `mem_init_file` stops the build instead of reading nothing.
`ifndef MSX_KBD_MEM
`define MSX_KBD_MEM "../cores/msx/rtl/gen/kbd.mem"
`endif
`ifndef MSX_KBD_PC_MEM
`define MSX_KBD_PC_MEM "../cores/msx/rtl/gen/kbd_pc.mem"
`endif

module spram #(
    parameter int    addr_width    = 8,
    parameter int    data_width    = 8,
    parameter string mem_name      = "NONE",
    parameter string mem_init_file = ""
) (
    input                          clock,
    input      [addr_width-1:0]    address,
    input      [data_width-1:0]    data,
    input                          wren,
    output     [data_width-1:0]    q
);
    logic [data_width-1:0] mem [0:(1 << addr_width) - 1];
    logic [addr_width-1:0] raddr;

    generate
        if (mem_init_file == "kbd.mif") begin : g_init
            initial $readmemh(`MSX_KBD_MEM, mem);
        end else if (mem_init_file == "kbd_pc.mif") begin : g_init
            initial $readmemh(`MSX_KBD_PC_MEM, mem);
        end else if (mem_init_file == "") begin : g_init
            initial for (int k = 0; k < (1 << addr_width); k++) mem[k] = '0;
        end else begin : g_init
            msx_ram_unknown_mem_init_file unknown_mem_init_file ();
        end
    endgenerate

    always_ff @(posedge clock) begin
        if (wren) mem[address] <= data;
        raddr <= address;
    end
    assign q = mem[raddr];
endmodule

module dpram #(
    parameter int    addr_width    = 8,
    parameter int    data_width    = 8,
    parameter string mem_name      = "NONE",
    parameter string mem_init_file = ""
) (
    input                          clock,
    input      [addr_width-1:0]    address_a,
    input      [data_width-1:0]    data_a,
    input                          wren_a,
    output     [data_width-1:0]    q_a,
    input      [addr_width-1:0]    address_b,
    input      [data_width-1:0]    data_b,
    input                          wren_b,
    output     [data_width-1:0]    q_b
);
    logic [data_width-1:0] mem [0:(1 << addr_width) - 1];
    logic [addr_width-1:0] raddr_a, raddr_b;

    generate
        if (mem_init_file == "") begin : g_init
            initial for (int k = 0; k < (1 << addr_width); k++) mem[k] = '0;
        end else begin : g_init
            msx_ram_unknown_mem_init_file unknown_mem_init_file ();
        end
    endgenerate

    always_ff @(posedge clock) begin
        if (wren_a) mem[address_a] <= data_a;
        if (wren_b) mem[address_b] <= data_b;
        raddr_a <= address_a;
        raddr_b <= address_b;
    end
    assign q_a = mem[raddr_a];
    assign q_b = mem[raddr_b];
endmodule

// Two widths: the memory is organised by the narrower port; the wider port reads and writes RATIO consecutive words (lane k at bits
// [k*narrow +: narrow], lowest address first), written lane by lane with constant indices. No file of the vendored tree instantiates it
// (grep of rtl/: spram, dpram only); it is here because docs/specs/msx-architecture.md 1.3 names it, and is elaborated by sim/lint.sh.
module dpram_dif #(
    parameter int    addr_width_a  = 8,
    parameter int    data_width_a  = 8,
    parameter int    addr_width_b  = 8,
    parameter int    data_width_b  = 8,
    parameter string mem_name      = "NONE",
    parameter string mem_init_file = ""
) (
    input                          clock,
    input      [addr_width_a-1:0]  address_a,
    input      [data_width_a-1:0]  data_a,
    input                          wren_a,
    output     [data_width_a-1:0]  q_a,
    input      [addr_width_b-1:0]  address_b,
    input      [data_width_b-1:0]  data_b,
    input                          wren_b,
    output     [data_width_b-1:0]  q_b
);
    localparam int NARROW = data_width_a < data_width_b ? data_width_a : data_width_b;
    localparam int DEPTH  = (1 << addr_width_a) * data_width_a / NARROW;
    localparam int RA     = data_width_a / NARROW;
    localparam int RB     = data_width_b / NARROW;

    logic [NARROW-1:0]       mem [0:DEPTH-1];
    logic [addr_width_a-1:0] raddr_a;
    logic [addr_width_b-1:0] raddr_b;

    generate
        if (mem_init_file == "") begin : g_init
            initial for (int k = 0; k < DEPTH; k++) mem[k] = '0;
        end else begin : g_init
            msx_ram_unknown_mem_init_file unknown_mem_init_file ();
        end
        if ((1 << addr_width_a) * data_width_a != (1 << addr_width_b) * data_width_b || (RA != 1 && RB != 1)
            || data_width_a % NARROW != 0 || data_width_b % NARROW != 0) begin : g_geometry
            msx_ram_dpram_dif_geometry unsupported_geometry ();
        end
    endgenerate

    always_ff @(posedge clock) begin
        for (int k = 0; k < RA; k++)
            if (wren_a) mem[int'(address_a) * RA + k] <= data_a[k*NARROW +: NARROW];
        for (int k = 0; k < RB; k++)
            if (wren_b) mem[int'(address_b) * RB + k] <= data_b[k*NARROW +: NARROW];
        raddr_a <= address_a;
        raddr_b <= address_b;
    end

    genvar g;
    generate
        for (g = 0; g < RA; g++) begin : g_qa
            assign q_a[g*NARROW +: NARROW] = mem[int'(raddr_a) * RA + g];
        end
        for (g = 0; g < RB; g++) begin : g_qb
            assign q_b[g*NARROW +: NARROW] = mem[int'(raddr_b) * RB + g];
        end
    endgenerate
endmodule
