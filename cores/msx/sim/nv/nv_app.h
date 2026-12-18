// SPDX-License-Identifier: GPL-3.0-or-later
// The app's side of WP-R2 as the bench needs it (docs/specs/msx-architecture.md 4.5): the register window of rtl/own/msx_devram.sv driven from C++, and the images of nvram.sv
// (header sector, SRAM, RTC 1 sector, Matsushita 4, S1985 1; for a flash cartridge a header sector and the marked 64 KiB blocks) built from and loaded into the machine through it.
// Pure C++ over NvIo, so app/lib/msxnv.cc can take it over unchanged when the app half is written (9.2); nothing here knows Verilator.
#pragma once
#include <cstdint>
#include <vector>

struct NvIo {
    virtual ~NvIo() {}
    virtual void    wr(unsigned off, uint8_t v) = 0;   // a register of the NV block, off = offset - 0x140
    virtual uint8_t rd(unsigned off) = 0;
    virtual void    idle(int n) = 0;                   // time passes (n cpu_clk)
    virtual uint8_t mem_rd(uint32_t a) = 0;            // system memory (the SRAM and the flash areas)
    virtual void    mem_wr(uint32_t a, uint8_t v) = 0;
    virtual bool    mem_queue_empty() = 0;             // STATUS b7 of page 0: no machine write in flight
};

struct NvFlashArea { bool en; uint32_t addr; uint32_t lo; uint32_t size; };   // flash_area_t: system address, chip address of its first byte, 8 kB units
struct NvCfg {
    bool rtc = false, matsu = false, s1985 = false;
    uint32_t sram_addr[3] = {0, 0, 0};   // owner 0 = lookup_SRAM[3], 1 = [1], 2 = [2]
    uint32_t sram_kb[3]   = {0, 0, 0};
    NvFlashArea fa[4] = {};              // [{cartridge, k}]
    bool fl_on(int c) const { return fa[2 * c].en || fa[2 * c + 1].en; }
    bool present(int o) const {
        return o == 0 ? (sram_kb[0] != 0 || rtc || matsu || s1985) : (sram_kb[o] != 0 || fl_on(o - 1));
    }
};
enum { NV_CTRL = 0x00, NV_STATUS = 0x01, NV_SEL = 0x02, NV_ADDR = 0x04, NV_DIN = 0x06, NV_DOUT = 0x07, NV_GO = 0x08, NV_VERSION = 0x0F };
enum { NVS_READY = 1, NVS_BUSY = 2, NVS_LOST = 4, NVS_INIT = 8, NVS_DIRTY0 = 16, NVS_CLOSED = 128 };
struct NvControls { bool skip_queue_wait = false; bool skip_one_owner = false; };

// the window: false when the machine side does not answer within the limit (the clock stopped, the gate not opened)
bool nv_open(NvIo &io);
bool nv_close(NvIo &io);
bool nv_dev_rd(NvIo &io, int sel, unsigned addr, uint8_t &v);
bool nv_dev_wr(NvIo &io, int sel, unsigned addr, uint8_t v);
// the table and the marks at a load, the dirty bits
bool nv_set_tables(NvIo &io, const NvCfg &c);                 // flash_area[4], FLMAP cleared
bool nv_clear_dirty(NvIo &io, unsigned mask);
bool nv_read_dirty(NvIo &io, uint8_t &v);
bool nv_read_lost(NvIo &io, uint8_t &v);
// save: the images of the owners named in `which` (bit o), each rebuilt whole; the owner's dirty bit is cleared as nvram clears it at the start of its owner
bool nv_save(NvIo &io, const NvCfg &c, unsigned which, std::vector<uint8_t> files[3], const NvControls &ctl);
// load: the images that exist (a file shorter or damaged is loaded as far as nvram.sv loads it); the marks and the dirty bits as nvram leaves them
bool nv_load(NvIo &io, const NvCfg &c, const std::vector<uint8_t> files[3], const bool exists[3]);
