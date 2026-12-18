// Modified 2026-12-18 for TRX64U-MC-MSX (modification notice, BSD-2-Clause licence of IKAOPLL): WP19: state port, words SS_BASE..; see IKAOPLL_dac.v.diff
module IKAOPLL_dac #(parameter [9:0] SS_BASE = 10'h259) (
    //master clock
    input   wire            i_EMUCLK, //emulator master clock

    input   wire            i_RST_n,

    //internal clock
    input   wire            i_phi1_NCEN_n, //negative edge clock enable for emulation

    //timings
    input   wire            i_DAC_EN, i_CYCLE_00, i_MO_CTRL, i_RO_CTRL, i_INHIBIT_FDBK,

    //rhythm enable
    input   wire            i_RHYTHM_EN,

    //io
    output  wire    [8:0]   o_REG_TEST_SNDDATA,
    input   wire    [8:0]   i_DAC_OPDATA,

    //DAC enables
    output  wire                o_DAC_EN_MO,
    output  wire                o_DAC_EN_RO,

    //sign+magnitude output with no zero-level fluctuation
    output  wire                o_IMP_NOFLUC_SIGN,
    output  wire        [7:0]   o_IMP_NOFLUC_MAG,

    //signed output with zero-level fluctuation
    output  wire signed [9:0]   o_IMP_FLUC_SIGNED_MO,    
    output  wire signed [9:0]   o_IMP_FLUC_SIGNED_RO,

    //"accumulated" output
    input   wire signed [4:0]   i_ACC_SIGNED_MOVOL,
    input   wire signed [4:0]   i_ACC_SIGNED_ROVOL,
    output  reg                 o_ACC_SIGNED_STRB,
    output  reg  signed [15:0]  o_ACC_SIGNED,
    input  wire [63:0] SaveStateBus_Din,
    input  wire  [9:0] SaveStateBus_Adr,
    input  wire        SaveStateBus_wren,
    input  wire        SaveStateBus_act,
    output wire [63:0] SaveStateBus_Dout
);


/*
    OP output
    5:  CH1 CAR
    8:  CH2 CAR
    9:  CH3 CAR
    13: CH4 CAR
    16: CH5 CAR
    17: CH6 CAR

    /FM 3ch
    21: CH7 CAR
    0:  CH8 CAR
    1:  CH9 CAR

    //precussion 5ch
    19: CH8 MOD
    20: CH9 MOD
    21: CH7 CAR
    22: CH8 CAR
    0:  CH9 CAR
*/


///////////////////////////////////////////////////////////
//////  Clock and reset
////

wire            emuclk = i_EMUCLK;
wire            phi1ncen_n = i_phi1_NCEN_n;

// WP19 state port: word SS_BASE = this module's registers (bit map in docs/handover/m1-state-a1.md), then from flat bit SS_END the
// percussion shift register u_percussion_sr. The sr shifts on phi1ncen_n | perc_sr_shift_n; a state write ignores that enable.
    localparam [9:0] SS_IDX_D0 = SS_BASE + 10'd0;
    wire             ss_hit_D0 = SaveStateBus_wren && SaveStateBus_Adr == SS_IDX_D0;
localparam SS_END = 54;
wire [63:0]     ss_dout_perc;



///////////////////////////////////////////////////////////
//////  Percussion sample storage
////

