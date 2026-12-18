// SPDX-License-Identifier: GPL-3.0-or-later
// See nv_app.h. The layout is nvram.sv's, read from its instructions: segments 0 header, 1 SRAM, 2 RTC, 3 Matsushita, 4 S1985, 5 flash header, 6 flash blocks (nvram.sv:171-173,
// the S_SEG / S_FILL_A / S_EMPTY_D states), seg_on and seg_len as nvram.sv:187-212.
#include "nv_app.h"
#include <cstring>

static const int LIMIT = 4000;   // cpu_clk of waiting for one answer: the longest is the window's 64 machine clocks (~ 300 cpu_clk) with a stopped gate to open

static bool wait_status(NvIo &io, uint8_t mask, uint8_t want)
{
    for (int i = 0; i < LIMIT; i++) {
        if ((io.rd(NV_STATUS) & mask) == want) {
            return true;
        }
        io.idle(1);
    }
    return false;
}

bool nv_open(NvIo &io)
{
    io.wr(NV_CTRL, 1);
    return wait_status(io, NVS_READY, NVS_READY);
}
bool nv_close(NvIo &io)
{
    io.wr(NV_CTRL, 0);
    return wait_status(io, NVS_CLOSED, NVS_CLOSED);
}

static bool go(NvIo &io, int sel, unsigned addr, bool write, uint8_t v)
{
    if (!wait_status(io, NVS_BUSY, 0)) {
        return false;
    }
    io.wr(NV_SEL, sel);
    io.wr(NV_ADDR, addr & 0xFF);
    io.wr(NV_ADDR + 1, (addr >> 8) & 7);
    io.wr(NV_DIN, v);
    io.wr(NV_GO, write ? 1 : 0);
    return wait_status(io, NVS_BUSY, 0);
}
bool nv_dev_rd(NvIo &io, int sel, unsigned addr, uint8_t &v)
{
    if (!go(io, sel, addr, false, 0)) {
        return false;
    }
    v = io.rd(NV_DOUT);
    return true;
}
bool nv_dev_wr(NvIo &io, int sel, unsigned addr, uint8_t v) { return go(io, sel, addr, true, v); }

bool nv_set_tables(NvIo &io, const NvCfg &c)
{
    for (int n = 0; n < 4; n++) {
        uint8_t b[11];
        b[0] = c.fa[n].en;
        for (int k = 0; k < 4; k++) b[1 + k] = (c.fa[n].addr >> (8 * k)) & 0xFF;
        for (int k = 0; k < 3; k++) b[5 + k] = (c.fa[n].lo >> (8 * k)) & 0xFF;
        for (int k = 0; k < 3; k++) b[8 + k] = (c.fa[n].size >> (8 * k)) & 0xFF;
        for (int k = 0; k < 11; k++) {
            if (!nv_dev_wr(io, 3, 0x40 + 16 * n + k, b[k])) return false;
        }
    }
    for (unsigned k = 0; k < 32; k++) {
        if (!nv_dev_wr(io, 3, k, 0)) return false;
    }
    return true;
}
bool nv_clear_dirty(NvIo &io, unsigned mask) { return nv_dev_wr(io, 3, 0x20, mask & 7); }
bool nv_read_dirty(NvIo &io, uint8_t &v) { return nv_dev_rd(io, 3, 0x20, v); }
bool nv_read_lost(NvIo &io, uint8_t &v) { return nv_dev_rd(io, 3, 0x21, v); }

// ---- the layout
static void header(const NvCfg &c, uint8_t *h)   // the machine image's header sector, nvram.sv:hdr_q
{
    memset(h, 0, 512);
    memcpy(h, "MSXNVRAM", 8);
    h[8] = 1;
    h[9] = c.sram_kb[0] & 0xFF;
    h[10] = (c.sram_kb[0] >> 8) & 0xFF;
    h[11] = c.rtc;
    h[12] = c.matsu;
    h[13] = c.s1985;
}
static bool seg_on(const NvCfg &c, int o, int seg)
{
    switch (seg) {
        case 0: return o == 0;
        case 1: return c.sram_kb[o] != 0;
        case 2: return o == 0 && c.rtc;
        case 3: return o == 0 && c.matsu;
        case 4: return o == 0 && c.s1985;
        default: return o != 0 && c.fl_on(o - 1);
    }
}
static unsigned seg_len(const NvCfg &c, int o, int seg) { return seg == 1 ? c.sram_kb[o] * 2 : seg == 3 ? 4 : 1; }
// chip address of a flash block's byte -> the memory of the cartridge, as nvram.sv:fhit / fsys
static bool fhit(const NvCfg &c, int o, uint32_t chip, uint32_t &sys)
{
    for (int k = 0; k < 2; k++) {
        const NvFlashArea &a = c.fa[2 * (o - 1) + k];
        if (a.en && chip >= a.lo && chip - a.lo < (a.size << 13)) {
            sys = a.addr + (chip - a.lo);
            return true;
        }
    }
    return false;
}
static void put_sector(std::vector<uint8_t> &f, unsigned lba, const uint8_t *s)
{
    if (f.size() < (size_t)(lba + 1) * 512) f.resize((size_t)(lba + 1) * 512, 0);
    memcpy(&f[(size_t)lba * 512], s, 512);
}

