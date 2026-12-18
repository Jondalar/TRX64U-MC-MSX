# Handover m1-state (coder S, WP19)

Convention: `docs/specs/msx-savestate.md`. Per-block notes (bit maps, parent hunks, FF counts): `docs/handover/m1-state-<id>.md` (v1 TMS, v2 V99xx, d1 devices, a1 sound, m1 slots/mappers).
Every patched copy has its `.diff` (against the vendored file, cumulative) and the dated first line. Per integrator-plan.md 1 item 7: copies that a merged block also changed
(`devices.sv`, `msx.sv`, `msx_system.sv`, `fdc.sv`...) are the integrator's to re-base; my paths touch none of them (their hunks are below and in the notes).

## 1. `core.toml` `rtl`
Copies replacing the vendored file: `rtl/patched/{tv80.sv, tv80_reg.sv, tv80a.sv (new copy), msx_cpu.sv, clock.sv}` + each copy named in the five notes. New: `rtl/own/msx_state.sv`, `rtl/own/msx_vram.sv`.

## 2. Register range (forwarded bus form)
Asked from 9.5 page 0: **offsets 0x200-0x27F**, bus `ss`: `ss_we`, `ss_re`, shared `fw_addr[12:0]`/`fw_wdata`, `ss_rdata` (registered at `ss_re` inside `msx_state`, no ack). `gateware.toml`: block `state`
at 0x200 (CTRL 000, STATUS 001, ADR 002-003, DIN 008-00F, CMD 010, DOUT 018-01F), block `vram` at 0x220 (VADR 000-002, VDATA 004). `msx_state` ports: `clk`, `ss_we/ss_re/fw_addr/fw_wdata/ss_rdata`,
bus `ss_din[63:0] ss_adr[9:0] ss_wren ss_act ss_dout[63:0]`, `step_tgl` out, `step_ack_tgl` in (two-flop synced to cpu_clk), `act_ack` in (synced), `held` in (STATUS b1), VRAM port B `vb_addr[16:0] vb_din vb_we vb_q`.
Parameters `WORDS` (highest used word + 1, from the notes: currently 0x300 default) and `VARIANT` (1 MSX1, 2 MSX2/2+).

## 3. `msx_clk.v` (the step)
Inputs `step_tgl`, `ss_act` (cpu_clk); outputs `step_ack_tgl`, `act_ack` (back to cpu_clk, two flops each), `ss_act_m` (msx_clk-side level to `msx_top`).
`run = (lk_f[1] & ~stall & ~(halt_f & ~hold_f & ~dev_win)) | step_p`, `step_p` = one `msx_free` clock after the edge detect of the synchronised `step_tgl`, only `& halt_f & ack_f & ~hold_f`;
`step_ack_tgl` toggles the clock after `step_p`. `stall` does not block `step_p`.

## 4. `msx_system.sv` / `msx.sv` / `devices.sv` hunks
- New ports on `msx_top` -> `msx_system`: `ss_din, ss_adr, ss_wren, ss_act` in, `ss_dout` out; `vb_*` and `cpu_clk` for the VRAM.
- `reset`, `hard_reset`, `sram_init` (and what feeds `cpu_bus.reset`, `reset_sync`): `& ~ss_act`.
- Machine memory requests (`memory_bus` ch1 `ram_cs`, write strobes, flash programmer bus): `& ~ss_act`.
- VRAM (`msx_system.sv:453-467`): replace both `spram` by `msx_vram vram(.clk_a(clock_bus.clk), .addr_a(vram_bus.addr), .data_a(vram_bus.data), .we_lo(vram_bus.we_lo), .we_hi(vram_bus.we_hi), .q_lo(vram_bus.q_lo), .q_hi(vram_bus.q_hi), .clk_b(cpu_clk), .addr_b(vb_addr), .data_b(vb_din), .we_b(vb_we), .q_b(vb_q));`
- `clock` instance and `msx_cpu` instance (in `msx.sv`): add the five `SaveStateBus_*` ports; every module's `Dout` ORed into `ss_dout` (the instance hunks per module are in the notes). MSX1 list: stubbed devices (V99, RTC, S1985, Matsushita, Kanji12, rensha, msx2_ram, TC chain) carry no port; `msx2` list: add them.
- `msx_vram` is 128 KiB in both lists; MSX1's `MSX_V_VRAM16` is the integrator's define: if it shrinks VRAM to 16 KiB the file stays 128 KiB (VDATA beyond 16 KiB reads/writes unused RAM) or `msx_vram` gets a parameter: integrator's call.

## 5. XDC
False paths (quasi-static, spec 2): `ss_adr/din/wren/act` registers of `msx_state` -> machine; machine -> `msx_state`'s `q_r`; `msx_vram` port B (cpu_clk) vs port A (msx_clk): held machine, never the same address.

## 6. NOTICE / PROVENANCE
Each copy: its first line is the modification notice; `make_notice.py` reads it. `tv80a.sv` is a new copy of a vendored file.

## 7. Open points
- CPU restore at T1 of M1 (spec 3a) relies on `swap`'s semantics: unproven until S14/board.
- R800 context not covered; the app refuses while `r800_active` (word 0x002 bit 62).
- Flash cartridges: see spec 7 and note m1.
- Lint: only per-subtree `verilator --lint-only` was run (CPU subtree, msx_state, msx_vram, v1's, m1's); `clock.sv` and the whole list were not (need the packages / the integrator's list).