wire            perc_sr_shift_n = ~(~i_RHYTHM_EN | i_RO_CTRL) & i_RST_n;
wire    [8:0]   perc_sr_q;
wire    [8:0]   perc_sr_d = i_INHIBIT_FDBK ? ((i_RHYTHM_EN & i_RST_n) ? perc_sr_q : 9'd0) : i_DAC_OPDATA;

IKAOPLL_sr #(.WIDTH(9), .LENGTH(5), .SS_IDX(SS_BASE), .SS_OFF(SS_END)) u_percussion_sr
(.i_EMUCLK(emuclk), .i_CEN_n(phi1ncen_n | perc_sr_shift_n), .i_D(perc_sr_d), .o_Q_LAST(perc_sr_q),
 .o_Q_TAP0(), .o_Q_TAP1(), .o_Q_TAP2(),
 .SaveStateBus_Din(SaveStateBus_Din), .SaveStateBus_Adr(SaveStateBus_Adr), .SaveStateBus_wren(SaveStateBus_wren), .SaveStateBus_act(SaveStateBus_act), .SaveStateBus_Dout(ss_dout_perc));



///////////////////////////////////////////////////////////
//////  Impulse DAC(1-bit sign + 8-bit magnitude)
////

//latch sign+magnitude
reg     [8:0]   snddata_signmag;
assign  o_REG_TEST_SNDDATA = snddata_signmag;
always @(posedge emuclk) if(SaveStateBus_act) begin
    if (ss_hit_D0) snddata_signmag <= SaveStateBus_Din[8:0];
end else if(!phi1ncen_n) begin
    snddata_signmag[8] <= perc_sr_d[8];
    snddata_signmag[7:0] <= perc_sr_d[8] ? ~perc_sr_d[7:0] : perc_sr_d[7:0];
end

//impulse control
reg             mo_ctrl_z, ro_ctrl_z;
wire            fm_dac_en = mo_ctrl_z & i_DAC_EN;
wire            perc_dac_en = ro_ctrl_z & i_DAC_EN;
assign  o_DAC_EN_MO = fm_dac_en;
assign  o_DAC_EN_RO = perc_dac_en;
always @(posedge emuclk) if(SaveStateBus_act) begin
    if (ss_hit_D0) mo_ctrl_z <= SaveStateBus_Din[9];
    if (ss_hit_D0) ro_ctrl_z <= SaveStateBus_Din[10];
end else if(!phi1ncen_n) begin
    mo_ctrl_z <= i_MO_CTRL;
    ro_ctrl_z <= i_RO_CTRL;
end

//dac - no fluctuation
assign  o_IMP_NOFLUC_SIGN = snddata_signmag[8];
assign  o_IMP_NOFLUC_MAG = snddata_signmag[7:0];

//dac
wire signed [9:0]   dac_out = snddata_signmag[8] ? {2'b11, ~snddata_signmag[7:0]}: {2'b00, snddata_signmag[7:0]} + 10'b1;
wire signed [9:0]   dac_zlv = snddata_signmag[8] ? 10'h3FF : 10'h1; //zero level
assign  o_IMP_FLUC_SIGNED_MO = fm_dac_en   ? dac_out : dac_zlv;
assign  o_IMP_FLUC_SIGNED_RO = perc_dac_en ? dac_out : dac_zlv;



///////////////////////////////////////////////////////////
//////  Accumulation DAC(16-bit signed)
////

reg         [2:0]   cyc0_dly;
reg                 dac_acc_en;
reg signed  [16:0]  dac_acc;
always @(posedge emuclk) if(SaveStateBus_act) begin
    if (ss_hit_D0) cyc0_dly <= SaveStateBus_Din[13:11];
    if (ss_hit_D0) dac_acc_en <= SaveStateBus_Din[14];
    if (ss_hit_D0) dac_acc <= SaveStateBus_Din[31:15];
    if (ss_hit_D0) o_ACC_SIGNED <= SaveStateBus_Din[47:32];
end else if(!phi1ncen_n) begin
    cyc0_dly[0] <= i_CYCLE_00;
    cyc0_dly[2:1] <= cyc0_dly[1:0];

    dac_acc_en <= ~i_INHIBIT_FDBK;
    
    if(cyc0_dly[2]) begin
        dac_acc <= 17'sd0;

             if(dac_acc >  17'sd32767) o_ACC_SIGNED <= 16'sd32767;
        else if(dac_acc < -17'sd32768) o_ACC_SIGNED <= -16'sd32768;
        else o_ACC_SIGNED <= dac_acc[15:0];
    end
    else begin if(dac_acc_en) begin
        if(ro_ctrl_z) dac_acc <= dac_acc + ($signed(snddata_signmag[8] ? {1'b1, ~snddata_signmag[7:0]} : {1'b0, snddata_signmag[7:0]}) * i_ACC_SIGNED_ROVOL);
        else          dac_acc <= dac_acc + ($signed(snddata_signmag[8] ? {1'b1, ~snddata_signmag[7:0]} : {1'b0, snddata_signmag[7:0]}) * i_ACC_SIGNED_MOVOL);
    end end
end

reg     [4:0]   dac_acc_outcyc;
always @(posedge emuclk) if(SaveStateBus_act) begin
    if (ss_hit_D0) dac_acc_outcyc <= SaveStateBus_Din[52:48];
    if (ss_hit_D0) o_ACC_SIGNED_STRB <= SaveStateBus_Din[53];
end else if(!phi1ncen_n) begin
    if(cyc0_dly[2]) dac_acc_outcyc <= 5'd0;
    else dac_acc_outcyc <= dac_acc_outcyc + 5'd1;

    if(dac_acc_outcyc == 5'd1) o_ACC_SIGNED_STRB <= 1'b1;
    else if(dac_acc_outcyc == 5'd10) o_ACC_SIGNED_STRB <= 1'b0;
end


// WP19: read side
    wire [63:0] ss_wD0 = {10'd0, o_ACC_SIGNED_STRB, dac_acc_outcyc, o_ACC_SIGNED, dac_acc, dac_acc_en, cyc0_dly, ro_ctrl_z, mo_ctrl_z, snddata_signmag};
    wire [63:0] ss_dout_D = (SaveStateBus_Adr == SS_IDX_D0) ? ss_wD0 :
        64'd0;
assign SaveStateBus_Dout = ss_dout_D | ss_dout_perc;

endmodule