bool nv_save(NvIo &io, const NvCfg &c, unsigned which, std::vector<uint8_t> files[3], const NvControls &ctl)
{
    if (!ctl.skip_queue_wait) {
        for (int i = 0; i < LIMIT && !io.mem_queue_empty(); i++) io.idle(1);
        if (!io.mem_queue_empty()) return false;
    }
    if (!nv_open(io)) return false;
    bool dropped = false;
    for (int o = 0; o < 3; o++) {
        if (!(which >> o & 1) || !c.present(o)) continue;
        if (ctl.skip_one_owner && !dropped && o == 0) { dropped = true; continue; }
        if (!nv_clear_dirty(io, 1u << o)) return false;
        // the marks of the cartridge, once
        uint8_t map[16] = {};
        if (o != 0 && c.fl_on(o - 1)) {
            for (int k = 0; k < 16; k++) if (!nv_dev_rd(io, 3, (o - 1) * 16 + k, map[k])) return false;
        }
        unsigned lba = 0;
        for (int seg = 0; seg <= 6; seg++) {
            if (seg == 6) {
                if (!seg_on(c, o, 6)) break;
                for (int blk = 0; blk < 128; blk++) {
                    if (!(map[blk >> 3] >> (blk & 7) & 1)) continue;
                    for (unsigned sec = 0; sec < 128; sec++, lba++) {
                        uint8_t s[512];
                        for (int i = 0; i < 512; i++) {
                            uint32_t sys;
                            s[i] = fhit(c, o, (uint32_t)blk << 16 | sec << 9 | i, sys) ? io.mem_rd(sys) : 0xFF;
                        }
                        put_sector(files[o], lba, s);
                    }
                }
                break;
            }
            if (!seg_on(c, o, seg)) continue;
            unsigned n = seg == 5 ? 1 : seg_len(c, o, seg);
            for (unsigned sec = 0; sec < n; sec++, lba++) {
                uint8_t s[512];
                memset(s, 0, 512);
                if (seg == 0) {
                    header(c, s);
                } else if (seg == 1) {
                    for (int i = 0; i < 512; i++) s[i] = io.mem_rd(c.sram_addr[o] + sec * 512 + i);
                } else if (seg == 2) {
                    for (int i = 0; i < 64; i++) if (!nv_dev_rd(io, 0, i, s[i])) return false;
                } else if (seg == 3) {
                    for (int i = 0; i < 512; i++) if (!nv_dev_rd(io, 1, sec * 512 + i, s[i])) return false;
                } else if (seg == 4) {
                    for (int i = 0; i < 16; i++) if (!nv_dev_rd(io, 2, i, s[i])) return false;
                } else {   // 5: the flash header
                    memcpy(s, "MSXFLASH", 8);
                    s[8] = 1;
                    memcpy(s + 16, map, 16);
                }
                put_sector(files[o], lba, s);
            }
        }
    }
    return nv_close(io);
}

bool nv_load(NvIo &io, const NvCfg &c, const std::vector<uint8_t> files[3], const bool exists[3])
{
    for (int i = 0; i < LIMIT && !io.mem_queue_empty(); i++) io.idle(1);   // what the machine wrote is not to land over the image
    if (!io.mem_queue_empty()) return false;
    if (!nv_open(io)) return false;
    if (!nv_set_tables(io, c)) return false;                   // table and marks (nvram clears fl_map at load_rise)
    for (int o = 0; o < 3; o++) {
        if (!c.present(o) || !exists[o] || files[o].empty()) continue;
        const std::vector<uint8_t> &f = files[o];
        unsigned lba = 0;
        bool stop = false, flbad = false;
        uint8_t map[16] = {};
        auto sector = [&](unsigned l) { return (size_t)l * 512 < f.size() ? &f[(size_t)l * 512] : nullptr; };
        for (int seg = 0; seg <= 6 && !stop; seg++) {
            if (!seg_on(c, o, seg)) continue;
            if (seg == 6) {
                if (flbad) break;
                for (int blk = 0; blk < 128 && !stop; blk++) {
                    if (!(map[blk >> 3] >> (blk & 7) & 1)) continue;
                    for (unsigned sec = 0; sec < 128 && !stop; sec++, lba++) {
                        const uint8_t *s = sector(lba);
                        if (!s) { stop = true; break; }
                        for (int i = 0; i < 512; i++) {
                            uint32_t sys;
                            if (fhit(c, o, (uint32_t)blk << 16 | sec << 9 | i, sys)) io.mem_wr(sys, s[i]);
                        }
                    }
                }
                break;
            }
            unsigned n = seg == 5 ? 1 : seg_len(c, o, seg);
            for (unsigned sec = 0; sec < n && !stop; sec++, lba++) {
                const uint8_t *s = sector(lba);
                if (!s) { stop = true; break; }
                if (seg == 0) {
                    uint8_t h[512];
                    header(c, h);
                    if (memcmp(s, h, 16) != 0) { stop = true; break; }   // nvram.sv: hdr_bad on the first 16 bytes, the owner ends
                } else if (seg == 1) {
                    for (int i = 0; i < 512; i++) io.mem_wr(c.sram_addr[o] + sec * 512 + i, s[i]);
                } else if (seg == 2) {
                    for (int i = 0; i < 64; i++) if (!nv_dev_wr(io, 0, i, s[i])) return false;
                } else if (seg == 3) {
                    for (int i = 0; i < 512; i++) if (!nv_dev_wr(io, 1, sec * 512 + i, s[i])) return false;
                } else if (seg == 4) {
                    for (int i = 0; i < 16; i++) if (!nv_dev_wr(io, 2, i, s[i])) return false;
                } else {   // 5
                    uint8_t h[16] = {'M', 'S', 'X', 'F', 'L', 'A', 'S', 'H', 1};
                    if (memcmp(s, h, 16) != 0) { flbad = true; stop = true; break; }
                    memcpy(map, s + 16, 16);
                    for (int k = 0; k < 16; k++) if (!nv_dev_wr(io, 3, (o - 1) * 16 + k, map[k])) return false;
                }
            }
        }
        if (flbad) continue;
    }
    if (!nv_clear_dirty(io, 7)) return false;                  // loaded: nothing is dirty
    return nv_close(io);
}
