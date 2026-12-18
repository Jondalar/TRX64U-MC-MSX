// SPDX-License-Identifier: GPL-3.0-or-later
// WP-R3 equivalence bench, the hardware side: MiSTer's keyboard.sv (as keyboard_ref: kbd.sh renames the module in a copy) fed PS/2 events, beside our
// rtl/own/keyboard.sv fed the app's events. Both read the matrix through the same kb_row.
module tb_kbd (
    input             clk,
    input             reset,
    input      [10:0] ps2_ours,
    input      [10:0] ps2_ref,
    input       [3:0] layout_ref,
    input       [3:0] row,
    input             kana_ref,
    input             up_we, up_rq, up_chars, up_cv,
    input      [10:0] up_addr,
    input       [7:0] up_data,
    output      [7:0] d_ours,
    output      [7:0] d_ref,
    output            p_ours,
    output            p_ref
);
    MSX::kb_memory_t up, none;
    assign up   = '{addr: up_addr, data: up_data, we: up_we, rq: up_rq, chars: up_chars, chars_valid: up_cv};
    assign none = '{addr: 11'd0, data: 8'd0, we: 1'b0, rq: 1'b0, chars: 1'b0, chars_valid: 1'b0};

    keyboard ours (.clk(clk), .reset(reset), .ps2_key(ps2_ours), .layout(4'd0), .kb_row(row), .kb_data(d_ours), .upload_memory(none), .pause(p_ours), .kana(1'b0));
    // 20 clocks make a millisecond of the bench: T_MOD 2 ms, T_HOLD 80 ms
    keyboard_ref #(.T_MOD(40), .T_HOLD(1600)) vref (.clk(clk), .reset(reset), .ps2_key(ps2_ref), .layout(layout_ref), .kb_row(row), .kb_data(d_ref), .upload_memory(up), .pause(p_ref), .kana(kana_ref));
endmodule
