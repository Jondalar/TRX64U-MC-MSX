# MSX core: the state-port convention (WP19, P14, block 11 of milestone 1)

Status 2026-12-18, coder S. Step 1: the convention the R4 coders and the integrator read. Step 2 (the module list, the patched copies) follows
on the same branch (`m1-state`). Sources: `docs/specs/msx-architecture.md` 3.2, 3.3, 3.4, 4.5, 8 (risk 11, Q-P14), 9.5; MultiCore
`cores/nes/rtl/ppu.sv:7,25-76,195-200,260-282`, `apu.sv:504-521`, `cart.sv:68-73,159-164`, `nes.v:140-171,448-453,870-915`,
`regs_savestates.sv`.

## 1. What is taken from MiSTer's SaveStateBus, and what is not

Taken (the NES tree shows it; the same names so a grep finds both):
- one **word** of 64 bits at a **10-bit word address**: `SaveStateBus_Adr[9:0]`, `SaveStateBus_Din[63:0]`, `SaveStateBus_wren`,
  `SaveStateBus_Dout[63:0]`;
- every module owns a few word indexes (`SSREG_INDEX_*`, `regs_savestates.sv:3-48`); the indexes are one package, the module returns its
  word when `Adr` equals its index and **0 otherwise**, and the parent ORs the children's `Dout` (`apu.sv:513-514`, `nes.v:882-900`);
- a state word has "free bits": a module packs its registers into the 64 bits of its word(s) (`ppu.sv:49-55`).

Not taken, and why (the MiSTer module `eReg_SavestateV` is **not in the MultiCore tree**: `grep -rn "module eReg_Savestate"
~/Development/TRX64U-MultiCore/cores/nes` finds nothing; neither is NES_MiSTer's controller that streams words to RAM; only the module
side is there, and the instance at `ppu.sv:35` shows its ports):
1. **No holder register per word, no `load` pulse.** MiSTer's `eReg_SavestateV` is a 64-bit register per word that holds what the controller
   wrote and hands it to the module on `SaveStateBus_load` (`ppu.sv:71-76`, `apu.sv:666`). That is one extra flip-flop per state bit
   (~6-9k FF for this machine) and a write path that needs no machine clock. Here a word is written **straight into the module's
   registers on one stepped machine edge** (section 4). Cost: the rule "covered state holds while `act` is high" (section 3), a `step` in the
   gate. Gain: no copy of the state, nothing to keep in step with it.
2. **No `rst`, no default values.** Restore starts from the machine as the loader left it (a cold start of the same machine, 4.2), and every
   covered word is written; a default per word is the machine's own reset.
3. **No controller in RTL.** Under option B there is no copy engine (3.2, 3.4: the app reads and writes system memory itself). The "controller"
   is the app and the register window of section 5.
4. **`act` replaces `loading_savestate`/`saving_savestate`.** Reading needs no mode at all (section 2).

## 2. The bus

Every state-port module has these ports (flat, not an interface: Vivado 2024.1 refuses interface arrays, 7, risk 2). The ports are the
**last** ones of the module's port list, named exactly so:

```
input  wire [63:0] SaveStateBus_Din,    // the word to write (quasi-static)
input  wire  [9:0] SaveStateBus_Adr,    // the word address (quasi-static)
input  wire        SaveStateBus_wren,   // 1 on the edge that writes the word Adr (quasi-static; the edge is a step)
input  wire        SaveStateBus_act,    // state mode: covered state holds (level, quasi-static)
output wire [63:0] SaveStateBus_Dout    // the word Adr, combinational from the registers; 0 when Adr is not the module's
```

- **Clock:** none of its own. Registers are written on the module's own `clk` (the gated `msx_clk` of the machine, `cpu_bus.clk`). `Din`,
  `Adr`, `wren`, `act` come from `cpu_clk` registers of `msx_state` (section 5) that change only while the machine is held; the step that
  follows crosses by a toggle and takes >= 3 `msx_free` clocks, so at the edge they have been still for that long. `Dout` is combinational and
  is sampled by `cpu_clk` registers: while the gate is shut nothing moves. The integrator's XDC: `set_false_path` from `msx_state`'s
  `ss_adr`/`ss_din`/`ss_wren`/`ss_act` registers to the machine, and from the machine to `msx_state`'s `ss_q` register (quasi-static, as the
  loader's tables, 9.5). **Both rest on the app's rule: it touches the bus only while STATUS b1 "held" is 1.**
