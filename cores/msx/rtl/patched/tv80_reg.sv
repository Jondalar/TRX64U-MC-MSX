// Modified 2026-12-18 for TRX64U-MC-MSX (modification notice, Wallner's licence): N1, the register file is a RAM: no DOR read, no DIRSet / DIR load; a second RAM set with three read ports (AddrS0-2, DOS0-2) gives TV80 its M1 copy of BC, HL and IX/IY; WP19: state port (the register RAM, both sets, words 0x008-0x00F); see tv80_reg.sv.diff
// TV80 Registers, technology independent
//
// Version : 0250 (+k05) (+m01)
//
// Copyright (c) 2002 Daniel Wallner (jesus@opencores.org)
//
// All rights reserved
//
// Redistribution and use in source and synthezised forms, with or without
// modification, are permitted provided that the following conditions are met:
//
// Redistributions of source code must retain the above copyright notice,
// this list of conditions and the following disclaimer.
//
// Redistributions in synthesized form must reproduce the above copyright
// notice, this list of conditions and the following disclaimer in the
// documentation and/or other materials provided with the distribution.
//
// Neither the name of the author nor the names of other contributors may
// be used to endorse or promote products derived from this software without
// specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE
// LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.
//
// Please report bugs to the author, but before you do so, please
// make sure that this is not a derivative work and that
// you have the latest version of this file.
//
// The latest version of this file can be found at:
//  http://www.opencores.org/cvsweb.shtml/t80/
//
// Limitations :
//
// File history :
//
//  0242 : Initial release
//  0244 : Changed to single register file
//  0250 : Version alignment by KdL 2017.10.23
//
//  +k01 : Version alignment by KdL 2010.10.25
//  +k02 : Version alignment by KdL 2018.05.14
//  +k03 : Version alignment by KdL 2019.05.20
//  +k04 : Separation of T800 from T80 by KdL 2021.02.01, then reverted on 2023.05.15
//  +k05 : Version alignment by KdL 2023.05.15
//
//  +m01 : Revrite to systemVerilog by Molekula 2025.01.26, original: https://github.com/gnogni/ocm-pld-dev.git 95aa5e2179f28c0d8028e17203909804ce6ff66b
//  +m02 : Savestate ports DOR / DIRSet / DIR as T80_Reg.vhd of the MiSTer T80 (T80(c) version 350, Sorgelig)
//  TRX64U-MC-MSX: DOR, DIRSet, DIR out (the all-pairs read and load keep the register file in flip-flops); the second RAM set and its three read ports AddrS0-2 / DOS0-2 carry what TV80 reads of BC, HL and IX/IY at M1

module TV80_Reg (
    input           Clk,
    input           CEN,
    input           WEH,
    input           WEL,
    input     [2:0] AddrA,
    input     [2:0] AddrB,
    input     [2:0] AddrC,
    input     [7:0] DIH,
    input     [7:0] DIL,
    output    [7:0] DOAH,
    output    [7:0] DOAL,
    output    [7:0] DOBH,
    output    [7:0] DOBL,
    output    [7:0] DOCH,
    output    [7:0] DOCL,
    input     [2:0] AddrS0,         // the M1 copy (N1): three more read ports of a second RAM set, for the pairs TV80 copies at every M1
    input     [2:0] AddrS1,
    input     [2:0] AddrS2,
    output   [15:0] DOS0,
    output   [15:0] DOS1,
    output   [15:0] DOS2,
    // WP19 state port: 8 entries = 8 words (0x008-0x00F), one 16-bit entry in bits 15:0; read through the S2 port (asynchronous), written in both sets
    input    [63:0] SaveStateBus_Din,
    input     [9:0] SaveStateBus_Adr,
    input           SaveStateBus_wren,
    input           SaveStateBus_act,
    output   [63:0] SaveStateBus_Dout
);
    localparam [6:0] SS_BASE = 7'h01;                                  // words 0x008-0x00F: Adr[9:3] == 1
    wire ss_hit = SaveStateBus_Adr[9:3] == SS_BASE;
    wire ss_wr  = SaveStateBus_act && SaveStateBus_wren && ss_hit;
    wire [2:0] AddrS2_m = ss_hit ? SaveStateBus_Adr[2:0] : AddrS2;


    typedef logic [7:0] Register_Image[8];
    Register_Image RegsH, RegsL;     // the register file: write port AddrA, read ports A, B, C
    Register_Image CopyH, CopyL;     // the same writes, read ports S0, S1, S2 (the M1 copy of BC, HL, IX/IY of TV80)

    always_ff @( posedge Clk ) begin
        if ( ss_wr ) begin
            RegsH[SaveStateBus_Adr[2:0]] <= SaveStateBus_Din[15:8];
            RegsL[SaveStateBus_Adr[2:0]] <= SaveStateBus_Din[7:0];
            CopyH[SaveStateBus_Adr[2:0]] <= SaveStateBus_Din[15:8];
            CopyL[SaveStateBus_Adr[2:0]] <= SaveStateBus_Din[7:0];
        end else if ( CEN ) begin
            if ( WEH ) begin
                RegsH[AddrA] <= DIH;
                CopyH[AddrA] <= DIH;
            end
            if ( WEL ) begin
                RegsL[AddrA] <= DIL;
                CopyL[AddrA] <= DIL;
            end
        end
    end

    assign DOAH = RegsH[AddrA];
    assign DOAL = RegsL[AddrA];
    assign DOBH = RegsH[AddrB];
    assign DOBL = RegsL[AddrB];
    assign DOCH = RegsH[AddrC];
    assign DOCL = RegsL[AddrC];

    assign DOS0 = {CopyH[AddrS0], CopyL[AddrS0]};
    assign DOS1 = {CopyH[AddrS1], CopyL[AddrS1]};
    assign DOS2 = {CopyH[AddrS2_m], CopyL[AddrS2_m]};
    assign SaveStateBus_Dout = ss_hit ? {48'd0, DOS2} : 64'd0;

endmodule
