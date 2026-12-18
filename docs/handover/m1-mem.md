# m1-mem: memory block (9.1 row 5: WP3b + WP7). Branch `m1-mem`, files `cores/msx/rtl/msx_ddr.v`, `msx_mem.v`, `msx_avl.sv`

Section 1 is the contract for R4a (the sector buffer): it is fixed; the rest is filled as the code lands.

## 1. The hub port for the sector buffer (R4a): `msx_ddr`, clock `ui_clk`

The sector buffer (`rtl/own/msx_secbuf.sv`) is a client of `msx_ddr` on `ui_clk`. `msx_ddr` drives the host's `c_*` port; the client never sees `c_*`.
One command at a time, fixed priority: the cache's write queue / fills, then the tape adapter, then the sector buffer.

| Port of `msx_ddr` | Dir (hub) | Meaning |
|---|---|---|
| `sb_req` | in | A command is asked. Raise it with the other `sb_*` stable; hold both until `sb_done`; drop `sb_req` in the clock after `sb_done` (the hub sees it low after `sb_done`; it waits two clocks before it arbitrates again) |
| `sb_we` | in | 1 write, 0 read |
| `sb_line[22:0]` | in | the 16-byte line: **DDR2 byte address >> 4**. The sector buffer is `0x01B10000-0x01B1FFFF`, so lines `0x01B100 .. 0x01B1FF` (64 KiB = 4,096 lines). The hub forms `c_addr = {1'b0, sb_line, 3'b000}` |
| `sb_wdata[127:0]` | in | write data; byte `i` of the line = `sb_wdata[8*i +: 8]` (little endian, the DDR2 word as the host's other clients use it) |
| `sb_mask[15:0]` | in | `c_wdf_mask` polarity: **bit i = 1: byte i is NOT written**. A whole-line write is `16'h0000` |
| `sb_done` | out | one `ui_clk` pulse: a write was taken by the port (`c_rdy`), or a read's data is in `sb_rdata` |
| `sb_rdata[127:0]` | out | the last read of the sector buffer **or the tape adapter** (one shared register): latch it in the clock of `sb_done`; a later tape read overwrites it |

Write: ~3 `ui_clk` from `sb_req` to `sb_done` when the port is free. Read: the DDR2 latency (293-693 ns random). Ordering: the port keeps the commands of
all clients in order of acceptance; a read after your own accepted write sees it. The cache is not involved: the sector buffer is outside system
memory (3.2), so no invalidate is needed. `ui_rst` resets the hub's state machine; a client that is waiting then waits for ever: hold `sb_req` only
while `ui_rst` is low or drop your own state with `ui_rst` as well (the hub replays nothing for you).

Instance (the integrator wires it; R4a takes `sb_*` from it):
```
msx_ddr ddr (.fclk(msx_free), .ui_clk(ui_clk), .ui_rst(ui_rst), ...  .sb_req(sb_req), .sb_we(sb_we), .sb_line(sb_line), .sb_wdata(sb_wdata),
             .sb_mask(sb_mask), .sb_done(sb_done), .sb_rdata(sb_rdata), ...);
```