- **Reading needs no clock and no `act`.** The machine is stopped by the gate (3.3): every flip-flop stands, so a combinational `Dout` is
  the state. The app writes `Adr`, waits, reads `Dout`. LUT RAMs have an asynchronous read, so they read the same way with their read
  address muxed to `Adr`-derived bits (`ss_ra`), a few LUT per RAM. **No module state may be behind a synchronous read**: the only RAM with
  one is VRAM (a block RAM), and it has its own port (section 6). A block RAM on the gated clock that is state and not VRAM must say so in
  its step 2 line and gets a port B on `cpu_clk` the same way.
- **Words:** a module with more than 64 bits takes consecutive indexes. A RAM of N bytes takes N/8 words, byte `k` at bits `8*(k%8)+7:
  8*(k%8)` of word `base + k/8`. Unused bits read 0 and are ignored on a write.
- **Index plan** (a module takes its range from this table; no two share a word; `rtl/patched/msx_ss_index.sv`, a package, comes in step 2 and
  carries `SSREG_INDEX_*` like `regs_savestates.sv`):

| Words | Block |
|---|---|
| 0x000-0x00F | Z80: 0x000-0x001 TV80 registers, 0x002 `msx_cpu` counters, 0x008-0x00F the register RAM (one 16-bit entry a word, bits 15:0; the write goes to both sets) |
| 0x010-0x03F | system: 0x010 `clock.sv` dividers and the 1 ms / 100 ms counters, 0x020 `msx_slots` (mfrsd), 0x022 `subslot`, 0x028-0x033 `flash.sv` (as built; `msx.sv` itself has no register) |
| 0x040-0x07F | 0x040-0x04C PSG (`jt49`), 0x050 PPI (`jt8255`), 0x051-0x053 `latch_port`, 0x054 `reset_status`, 0x057 `rensha_turbo`, 0x058-0x059 the DAC, 0x05B-0x05D `tape`, 0x05E-0x05F `ps2mouse` |
| 0x080-0x0BF | cartridge mappers 0x080-0x0A3 (`msx_slots/mappers/*`, both cartridges: each mapper has its own words) |
| 0x0C0-0x0FF | TMS9918 (`VDP18/`) |
| 0x100-0x1FF | V9938/V9958 (`VDP/`: registers, command engine, palette, sprites), up to 0x170 (`msx2` only) |
| 0x200-0x23F | 0x200 `s1985`, 0x201 `rtc` (registers; its RAM is NV, R2), 0x202-0x203 `matsushita` / `ciel_turbo`, 0x204-0x206 `msx2_ram` (mapper registers), 0x207 `kanji`, 0x208-0x209 `kanji12` |
| 0x240-0x27F | YM2413 (`IKAOPLL`) |
| 0x280-0x2BF | SCC |
| 0x2C0-0x2FF | 0x2C0 `uart_rx` |
| 0x300-0x33F | WD face (R4a) |
| 0x340-0x37F | TC face (R4b, `msx2` only): 0x340-0x349 and 0x37F (b0 = a command runs) |
| 0x380-0x3FF | reserved |

  Word 0x3FF reads the bus ID: bits 15:0 the highest used index + 1 of this bitstream (`msx` 0x303, `msx2` 0x380: `layer2_msx.v` SS_WORDS), bits 31:16 the bus version (1), bits 47:32 the
  bitstream (`VARIANT`). The app checks it against the file it loads.

## 3. The state mode `act`: the rule every covered register obeys

`act` = 1 is the rule: **a covered register keeps its value on every machine edge unless the edge writes it** (`wren` and its word hits).
Written in a module as one wrapper around the original body:

```
always_ff @(posedge clk) begin
    if (SaveStateBus_act) begin
        if (SaveStateBus_wren && SaveStateBus_Adr == IDX) {r1, r2, ...} <= SaveStateBus_Din[..];
    end else begin
        ... the original body, unchanged ...
    end
end
```

