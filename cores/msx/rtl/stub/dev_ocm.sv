// SPDX-License-Identifier: GPL-3.0-or-later
// Stub of dev_ocm for the MSX core (docs/specs/msx-architecture.md 1.3, 2.2): same module name and ports as the instance at devices.sv:248
// (the original is not vendored: Q2: no 1chipMSX / OCM boot device), outputs at the value a device that is not enabled leaves on its bus.
// Not 0 when the OCM is absent, by the consumers' logic: Slot0Mode 1 (msx_slots.sv:63 `slot_expander[i].en && (i != 0 || ocm_slot0_mode)`: 0 would switch the expander of slot 0 off),
// jis2_en 1 (kanji.sv:116 `ram_en <= in_font && (!level || jis2_en)`: 0 would shut the level 2 kanji of every machine), volume psg/scc/opll 7 and master 0
// (sound_mix.sv:61-109: gain 128 = unity; any other value scales the sound). Everything else 0: mapper_limit (msx2_ram.sv:92,96 only masks bit 7), megaSD_enable,
// Slot1Mode, Slot2Mode, xmr_ena (megaram.sv:60,178: mapsel 0 = MAPPER_MEGARAM off), ipl_en, the reset lines, cpu_speed (en 0 = no override, devices.sv:`cpu_speed`).
module dev_ocm (
    cpu_bus_if.device_mp     cpu_bus,
    clock_bus_if.base_mp     clock_bus,
    input  MSX::io_device_t  io_device[3],
    input              [7:0] ff_dip_req,
    input             [10:0] ps2_key,
    input                    mmc_on,
    output MSX::cpu_speed_t  cpu_speed,
    output             [7:0] data,
    output                   ipl_en,
    output                   jis2_en,
    output                   mapper_limit,
    output                   megaSD_enable,
    output                   Slot1Mode,
    output             [1:0] Slot2Mode,
    output                   xmr_ena,
    output                   rst_key_lock,
    output                   swio_reset,
    output                   Slot0Mode,
    output MSX::ocm_volume_t volume
);
    assign cpu_speed     = '0;
    assign data          = 8'hFF;
    assign ipl_en        = 1'b0;
    assign jis2_en       = 1'b1;
    assign mapper_limit  = 1'b0;
    assign megaSD_enable = 1'b0;
    assign Slot1Mode     = 1'b0;
    assign Slot2Mode     = 2'b00;
    assign xmr_ena       = 1'b0;
    assign rst_key_lock  = 1'b0;
    assign swio_reset    = 1'b0;
    assign Slot0Mode     = 1'b1;
    assign volume        = '{psg: 3'd7, scc: 3'd7, opll: 3'd7, mstr: 3'd0};
endmodule
