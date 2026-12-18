# WP19 state ports, sub-coder d1 (coder S's sub-coder; branch `m1-state`)

Convention: `docs/specs/msx-savestate.md`. Every module below got the five `SaveStateBus_*` ports (last in the list), the wrapper
`if (act) begin if (wren && Adr==IDX) {...} <= Din[..]; end else <original>` and a combinational `Dout` (word when `Adr` == its index, else 0).
Verilator `--lint-only` (flags of `sim/lint.sh`, packages first, per module top): no error, no warning. Every `.diff` re-applies with `patch -F0`
to the vendored file and gives the copy; first lines match the `lint.sh` regex.

Parameterised instances (`latch_port`, `reset_status`, `msx2_ram`) take `SS_IDX` as module parameter (`base + generate index`); `dac` indexes inside its generate.
Dout of a multi-instance device = OR over `i < N_...` (unused instances are not in the OR).

## Words and bit maps

| Module (REL) | NAME | Words | Map (word: bits = register) |
|---|---|---|---|
| `peripheral/jt8255.v` (module `jt8255`) | `jt8255.v` | 0x050 | 6:0 ctrl, 14:7 latch_a, 22:15 latch_b, 30:23 latch_c, 31 inte_a_obf, 32 inte_a_ibf, 33 inte_b, 34 last_acka, 35 last_ackb, 36 last_stba, 37 last_read, 45:38 dout |
| `msx/devices/ppi.sv` (`dev_ppi`) | `ppi.sv` | (jt8255's) | passes the bus to the jt8255 only; `Dout` = jt8255's |
| `msx/devices/latch_port.sv` (`dev_latch_port`, `latch_port`) | `dev_latch_port.sv` (extended WP5 copy) | 0x051-0x053 (instance i = 0x051+i) | 7:0 data_to_mapper |
| `msx/devices/reset_status.sv` | `reset_status.sv` | 0x054-0x056 (N_RESET_STATUS=1: only 0x054 answers) | 7:0 r_status |
| `msx/devices/rensha_turbo.sv` | `rensha_turbo.sv` | 0x057 | 19:0 cnt, 20 sig |
| `msx/devices/dac.sv` | `dac.sv` | 0x058-0x05A (N_DAC=2: 0x058, 0x059) | 7:0 audio_dac[i] |
| `peripheral/tape.sv` | `tape.sv` | 0x05B, 0x05C, 0x05D | 0x05B: 63:0 win. 0x05C: 2:0 state, 6:3 win_cnt, 8:7 cnt, 12:9 byte_pos, 13 output_on, 14 output_bit, 15 out_en, 16 bit_out, 27:17 counter, 28 ce_baud, 39:29 byte_out, 50:40 baud_div. 0x05D: 27:0 ram_a |
| `peripheral/ps2mouse.sv` | `ps2mouse.sv` | 0x05E, 0x05F | 0x05E: 2:0 state, 17:3 timer, 25:18 mx, 33:26 my, 34 old_strobe, 35 old_stb, 41:36 data. 0x05F: 11:0 dx, 23:12 dy |
| `msx/devices/s1985.sv` | `s1985.sv` | 0x200 | 7:0 select, 15:8 color1, 23:16 color2, 31:24 pattern, 35:32 address, 36 rd_q, 40:37 rd_port |
| `msx/devices/rtc.sv` (`dev_rtc`) | `dev_rtc.sv` | (rtc's) | passes the bus to `rtc` |
| `peripheral/rtc.sv` (`rtc`) | `rtc.sv` | 0x201 | 3:0 ff_1sec_cnt, 7:4 reg_ptr, 11:8 reg_mode, 15:12 reg_sec_l, 18:16 reg_sec_h, 22:19 reg_min_l, 25:23 reg_min_h, 29:26 reg_hou_l, 31:30 reg_hou_h, 34:32 reg_wee, 38:35 reg_day_l, 40:39 reg_day_h, 44:41 reg_mon_l, 45 reg_mon_h, 49:46 reg_yea_l, 53:50 reg_yea_h, 54 reg_1224, 56:55 reg_leap |
| `msx/devices/matsushita.sv` (`dev_matsushita`) | `matsushita.sv` | 0x202 | 7:0 select, 11:8 color1, 15:12 color2, 23:16 pattern, 36:24 address, 37 turbo, 38 rd_q, 42:39 rd_port |
| same file (`dev_ciel_turbo`) | `matsushita.sv` | 0x203 | 7:0 value |
| `msx/devices/msx2_ram.sv` (`dev_msx2_ram`, `msx2_ram`) | `dev_msx2_ram.sv` (extended WP5 copy) | 0x204-0x206 (N_MEM_MAPPER=1: only 0x204 answers) | 7:0 mem_seg[0], 15:8 mem_seg[1], 23:16 mem_seg[2], 31:24 mem_seg[3] |
| `msx/devices/kanji.sv` (`dev_kanji`, `kanji`) | `kanji.sv` | 0x207 | 17:0 adr, 18 write_level, 36:19 addr, 37 ram_en |
| `msx/devices/kanji12.sv` | `kanji12.sv` | 0x208, 0x209 | 0x208: 19:0 address, 39:20 rd_addr, 47:40 select, 55:48 row, 60:56 cnt, 61 ram_en. 0x209: 7:0 col |
| `peripheral/UART/uart_rx.sv` | `uart_rx.sv` | 0x2C0 | 13:0 baudrate_q, 17:14 rx_reg, 18 rx_s, 32:19 counter, 33 clk_rx, 34 clk_en, 35 old_rx_s, 36 data_rx, 38:37 state, 46:39 data, 54:47 tmp_data, 57:55 data_count, 58 framing_err |

Used: 0x050-0x05F (of 0x050-0x07F; 0x060-0x07F free), 0x200-0x209, 0x2C0. The spec's table puts `tape` at 0x2C0; the brief put it at 0x050-0x07F and I followed the brief (it is 0x05B-0x05D). Update the table in the spec.

## RAMs and what is not covered (and why)

| Item | Where | Why |
|---|---|---|
| `s1985` backup RAM `sram[16]` | s1985.sv | NV, R2's (port: `nv_addr/nv_we/nv_din`, async LUT read, `nv_q` registered). Its CPU write path `nv_wr` is now `... && !act` (a stepped edge would repeat the CPU's write at the restored `address`); R2's `nv_we` still works under `act` |
| `matsushita` SRAM 2 kB | matsushita.sv | NV, R2's, block RAM, port B = `nv_*` (so no new port B needed). CPU write `nv_wr`/`sram_we` masked by `!act` the same way. `sram_q`, `nv_q` = registered reads, refilled. `init_cnt` counts only while `sram_init` (integrator masks it with `~act`) |
| `rtc` backup memory `u_mem` (`ram_v`, 64 x 8 block RAM) | rtc.sv | NV, R2's, port B = `nv_*`. CPU path: port A, address `{reg_mode[1:0], reg_ptr}`, write `w_mem_we = w_wrt && adr[0]` (now `&& !act`), `mem_wr = w_mem_we && reg_mode[1] && reg_ptr < 13`; registered read `w_mem_q` refilled. `ff_req` (`ack`, unconnected: swept) and `init_cnt` not covered |
| `jt8255`: `porta_dout`, `portb_dout` | jt8255.v | registers refilled from `latch_a`/inputs on the next clock (no step in the restore ends on the ppi word: the CPU words go last) |
| `tape`: `ram_rd`, `rd_pend` | tape.sv | `ram_rd` is a one-clock request (forced 0 under `act`). `rd_pend` is cleared by the write of word 0x05C: `ram_a`/`win_cnt` move only when a fetch completes, so the unanswered fetch is simply issued again |
| `kanji`/`kanji12` font ROM | | medium (system memory), not state |
| `keyboard.sv` (instance inside `dev_ppi`) | | not in my list; no port, so `dev_ppi.SaveStateBus_Dout` is the jt8255's only. If keyboard.sv gets ports, its instance in ppi.sv takes the five signals and its `Dout` is ORed into `SaveStateBus_Dout` there (ppi.sv is mine: tell me or edit) |
| `ps2mouse`: nothing left out | | `old_strobe`/`old_stb` covered (a stale edge detector would fake a movement or a strobe edge after the restore) |

Other uncovered state: none in these modules. No module needed an asynchronous-reset exception.

## Flip-flops covered (coder S's LUT figure)

ppi 46, latch 3x8=24, reset_status 1x8=8, rensha 21, dac 2x8=16, tape 143, mouse 66, s1985 41, rtc 57, matsushita 43, ciel 8, msx2_ram 1x32=32, kanji 38, kanji12 70, uart_rx 59.
**Total 672 FF** (tape 143 and mouse 66 only if the instances stay; msx2_ram/latch counts follow `N_*`). Extra LUT guess: ~0.6-0.8 per covered bit
(hold mux merges into the clock enable; the write decode and the read-out mux are what is added) = **~400-550 LUT**, plus ~10 comparators of `Adr` (10-bit) per word.

## Hunks for parents I may not edit

Every instance below gets the same five lines (shown once); `ss_dout_X` names are mine, the OR goes into the parent's own `SaveStateBus_Dout`.
```
        .SaveStateBus_Din(SaveStateBus_Din),
        .SaveStateBus_Adr(SaveStateBus_Adr),
        .SaveStateBus_wren(SaveStateBus_wren),
        .SaveStateBus_act(SaveStateBus_act),
        .SaveStateBus_Dout(ss_dout_X)        // X below; add `wire [63:0] ss_dout_X;` per instance
```
`rtl/msx/devices.sv` (copy of `devices.sv`; instance name -> X, the line after the last existing port, comma added):

| Instance (devices.sv, vendored line) | X |
|---|---|
| `dev_msx2_ram msx2_ram` (202) | `msx2_ram` |
| `dev_latch_port latch_port` (212) | `latch_port` |
| `dev_kanji kanji` (234) | `kanji` |
| `dev_matsushita dev_matsushita` (279) | `matsushita` |
| `dev_ciel_turbo dev_ciel_turbo` (293) | `ciel_turbo` |
| `dev_s1985 dev_s1985` (299) | `s1985` |
| `dev_kanji12 dev_kanji12` (314) | `kanji12` |
| `dev_rtc dev_rtc` (353) | `rtc` |
| `dev_rensha_turbo` (369, `#(.sysCLK(sysCLK))`) | `rensha` |
| `dev_dac dev_dac` (397) | `dac` |
| `dev_ppi dev_ppi` (468) | `ppi` |
| `dev_reset_status dev_reset_status` (486) | `reset_status` |

OR in `devices.sv`: `ss_dout_msx2_ram | ss_dout_latch_port | ss_dout_kanji | ss_dout_matsushita | ss_dout_ciel_turbo | ss_dout_s1985 | ss_dout_kanji12 | ss_dout_rtc | ss_dout_rensha | ss_dout_dac | ss_dout_ppi | ss_dout_reset_status` (and the other coders' devices). `dev_ppi`'s five ports come after `.pause_key(pause_key)`: add the comma.

`rtl/patched/msx_system.sv` (integrator's file): `uart_rx #(.sysCLK(sysCLK)) uart_rx_i` (line 259): five lines after `.data(uart_rx_data)` -> `ss_dout_uart_rx`; `tape cass` (line 583): five lines after `.size(cas_size)` -> `ss_dout_tape`. Both OR into `msx_system`'s Dout.

`vendor .../msx/devices/psg.sv` (not mine; its owner takes the instance `ps2mouse mouse` at line 51): five lines after `.ps2_mouse(ps2_mouse)` -> `ss_dout_mouse`, ORed into `dev_psg`'s `SaveStateBus_Dout`; `psg.sv` needs the five ports itself.

`core.toml` (integrator): the `rtl` list swaps the vendored line for the patched copy, same order: `msx/devices/{dac,kanji,kanji12,matsushita,ppi,rensha_turbo,reset_status,rtc,s1985}.sv` -> `rtl/patched/{dac,kanji,kanji12,matsushita,ppi,rensha_turbo,reset_status,dev_rtc,s1985}.sv`; `peripheral/{jt8255.v,rtc.sv,tape.sv,ps2mouse.sv,UART/uart_rx.sv}` -> `rtl/patched/{jt8255.v,rtc.sv,tape.sv,ps2mouse.sv,uart_rx.sv}`. `dev_latch_port.sv`, `dev_msx2_ram.sv` are listed already. NOTICE/PROVENANCE: the ESE file `rtc.sv`, MIT `jt8255.v`, GPL-2.0-or-later `tape.sv`/`ps2mouse.sv` now have modified copies (their `Modified` lines carry the family's licence tag).

## Integrator dependencies (the rule I relied on)

- `reset`, `hard_reset`, `sram_init` of the machine are `x & ~act` (spec section 3): `latch_port`, `reset_status`, `dac`, `s1985` etc. ignore them under `act` in their own wrapper too, but `init_cnt` (matsushita, rtc) and the `sram_init` fill of the s1985 sram are only safe if `sram_init` is masked.
- `uart_rx` takes `uart_speed` live: `baudrate_q` follows it while idle, a restore under another OSD baud rate re-settles on the first idle clock.

## Open points

- `keyboard.sv` has no port (not in my list); the key matrix is the app's (R3), but its own FFs (T_HOLD counter, scan state) are not covered by anyone yet: who owns it?
- `tape` and `ps2mouse` are optional per the brief; both are covered, nothing left for later.