For a register already driven by a clock enable this is the enable and one mux input (no extra LUT mostly). Rules:
- **Covered** = everything that changes the machine's future: architectural registers, counters that make timing (VDP position, PSG
  phases, `clock.sv` phase), shift registers whose bits matter after the edge, latches that hold written values. **Not covered** =
  pipeline registers refilled from covered state within a few clocks, line buffers and the video output pipe (the picture of the first
  frame after a restore may differ for a line: the first-cut allowance of 9.1), synchronisers.
- **`reset` is masked:** the integrator's hunk makes `reset`, `hard_reset` and `sram_init` of the machine `x & ~act`. With `act` high a reset
  neither clears covered state nor needs a clock to be released.
- **Memory writes of the machine are masked:** the integrator gates `system_memory`'s `ram_cs`/write strobes from the machine with `~act`
  (the CPU stands in a bus cycle: its write strobe is combinational and a stepped edge would repeat it).
- **Wiring:** `SaveStateBus_Dout` of every module is ORed upward through `msx_system`, `devices`, `msx` (hunks in
  `docs/handover/m1-state.md`); `Din/Adr/wren/act` go down the same way; one fan-out to ~40 modules is the 100 MHz/21 MHz non-issue of a
  quasi-static net.
- A module that cannot hold a register on `act` for a reason of its own (an asynchronous reset in the same process, a dual-clock FIFO) says
  so in its step 2 line.


## 3a. The CPU: state at the instruction boundary (decided by the code, not by the MiSTer T80)

Mid-instruction state of TV80 (about 250 flip-flops in 10 blocks plus `tv80a`'s bus latches) is not covered. The CPU is saved and restored at **T1 of an
M1** (`msx_cpu.sv`: `cpu_bnd`, the condition `swap` already waits for, bit 63 of word 0x002). The app brings the held machine there by plain steps
(`SS_CMD` b1 with `act` = 0: each is one ordinary machine edge, at most ~150 for the longest instruction), re-reading word 0x002 after each.
Everything else is exact at any edge, so stepping costs nothing. `act` stops the CPU through `CE_p/CE_n & ~act` in `msx_cpu` (all of `tv80`/`tv80a` is
clock-enabled), so TV80 needs no hold wrapper. Restore: word 0x002 first (CE phase, wait counters), then 0x008-0x00F, 0x000, and **0x001 last**: it loads PC
and A, IFF1/2, IM, Alternate, WZ, HALT, NMI latch and sets TState = 1, MCycle = 1, M1_n = 0, no interrupt cycle: the state `swap` leaves. Not covered and
re-derived within a few CPU edges, as after `swap`: the bus latches of `tv80a` (MREQ_n, RD_n, WR_n, DI_Reg), `RFSH_n`, the ALU pipeline registers.
R800 (`r800_active`, bit 62 of word 0x002) is not covered; the app refuses a state while it is 1. Risk for the board: restore at T1 relies on `swap`'s
semantics (A and PC loaded, T-state held); S14 and a boot-to-prompt test decide.

Reset reaching the covered state: the integrator's `reset & ~act` (section 3) also masks `Reset_s` in `tv80a`.

## 4. Stop, save, restore

**Stop (the app, the machine is running or in the menu freeze):** (the CPU boundary of 3a is part of a save: after step 1, step with `SS_CMD` b1 until bit 63 of word 0x002 is 1)
1. `CTRL b1` (halt) = 1; wait STATUS b1 "held" (the gate is shut: no `msx_clk` edge after b1 reads 1, 3.3). The base's menu freeze does this
   already (`freeze.cc:17-23`).
2. For system memory: wait STATUS b7 "no machine write in flight" (the queue is empty, 3.2, WP7). Nothing writes the DDR2 behind the app
   after that, because the machine is held.

**Save:**
1. Stop. Read the bus ID (word 0x3FF), the machine id and the media CRC32s into the file header (the app).
2. Words 0x000..(ID.count-1): `SS_ADR := w`, 8 bytes of `SS_DOUT`; **every** word, also those no module answers (they read 0; the file is dense and
   the restore writes them to a bus that ignores them; no table of "present" words to keep in step).
3. VRAM: `VADR := 0`, 128 KiB through `VDATA` (section 6).
4. System memory: the RAM regions of the machine (the app knows them: its own tables of R1, 4.1, 9.5: the mapper RAM, main RAM, SRAM images
   the machine config names) by direct reads at `0x02000000 + sysaddr` (3.2) after b7. **Not read:** ROM regions and cartridge images
   (the medium is the file the app loads again). Flash cartridges: see 7.
5. The device RAMs of 4.5 (RTC, S1985, Matsushita) through R2's path; the app's own matrix (R3) is its own keys, not state.
6. Release (`CTRL b1` = 0). Nothing was written, so nothing is invalidated.

**Restore (first cut; the machine is the same machine, loaded as at a cold start, 4.2):**
1. R1's load, reset hold, load hold as always. After the load the machine is in reset and `CTRL b0`/`b2` are released by the app as at a
   cold start, **but not yet**: first
2. `CTRL b1` = 1 (halt) while the hold bit still opens the gate; `SS_CTRL.act` = 1; wait STATUS `ss_act` (the level crossed to `msx_free`
   and acknowledged: two `msx_free` clocks). From now every covered register holds and `reset` is masked.
3. `CTRL b0`, `b2` := 0 (the hold falls; the gate shuts with the halt; wait b1). Nothing moved: state held and reset masked.
4. System memory: the app writes the RAM regions (direct DDR2 write at `0x02000000 + sysaddr`), then **INVAL** (any write to 0A6, 3.4). The
   machine writes nothing meanwhile (`act`).
5. VRAM through `VDATA` (needs no step).
6. For each word w of the file (index ascending except that **the CPU registers go last**, 0x000-0x00F): `SS_ADR := w`, `SS_DIN := word`, `SS_CMD`
   write-step; wait STATUS `ss_busy` = 0. One word is one `msx_clk` edge (`msx_free` forced `run` for one clock, section 5); the CPU register RAM
   writes both its sets on that edge.
7. Device RAMs (R2's path); `SS_CTRL.act` := 0; wait the acknowledge; `CTRL b1` := 0: the machine runs from the restored state.
Control for S14 (whole-machine bench, later): a restore with step 6 skipped for one word must differ in read-back; a read-back of the
whole bus after restore must equal the file; RAM and VRAM equal.

**Why this order:** reset is masked from step 2 on, so no word is overwritten by a late reset; the CPU goes last because while `act` is
high it cannot run anyway, and its registers are the only state whose edge would otherwise be followed by an instruction; memory first so
a restored CPU never sees stale bytes.

## 5. `msx_state`: the `cpu_clk` side (`rtl/own/msx_state.sv`, coder S) and the window

The app reaches it through the integrator's **forwarded register bus** (`docs/handover/integrator-plan.md` section 0 on branch `m1`: `ss_we`, `ss_re`, shared
`fw_addr[12:0]`, `fw_wdata`, `ss_rdata` registered at `ss_re`, no ack). **Range asked from 9.5's page 0: offsets 0x200-0x27F** (0x200-0x21F the bus, 0x220-0x227 VRAM;
page 0 offsets above 0x1C0 are unused). The integrator declares two `gateware.toml` blocks, `state` at `0x101A0200` and `vram` at `0x101A0220`; both are bytes.

State bus (offsets from `0x101A0200`; multi-byte values little-endian, a write of a byte changes that byte):

| Offset | Reg | Dir | Content |
|---|---|---|---|
| 000 | SS_CTRL | RW | b0 `act` |
| 001 | SS_STATUS | R | b0 `ss_busy` (a step is pending or in flight), b1 `ss_act` (`act` seen on `msx_free`), b2 `ss_ok` (held and the gate agrees: STATUS b1 of 9.5) |
| 002-003 | SS_ADR | RW | word address, 10 bits |
| 008-00F | SS_DIN | RW | the word to write |
| 010 | SS_CMD | W | b0 write-step (`wren` = 1 for the edge), b1 plain step (`wren` = 0); sets `ss_busy` |
| 018-01F | SS_DOUT | R | `SaveStateBus_Dout` for `SS_ADR`, sampled on `cpu_clk` every clock (`ss_q`); valid >= 4 `cpu_clk` after `SS_ADR` was written |

**The step.** A write of SS_CMD sets `wren_r` (b0) and toggles `step_tgl` 2 `cpu_clk` later; the toggle goes into `msx_free` through two flops;
one `msx_free` clock after the edge detect, `step_p` is 1; in `msx_clk.v` (the integrator's hunk):
`run = (lk_f[1] & ~stall & ~(halt_f & ~hold_f & ~dev_win)) | (step_p & halt_f & ack_f & ~hold_f)`. Exactly one `msx_clk` edge follows (the
BUFGCE passes the clock where `run` is 1, 3.3), the acknowledge toggle returns to `cpu_clk`, `ss_busy` falls, `wren_r` clears. A step is
**refused** (ignored, `ss_busy` stays 0) unless STATUS b1 is 1 and `hold` is 0: the app cannot move a running machine by it. The `stall`
term is bypassed on purpose: with `act` high nothing requests memory (section 3).

**What the integration added (2026-12-18).** The machine sees `SS_ADR` only while it is held; otherwise `layer2_msx.v` shows it 0x3FF, which no module answers (the SCC's wave RAM muxes the
state index into its read address). `SS_CMD`: any write steps; b0 = 1 writes the word at `SS_ADR` with that edge, b0 = 0 is a plain step. A step of a machine that is not held is acknowledged and
ignored. The gate's state mode `ss_act_m` is a `msx_free` flop, the machine's `reset`, `hard_reset`, `sram_init` and the `msx.sv` reset register are `& ~act`, and `ram_cs`/`sram_cs` of the machine and
the flash programmer's request are `& ~act` (rtl/patched/msx.sv, msx_system.sv). No XDC exception is needed: every path of the bus is between `cpu_clk` and the machine's clock, which `msx.xdc` already declares asynchronous.

## 6. VRAM

VRAM is 128 KiB, two `spram` of 64K x 8 (`msx_system.sv:453-467`, `vram_bus.addr` 16 bits, `we_lo`/`we_hi`), read in fixed slots by the
VDP on the gated clock. Block RAM under B (3.1). **The port:** the integrator replaces the two `spram` instances by `msx_vram` (new,
`rtl/own/msx_vram.sv`, coder S; 2 x 64K x 8, true dual port): port A is the machine's (`msx_clk`, the signals of the `spram` pair), port B is
`cpu_clk`: `b_addr[16:0]`, `b_din[7:0]`, `b_we`, `b_q[7:0]`. VRAM (offsets from `0x101A0220`):

| Offset | Reg | Dir | Content |
|---|---|---|---|
| 000-002 | VADR | RW | byte address 0..0x1FFFF; every access to VDATA adds 1 |
| 004 | VDATA | RW | write: the byte to VADR (port B write); read: the byte at VADR, prefetched, then VADR + 1 |

Port B reads continuously (`b_q` follows `b_addr` after 2 `cpu_clk`); a VDATA read returns `b_q`, increments, so the next byte is there 2
`cpu_clk` later, and a `cw` access cycle is longer (`msx_regs.v:189-190`: one clock to the `ack`, the app's own bus cycles on top); a write of
VADR needs 2 clocks before the first read, so the app writes VADR then reads. Both ports write only while the machine is held, so no
same-address write collision. `msx_state` is a plain cpu_clk block; the machine sees `SS_ADR` only while it is held (`layer2_msx.v` gates it to 0x3FF otherwise: the SCC's wave RAM muxes the index into its read address). VRAM follows the bitstream (decided at integration, N7: no loss): `msx_vram` has the parameter `AW`, `MSX::VRAM_AW`: 14 in `msx` (16 KiB, the lo plane only, the TMS99xx's), 16 in `msx2`
(128 KiB, both planes). The state port covers what is there: in `msx` an address above 0x3FFF reads 0 and is not written; the file holds as many bytes as the bitstream has VRAM (the app takes it
from the bus ID's bitstream field).

## 7. Open points

- **Flash cartridges** (`flash.sv`, `ascii16x.sv`, `kuc.sv`: the image is an 8 MiB + 1 sector medium in system memory) and a flash write in
  progress: first cut: the app refuses a savestate while `flash` reports busy and does not store flash images (they are medium, as for R2).
  Alex's decision if saved flash content should be part of the state file.
- **Size of a state file:** RAM regions (<= 4 MiB mapper RAM + 64 KiB main + VRAM 128 KiB) + ~3 KiB of words; the "8 MiB limit" of the old
  copy engine is not an issue (I12).
- The `SS_DOUT` capture register `ss_q` (64 FF) and the 10 + 64 + 2 stage flops of the write side are the only state of `msx_state`.
