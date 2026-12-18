// SPDX-License-Identifier: GPL-3.0-or-later
// The loader of the MSX core, app side (msxload.h). The walk below is the state machine of the vendored rtl/patched/memory_upload.sv, one evaluation per step, in the same
// states, with the same registers: a step reads the registers as they were (r) and writes the registers as they become (n), exactly as a clock edge does. What it leaves out:
//   - the clocks of the DDR3 handshake: a read request is completed before the next step (the module takes a step only when ddr3_ready && !ddr3_rd), so `ddr3_rd` is a pending
//     fetch that the walk completes first; the byte that arrives is `dout`, the address has gone up by one (the module reads one byte ahead)
//   - STATE_FILL_RAM runs as a whole: n bytes written, ram_addr and the read address advanced, the way the module's three clocks per byte (two for a generated pattern) leave them
//   - STATE_LOAD_KBD_LAYOUT skips its 512 bytes (the keyboard tables are the app's: R3)
//   - the io_device registers take their value at once (the module writes them one clock later; nothing reads them within two clocks)
// The names of the registers, the state and the error codes are the module's. Tied away: ioctl, nv_wait, kb_upload_memory, load_sram, upload_busy, cart_report.
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "msxload.h"

namespace msxload {

namespace {

enum St { ST_IDLE, ST_CLEAN, ST_READ_ADRFILL_FW_ROM, ST_READ_CONF, ST_CHECK_FW_CONF, ST_CHECK_CONF, ST_LOAD_CONF, ST_PROCESS_BLOCK, ST_FILL_RAM, ST_SET_LAYOUT,
          ST_SEARCH_CRC32_INIT, ST_SEARCH_CRC32, ST_GET_FW_ADDR, ST_LOAD_KBD_LAYOUT, ST_STOP, ST_RESET };
enum { CONF_BLOCK = 0, CONF_DEVICE = 1, CONF_LAYOUT = 2, CONF_ID = 5, CONF_END = 7 };
enum { BLOCK_RAM = 0, BLOCK_ROM, BLOCK_SRAM, BLOCK_DEVICE, BLOCK_MAPPER, BLOCK_CART, BLOCK_REF_MEM, BLOCK_REF_DEV, BLOCK_IO_DEVICE, BLOCK_EXPANDER, BLOCK_REF_SHARED_MEM, BLOCK_FLASH };
enum { DEV_NONE = 0, DEV_OPLL = 1, DEV_SCC = 2, DEV_WD2793 = 3, DEV_MSX2_RAM = 4, DEV_LATCH_PORT = 5, DEV_PSG = 11, DEV_RESET_STATUS = 13, DEV_TC8566AF = 14, DEV_OPM = 15, DEV_DAC = 17,
       DEV_OPL4 = 22 };
enum { MAPPER_NONE = 0, MAPPER_OFFSET = 1, MAPPER_ASCII16X = 39, MAPPER_KUC = 44, MAPPER_YAMANOOTO = 45, MAPPER_MFRSD3 = 20, MAPPER_MFRSD1 = 22, MAPPER_FSA1FM1 = 52, MAPPER_PANASONIC_RAM = 37 };

const uint32_t DDR3_ROM_PACK = 0x0000000, DDR3_FW_PACK = 0x0800000, DDR3_DB = 0x1600000, DDR3_ROM_A = 0x2000000, DDR3_ROM_B = 0x3000000;
const uint32_t ROM_MAX = 0x1000000;
const uint32_t PACK_FORMAT = 0;
const uint8_t FW_PLAIN_0000 = 20, FW_PLAIN_4000 = 21, FW_PLAIN_8000 = 22;
const uint32_t MASK28 = 0x0FFFFFFF, MASK27 = 0x07FFFFFF;

// the copies of a device type that the build has (MSX::dev_slots of msx_package.sv): bit k = io_device[type][k] has hardware
uint8_t dev_slots(int bs, int d)
{
    const int n_opll = 1, n_scc = 2, n_psg = 1, n_dac = 2, n_latch = 3, n_mapper = 1, n_reset = 1, n_opl4 = 0, n_opm = 0, n_fdc = 1;
    const int n_tc = bs == BS_MSX2 ? 1 : 0;
    int n = 1;
    switch (d) {
    case DEV_OPLL: n = n_opll; break;
    case DEV_OPM: n = n_opm; break;
    case DEV_SCC: n = n_scc; break;
    case DEV_PSG: n = n_psg; break;
    case DEV_DAC: n = n_dac; break;
    case DEV_LATCH_PORT: n = n_latch; break;
    case DEV_MSX2_RAM: n = n_mapper; break;
    case DEV_RESET_STATUS: n = n_reset; break;
    case DEV_OPL4: n = n_opl4; break;
    case DEV_WD2793: n = n_fdc; break;
    case DEV_TC8566AF: n = n_tc; break;
    default: return 1;
    }
    return n >= 3 ? 7 : n == 2 ? 3 : n == 1 ? 1 : 0;
}

uint32_t crc32_update(uint32_t crc, const uint8_t *p, uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) {
        crc ^= p[i];
        for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
    }
    return crc;
}

// one DDR3 byte of a table the walk reads a byte at a time (not the bulk copies)
const uint32_t PACK_WIN = 16384, FW_BUF = 8192;
enum { MAX_COPIES = 96 };

struct Copy { uint32_t src, dst, n; };

struct Walk {
    Loader *L;
    const Request *rq;
    const Sources *src;
    Result *out;
    bool io_err;                 // a source could not be read
    bool buf_err;
    uint32_t ram_end;
    // the machine pack: a window that slides forward
    uint8_t mp_win[PACK_WIN];
    uint32_t mp_base, mp_len;
    // the firmware pack: its tables, read whole at the start
    uint8_t fw_buf[FW_BUF];
    uint32_t fw_len;
    // the DB: a window
    uint8_t db_win[512];
    uint32_t db_base, db_len;
    // the fill buffer
    uint8_t chunk[PACK_WIN];
    Copy copies[MAX_COPIES];
    uint32_t ncopies;
    // the writes of one step to the tables
    bool lay_we, ram_we, dev_clr;
    uint8_t lay_wa, ram_wa;
    uint32_t lay_d;
    uint64_t ram_d;
    struct DevCmd { uint8_t bits, wt, wk, port, mask, param, mref, dref; } dc;

    // ---- the sources
    bool mp_at(uint32_t p, uint8_t *b)
    {
        const Pack &m = src->machine;
        if (m.size == 0 || !m.read) { *b = 0; return false; }       // no pack: the module reads what the DDR3 holds, and its size check refuses it
        if (p >= m.size) { *b = 0; return false; }                  // behind the end: what the DDR3 holds there, which the size check refuses
        if (p < mp_base) {
            if (!m.rewind || !m.rewind(m.ctx)) { io_err = true; return false; }
            mp_base = 0;
            mp_len = 0;
        }
        while (p >= mp_base + mp_len) {
            mp_base += mp_len;
            mp_len = m.read(m.ctx, mp_win, PACK_WIN);
            if (mp_len == 0) { io_err = true; *b = 0; return false; }
        }
        *b = mp_win[p - mp_base];
        return true;
    }
    uint8_t db_at(uint32_t off)
    {
        if (off < db_base || off >= db_base + db_len) {
            db_base = off & ~511u;
            db_len = src->db.read(src->db.ctx, db_base, db_win, sizeof db_win);
            if (off >= db_base + db_len) { io_err = db_len == 0 ? true : io_err; return 0; }
        }
        return db_win[off - db_base];
    }
    uint8_t rom_at(int c, uint32_t off)
    {
        uint8_t b = 0;
        if (off < src->rom[c].size) src->rom[c].read(src->rom[c].ctx, off, &b, 1);
        return b;
    }
    uint8_t fetch(uint32_t a)
    {
        a &= MASK28;
        uint8_t b = 0;
        if (a >= DDR3_ROM_B) return rom_at(1, a - DDR3_ROM_B);
        if (a >= DDR3_ROM_A) return rom_at(0, a - DDR3_ROM_A);
        if (a >= DDR3_DB) return a - DDR3_DB < src->db.size ? db_at(a - DDR3_DB) : 0;
        if (a >= DDR3_FW_PACK) {
            const uint32_t off = a - DDR3_FW_PACK;
            if (off < fw_len) return fw_buf[off];
            return 0;                                                   // ROM data of the firmware pack: copied by flush_copies, never read here
        }
        mp_at(a, &b);
        return b;
    }

    // one byte of the firmware pack from its stream (the stray byte of an empty ROM fill; not a fast path)
    void fw_byte_at(uint32_t off, uint8_t *b)
    {
        const Pack &f = src->firmware;
        if (!f.rewind || !f.rewind(f.ctx)) { io_err = true; return; }
        uint32_t pos = 0;
        while (pos <= off) {
            const uint32_t got = f.read(f.ctx, chunk, PACK_WIN);
            if (!got) { io_err = true; return; }
            if (off < pos + got) { *b = chunk[off - pos]; return; }
            pos += got;
        }
    }

    // ---- the memory
    void put(uint32_t addr, const uint8_t *p, uint32_t n) { if (n) src->mem.write(src->mem.ctx, addr, p, n); }
    void defer_copy(uint32_t srcoff, uint32_t dst, uint32_t n)
    {
        if (ncopies >= MAX_COPIES) { buf_err = true; return; }
        copies[ncopies++] = Copy{srcoff, dst, n};
    }
    // the copies out of the firmware pack, in the order of the pack: one pass (a rewind when two overlap or go back)
    bool flush_copies()
    {
        for (uint32_t i = 1; i < ncopies; i++) {                    // insertion sort by source
            const Copy c = copies[i];
            uint32_t k = i;
            while (k > 0 && copies[k - 1].src > c.src) { copies[k] = copies[k - 1]; k--; }
            copies[k] = c;
        }
        const Pack &f = src->firmware;
        uint32_t pos = 0;
        bool fresh = true;
        for (uint32_t i = 0; i < ncopies; i++) {
            const Copy &c = copies[i];
            if (c.src < pos || fresh) {
                if (!f.rewind || !f.rewind(f.ctx)) return false;
                pos = 0;
                fresh = false;
            }
            while (pos < c.src) {
                const uint32_t want = c.src - pos < PACK_WIN ? c.src - pos : PACK_WIN;
                const uint32_t got = f.read(f.ctx, chunk, want);
                if (!got) return false;
                pos += got;
            }
            uint32_t done = 0;
            while (done < c.n) {
                const uint32_t want = c.n - done < PACK_WIN ? c.n - done : PACK_WIN;
                const uint32_t got = f.read(f.ctx, chunk, want);
                if (!got) return false;
                put(c.dst + done, chunk, got);
                done += got;
                pos += got;
            }
        }
        return true;
    }

    // ---- the tables
    uint32_t lay_get(uint8_t i) const { return L->t.lay[i & 63]; }
    uint64_t ram_get(uint8_t i) const { return L->t.ram[i & 15]; }
    static uint32_t lay_ref_ram(uint32_t e) { return (e >> 16) & 15; }
    static uint32_t lay_device_ref(uint32_t e) { return (e >> 9) & 7; }
    static uint32_t lay_mapper(uint32_t e) { return (e >> 3) & 63; }
    static uint32_t lay_mapper_param(uint32_t e) { return (e >> 1) & 3; }
    static uint32_t lay_offset_ram(uint32_t e) { return (e >> 12) & 3; }
    static uint32_t ram_addr_of(uint64_t e) { return (uint32_t)(e >> 18) & MASK27; }
    static uint32_t ram_size_of(uint64_t e) { return (uint32_t)(e >> 1) & 0x1FFFF; }
    static uint32_t ram_ro_of(uint64_t e) { return (uint32_t)e & 1; }
    static uint64_t ram_pack(uint32_t addr, uint32_t size, uint32_t ro) { return ((uint64_t)(addr & MASK27) << 18) | ((uint64_t)(size & 0x1FFFF) << 1) | (ro & 1); }
    uint32_t lay_pack(uint32_t ref_ram, uint32_t ref_sram, uint32_t offset_ram, uint32_t device_ref, uint32_t mapper, uint32_t mapper_param, uint32_t cart_num) const
    {
        return (ref_ram & 15) << 16 | (ref_sram & 3) << 14 | (offset_ram & 3) << 12 | (device_ref & 7) << 9 | (mapper & 63) << 3 | (mapper_param & 3) << 1 | (cart_num & 1);
    }
    uint32_t lay_ra0(const Regs &r) const
    {
        switch (r.state) {
        case ST_SET_LAYOUT: return (r.slot & 3) << 4 | (r.subslot & 3) << 2 | (r.block & 3);
        case ST_PROCESS_BLOCK: {
            const uint8_t b = r.conf[2] & 15;
            if (b == BLOCK_FLASH || b == BLOCK_DEVICE) return (r.slot & 3) << 4 | (r.subslot & 3) << 2 | (r.block & 3);
            return r.conf[3] & 63;
        }
        default:
            if ((r.conf[0] & 7) == CONF_DEVICE) return r.conf[6] & 63;
            return (uint32_t)(((r.fw_space ? (r.slot | (r.conf[1] >> 6)) : (r.conf[1] >> 6)) & 3) << 4 | ((r.conf[1] >> 4) & 3) << 2 | ((r.conf[1] >> 2) & 3));
        }
    }

    // the enable bits of the three copies of a device type, and the free copies
    bool dev_en(int t, int k) const { return L->t.dev[t & 31][k].enable; }

    void dev_apply()
    {
        Tables &t = L->t;
        if (dev_clr) {
            for (int g = 0; g < 32; g++)
                for (int k = 0; k < 3; k++) t.dev[g][k] = Device{0xFF, 0, 0, 0, 0, false};
            return;
        }
        if (!dc.bits || dc.wk > 2) return;
        Device &d = t.dev[dc.wt & 31][dc.wk];
        if (dc.bits & 1) d.enable = true;
        if (dc.bits & 2) d.port = dc.port;
        if (dc.bits & 4) d.mask = dc.mask;
        if (dc.bits & 8) d.param = (uint8_t)((d.param & 0x80) | (dc.param & 0x7F));
        if (dc.bits & 16) d.param = (uint8_t)((d.param & 0x7F) | (dc.param & 0x80));
        if (dc.bits & 32) d.mem_ref = dc.mref & 7;
        if (dc.bits & 64) d.device_ref = dc.dref & 7;
    }

    // ---- one evaluation
    // The pattern or data byte count of a FILL_RAM; true: the whole fill is written, false: it stopped (no memory)
    bool no_room(uint32_t a) const { return rq->mem_limit && (a & MASK27) >= rq->mem_limit; }

    uint8_t pattern(const Regs &r, uint32_t ram_addr) const
    {
        const uint16_t poss = (uint16_t)((ram_addr & 0xFFFF) - r.fill_base);
        uint16_t m = poss & r.fill_mask;
        m ^= m >> 8; m ^= m >> 4; m ^= m >> 2; m ^= m >> 1;
        return (uint8_t)(r.fill_byte ^ (0u - (m & 1u)));
    }

    bool step();
    void fill_ram(Regs &r, Regs &n);
    void search_crc(Regs &r, Regs &n);
    void restart_idle();
};

void Walk::fill_ram(Regs &r, Regs &n)
{
    uint32_t count = r.data_size;
    if (count == 0) {                                           // the module starts one byte, then sees the count at zero: the byte is written
        if (!no_room(r.ram_addr)) {
            uint8_t b = r.fill_ddr ? r.dout : pattern(r, r.ram_addr);
            if (r.fill_ddr && (r.ddr3_addr - 1 - DDR3_FW_PACK) < (DDR3_DB - DDR3_FW_PACK)) fw_byte_at(r.ddr3_addr - 1 - DDR3_FW_PACK, &b);
            put(r.ram_addr, &b, 1);
            n.ram_addr = (r.ram_addr + 1) & MASK27;
        }
        n.data_size = 0x1FFFFFF;
        n.state = ST_SET_LAYOUT;
        return;
    }
    const uint32_t p0 = (r.ddr3_addr - 1) & MASK28;               // the byte in dout
    const int rom_c = p0 >= DDR3_ROM_B ? 1 : p0 >= DDR3_ROM_A ? 0 : -1;
    uint32_t written = 0;
    bool stopped = false;
    if (rq->mem_limit && (r.ram_addr & MASK27) < rq->mem_limit && count > rq->mem_limit - (r.ram_addr & MASK27)) {
        count = rq->mem_limit - (r.ram_addr & MASK27);                    // what fits
        stopped = true;
    } else if (rq->mem_limit && (r.ram_addr & MASK27) >= rq->mem_limit) {
        count = 0;
        stopped = true;
    }
    uint32_t crc = 0xFFFFFFFFu;
    const bool fw_src = r.fill_ddr && p0 >= DDR3_FW_PACK && p0 < DDR3_DB;
    if (fw_src) {
        defer_copy(p0 - DDR3_FW_PACK, r.ram_addr, count);
        written = count;
    } else {
        while (written < count) {
            uint32_t k = count - written < PACK_WIN ? count - written : PACK_WIN;
            const uint32_t a = (r.ram_addr + written) & MASK27;
            if (r.fill_ddr) {
                if (rom_c >= 0) {
                    const uint32_t off = (p0 + written) - (rom_c ? DDR3_ROM_B : DDR3_ROM_A);
                    uint32_t got = 0;
                    if (off < src->rom[rom_c].size) got = src->rom[rom_c].read(src->rom[rom_c].ctx, off, chunk, k);
                    if (got < k) { io_err = true; memset(chunk + got, 0, k - got); }
                } else {
                    uint8_t b;
                    for (uint32_t i = 0; i < k; i++) {
                        mp_at(p0 + written + i, &b);
                        chunk[i] = b;
                    }
                }
            } else if (r.fill_mask == 0) {
                memset(chunk, r.fill_byte, k);
            } else {
                for (uint32_t i = 0; i < k; i++) chunk[i] = pattern(r, a + i);
            }
            if (r.crc_en) {
                crc = crc32_update(crc, chunk, k);
                for (uint32_t i = 0; i < k; i++) {                       // the header bytes of the ROM: file offsets 0..3 and 4000h..4003h
                    const uint32_t o = written + i;
                    if (o < 4) n.hdr0[o] = chunk[i];
                    if (o >= 0x4000 && o < 0x4004) n.hdr4[o - 0x4000] = chunk[i];
                }
            }
            put(a, chunk, k);
            written += k;
        }
    }
    if (r.crc_en) n.crc_value = crc ^ 0xFFFFFFFFu;
    n.ram_addr = (r.ram_addr + written) & MASK27;
    n.data_size = 0;
    if (stopped) {
        n.error = ERR_NO_MEMORY;
        n.state = ST_STOP;
        return;
    }
    n.state = ST_SET_LAYOUT;
    if (r.fill_ddr) {                                             // one request per byte after the first, and the one behind the last
        n.ddr3_addr = (p0 + written) & MASK28;
        n.ddr3_rd = true;
    }
}

void Walk::search_crc(Regs &r, Regs &n)
{
    const uint32_t size = src->db.size;
    const uint32_t cart_size = r.cart_id ? src->rom[1].size : src->rom[0].size;
    const bool plain_ok = cart_size <= 0x10000;
    const bool ab0 = r.hdr0[0] == 0x41 && r.hdr0[1] == 0x42;
    const bool ab4 = cart_size > 0x4000 && r.hdr4[0] == 0x41 && r.hdr4[1] == 0x42;
    const uint8_t plain_id = ab0 ? ((r.hdr0[3] >> 6) == 2 ? FW_PLAIN_8000 : ((r.hdr0[3] >> 6) == 0 && (((uint16_t)r.hdr0[3] << 8) | r.hdr0[2]) != 0 ? FW_PLAIN_0000 : FW_PLAIN_4000))
                       : ab4 ? FW_PLAIN_0000 : FW_PLAIN_4000;
    const bool fw = src->firmware.size > 0;
    auto goto_plain = [&]() {
        n.ddr3_addr = (DDR3_FW_PACK + 0x10 + ((uint32_t)plain_id << 2)) & MASK28;
        n.ddr3_rd = true;
        n.read_cnt = 4;
        n.fw_space = true;
        n.state = ST_READ_CONF;
        n.next_state = ST_GET_FW_ADDR;
    };
    if (size == 0) {                                                  // STATE_SEARCH_CRC32_INIT without a DB
        n.crc_en = false;
        L->rom_crc[r.cart_id] = r.crc_value;
        if (plain_ok && fw) {
            goto_plain();
        } else {
            n.ddr3_addr = r.save_addr;
            n.ddr3_rd = true;
            n.error = plain_ok ? ERR_NOT_FW_CONF : ERR_NO_CRC_DB;
            n.state = ST_STOP;
        }
        return;
    }
    n.crc_en = false;
    L->rom_crc[r.cart_id] = r.crc_value;
    // the search: entries of 8 bytes, crc32 in bytes 0..3 (low first), the configuration id in byte 4; the module tests an entry when it has read its eighth byte, so only whole entries
    const uint32_t crc = r.crc_value;
    for (uint32_t e = 0; (e + 1) * 8 <= size; e++) {
        uint8_t b[8];
        for (int i = 0; i < 8; i++) b[i] = db_at(e * 8 + i);
        if (crc == ((uint32_t)b[3] << 24 | (uint32_t)b[2] << 16 | (uint32_t)b[1] << 8 | b[0])) {
            if (fw) {
                n.ddr3_addr = (DDR3_FW_PACK + 0x10 + ((uint32_t)b[4] << 2)) & MASK28;
                n.ddr3_rd = true;
                n.read_cnt = 4;
                n.fw_space = true;
                n.state = ST_READ_CONF;
                n.next_state = ST_GET_FW_ADDR;
            } else {
                n.error = ERR_NOT_FW_CONF;
                n.state = ST_STOP;
            }
            return;
        }
    }
    if (plain_ok && fw) {
        goto_plain();
    } else {
        n.ddr3_addr = r.save_addr;
        n.ddr3_rd = true;
        n.error = plain_ok ? ERR_NOT_FW_CONF : ERR_NO_CRC_FOUND;
        n.state = ST_STOP;
    }
}

// the evaluation of one state: false when the load is over
bool Walk::step()
{
    Regs &r = L->r;
    // the read that is under way ends before the step (ddr3_ready && !ddr3_rd)
    if (r.ddr3_rd) {
        r.dout = fetch(r.ddr3_addr);
        r.ddr3_addr = (r.ddr3_addr + 1) & MASK28;
        r.ddr3_rd = false;
    }
    if (r.state == ST_STOP) return false;
    if (io_err || buf_err) return false;
    Regs n = r;
    Tables &t = L->t;
    lay_we = ram_we = dev_clr = false;
    lay_wa = (uint8_t)((r.slot & 3) << 4 | (r.subslot & 3) << 2 | (r.block & 3));
    const uint32_t q0 = lay_get((uint8_t)lay_ra0(r));
    lay_d = q0;
    ram_wa = r.ref_ram;
    ram_d = 0;
    memset(&dc, 0, sizeof dc);
    dc.wt = r.conf[3] & 31;
    dc.port = r.conf[3];
    dc.mask = r.conf[4];
    dc.param = r.conf[4];
    const uint32_t lay_q0_ref_ram = lay_ref_ram(q0);
    const uint64_t ram_q = ram_get((uint8_t)lay_q0_ref_ram);
    // dev_rd_t: the device type of the current record
    const uint8_t dev_rd_t = (r.state == ST_PROCESS_BLOCK ? r.conf[3] : r.conf[1]) & 31;
    const uint8_t dev_ok = dev_slots(rq->bitstream, dev_rd_t);
    const uint8_t dev_en_bits = (uint8_t)((dev_en(dev_rd_t, 2) ? 4 : 0) | (dev_en(dev_rd_t, 1) ? 2 : 0) | (dev_en(dev_rd_t, 0) ? 1 : 0));
    const uint8_t dev_free = (uint8_t)(~dev_en_bits & dev_ok & 7);
    const bool dev_slot_free = dev_free != 0;
    const uint8_t fdc_pos = 0;
    const bool fdc_busy = dev_en(DEV_WD2793, fdc_pos) || dev_en(DEV_TC8566AF, fdc_pos);
    uint32_t cur_io_ref_mapper = r.current_io_ref_mapper;
    const uint8_t dev_dref = cur_io_ref_mapper == 0 ? r.io_ref_mapper : (uint8_t)cur_io_ref_mapper;
    dc.dref = dev_dref;
    const uint32_t flash_used = (r.ram_addr - ram_addr_of(ram_q)) & MASK27;
    const uint32_t flash_size = ((uint32_t)(r.conf[3] & 31) << 22 | (uint32_t)r.conf[4] << 14) & MASK27;
    dc.mref = r.io_ref_mem;

    switch (r.state) {
    case ST_IDLE:
        n.block_num = 0;
        n.fdc_cart_used = false;
        n.ref_add = false; n.ref_sram_add = false; n.ref_sram = 0; n.ref_ram = 0;
        n.ram_addr = 0;
        n.crc_en = false;
        n.fw_space = false; n.fw_mem = false;
        n.save_addr = 0; n.save_addr2 = 0;
        n.ref_dev_block = false; n.ref_dev_mem = false; n.set_offset = false; n.fix_offset = false;
        if (r.restart) {
            n.restart = false;
            memset(L->machine_id, 0, sizeof L->machine_id);
            n.state = ST_CLEAN;
        } else {
            L->r = n;
            return false;
        }
        break;
    case ST_RESET:
        ram_end = r.ram_addr;                                // IDLE clears ram_addr
        n.state = ST_IDLE;
        break;
    case ST_CLEAN: {
        n.error = ERR_NONE;
        lay_we = true;
        lay_wa = r.block_num & 63;
        lay_d = lay_pack(0, 0, r.block_num & 3, 0, 0, 0, 0);
        L->t.fw_block &= ~((uint64_t)1 << (r.block_num & 63));
        n.fw_mapper = false;
        t.sram[r.block_num & 3].size = 0;
        n.fl_en = 0;
        L->main_ram_en = false;
        t.exp[r.block_num & 3].en = false; t.exp[r.block_num & 3].wo = true; t.exp[r.block_num & 3].init = 0;
        dev_clr = true;
        t.iomem[r.block_num & 7].memory = 0; t.iomem[r.block_num & 7].size = 0;
        n.block_num = (r.block_num + 1) & 63;
        if (r.block_num == 63) {
            n.state = ST_READ_CONF;
            n.next_state = ST_CHECK_CONF;
            n.block_num = 0;
            n.ddr3_addr = 0;
            n.ddr3_rd = true;
            n.head_addr = 0;
            n.ram_addr = 0;
            n.io_ref_mem = 0;
            n.io_ref_mapper = 1;
            n.read_cnt = 7;
            n.cpu = 0; n.wait_count = 1; n.cpu_clock_sel = 0; n.cmos_z80 = 0; n.vdp_io_wait = 0; n.fdd = 0;
            if (src->firmware.size > 0) {
                n.state = ST_READ_CONF;
                n.next_state = ST_CHECK_FW_CONF;
                n.ddr3_addr = DDR3_FW_PACK;
                n.fw_space = true;
            }
        }
        break;
    }
    case ST_READ_CONF: {
        const bool in_range = r.fw_space ? src->firmware.size > ((r.ddr3_addr - DDR3_FW_PACK) & MASK27) : src->machine.size > (r.ddr3_addr & MASK27);
        if (in_range) {
            if (r.fw_space && ((r.ddr3_addr - 1 - DDR3_FW_PACK) & MASK27) >= fw_len) buf_err = true;          // a table of the firmware pack behind the buffer
            n.conf[r.head_addr & 7] = r.dout;
            n.ddr3_rd = true;
            if (r.head_addr == r.read_cnt) {
                n.state = r.next_state;
                n.head_addr = 0;
            } else {
                n.head_addr = (r.head_addr + 1) & 7;
            }
        } else {
            n.state = ST_RESET;
        }
        break;
    }
    case ST_CHECK_FW_CONF:
        if (r.conf[0] == 'M' && r.conf[1] == 's' && r.conf[2] == 'X') {
            n.fw_space = false;
            n.state = ST_READ_CONF;
            n.next_state = ST_CHECK_CONF;
            n.rom_fw_table = (uint16_t)((uint16_t)r.conf[5] << 8 | r.conf[4]);
            n.ddr3_addr = 0;
            n.ddr3_rd = true;
        } else {
            n.error = ERR_BAD_MSX_FW_CONF;
            n.state = ST_STOP;
        }
        break;
    case ST_CHECK_CONF:
        if (r.conf[0] == 'M' && r.conf[1] == 'S' && r.conf[2] == 'x' && r.conf[5] > PACK_FORMAT) {
            n.error = ERR_NOT_SUPPORTED_CONF;
            n.state = ST_STOP;
        } else if (r.conf[0] == 'M' && r.conf[1] == 'S' && r.conf[2] == 'x') {
            n.state = ST_READ_CONF;
            n.next_state = ST_LOAD_CONF;
            n.cpu = r.conf[3] >> 6;
            n.wait_count = (r.conf[3] >> 3) & 7;
            n.cpu_clock_sel = (uint8_t)(((r.conf[3] >> 2) & 1) << 2 | (r.conf[3] & 1) << 1 | ((r.conf[3] >> 1) & 1));
            n.cmos_z80 = r.conf[4] & 1;
            n.vdp_io_wait = (r.conf[4] >> 1) & 1;
        } else {
            n.error = ERR_BAD_MSX_CONF;
            n.state = ST_STOP;
        }
        break;
    case ST_LOAD_CONF:
        switch (r.conf[0] & 7) {
        case CONF_BLOCK:
            n.state = ST_PROCESS_BLOCK;
            n.slot = r.fw_space ? (r.slot | (r.conf[1] >> 6)) & 3 : (r.conf[1] >> 6) & 3;
            n.subslot = (r.conf[1] >> 4) & 3;
            n.block = (r.conf[1] >> 2) & 3;
            n.size = r.conf[1] & 3;
            n.current_io_ref_mapper = (uint8_t)lay_device_ref(q0);
            break;
        case CONF_LAYOUT:
            n.state = ST_LOAD_KBD_LAYOUT;
            n.kb_left = 0;
            break;
        case CONF_DEVICE:
            if (dev_slot_free) {
                dc.wt = r.conf[1] & 31;
                dc.wk = (dev_free & 1) ? 0 : (dev_free & 2) ? 1 : 2;
                dc.bits = 1 | 2 | 4 | 8 | 16;
                dc.port = r.conf[2];
                dc.mask = r.conf[3];
                dc.param = r.conf[4];
                if (r.conf[5] != 0) {
                    dc.bits |= 32;
                    n.io_ref_mem = (r.io_ref_mem + 1) & 7;
                }
            } else {
                n.error = dev_ok == 0 ? ERR_MISSING_SOURCE : ERR_DEVICE_MISSING;
                n.state = ST_STOP;
            }
            if ((r.conf[6] & 0x80) && dev_slot_free) {                  // memory = window into an existing block
                t.iomem[r.io_ref_mem & 7].memory = (ram_addr_of(ram_q) + ((uint32_t)r.conf[7] << 14)) & MASK27;
                t.iomem[r.io_ref_mem & 7].size = r.conf[5];
                n.state = ST_READ_CONF;
                n.next_state = ST_LOAD_CONF;
            } else if (r.conf[5] != 0 && dev_slot_free) {              // a slot was allocated above
                t.iomem[r.io_ref_mem & 7].memory = r.ram_addr;
                t.iomem[r.io_ref_mem & 7].size = r.conf[5];
                n.data_size = (uint32_t)r.conf[5] << 14;
                n.fill_ddr = true;
                n.state = ST_FILL_RAM;
                n.next_state = ST_READ_CONF;
            } else if (dev_slot_free) {                                 // no memory
                n.state = ST_READ_CONF;
                n.next_state = ST_LOAD_CONF;
            }
            break;
        case CONF_ID:
            if (!r.fw_space)
                for (int k = 0; k < 6; k++)
                    if ((int)r.conf[1] + k < 32) L->machine_id[r.conf[1] + k] = r.conf[2 + k];
            n.state = ST_READ_CONF;
            n.next_state = ST_LOAD_CONF;
            break;
        case CONF_END:
            n.ddr3_addr = r.save_addr;
            n.ddr3_rd = true;
            n.fw_space = false;
            n.read_cnt = 7;
            n.state = ST_READ_CONF;
            n.next_state = ST_LOAD_CONF;
            break;
        default:
            n.error = ERR_NOT_SUPPORTED_CONF;
            n.state = ST_STOP;
            break;
        }
        break;
    case ST_PROCESS_BLOCK: {
        n.mapper = MAPPER_NONE;
        n.mapper_param = 0;
        n.mapper_fw = false;
        n.device = DEV_NONE;
        n.ref_dev_block = false;
        n.ref_dev_mem = false;
        n.next_state = ST_READ_CONF;
        switch (r.conf[2] & 15) {
        case BLOCK_REF_SHARED_MEM:
            ram_we = true;
            ram_d = ram_pack(ram_addr_of(ram_q) + ((uint32_t)r.conf[4] << 14), (uint32_t)r.conf[5] << 1, r.conf[6] & 1);
            n.mapper = MAPPER_OFFSET;
            n.offset = 0;
            n.set_offset = true;
            n.ref_add = true;
            n.state = ST_SET_LAYOUT;
            break;
        case BLOCK_RAM:
            ram_we = true;
            ram_d = ram_pack(r.ram_addr, (r.conf[5] & 1) ? 1u : (uint32_t)r.conf[3] << 1, 0);
            n.fill_base = (uint16_t)(r.ram_addr & 0xFFFF);
            n.mapper = MAPPER_OFFSET;
            n.mapper_param = r.conf[5] & 1;
            n.offset = 0;
            n.set_offset = true;
            n.ref_add = true;
            n.data_size = (r.conf[5] & 1) ? 0x2000u : ((r.conf[3] == 0 ? 1u : 0u) << 22 | (uint32_t)r.conf[3] << 14);
            n.fill_ddr = false;
            if (r.conf[5] & 2) {
                n.fill_byte = r.conf[4];
                n.fill_mask = (uint16_t)((uint16_t)r.conf[7] << 8 | r.conf[6]);
            } else {
                n.fill_byte = (r.conf[4] == 2 || r.conf[4] == 4 || r.conf[4] == 5) ? 0x00 : 0xFF;
                n.fill_mask = r.conf[4] == 3 ? 0x0102 : r.conf[4] == 4 ? 0x0101 : r.conf[4] == 5 ? 0x0080 : 0x0000;
            }
            n.state = ST_FILL_RAM;
            break;
        case BLOCK_SRAM:
            n.next_state = ST_LOAD_CONF;
            n.state = ST_READ_CONF;
            if (!r.fw_space && r.conf[3] == 0) {
                n.ref_sram = 3;
                n.ref_sram_add = true;
                n.next_state = ST_READ_CONF;
                n.state = ST_SET_LAYOUT;
            } else if (!r.fw_space || r.ref_sram != 0) {
                if (!r.fw_space) n.ref_sram = 3;
                const uint8_t i = r.fw_space ? r.ref_sram : 3;
                t.sram[i & 3].addr = r.ram_addr;
                t.sram[i & 3].size = r.conf[3];
                n.ref_sram_add = true;
                n.data_size = (uint32_t)r.conf[3] << 10;
                n.fill_ddr = false;
                n.fill_byte = 0xFF;
                n.fill_mask = 0;
                n.next_state = ST_READ_CONF;
                n.state = ST_FILL_RAM;
            }
            break;
        case BLOCK_ROM:
            ram_we = true;
            n.mapper = MAPPER_OFFSET;
            n.offset = 0;
            n.set_offset = true;
            n.ref_add = true;
            n.fill_ddr = true;
            if (r.fw_space) {
                n.fw_mem = true;
                ram_d = ram_pack(r.ram_addr, (uint32_t)r.conf[4] << 9 | (uint32_t)r.conf[5] << 1, 1);
                n.data_size = ((uint32_t)(r.conf[4] & 7) << 22 | (uint32_t)r.conf[5] << 14) & 0x1FFFFFF;
                n.save_addr2 = (r.ddr3_addr - 1) & MASK28;
                n.ddr3_addr = (DDR3_FW_PACK + r.rom_fw_table + ((uint32_t)r.conf[3] << 2)) & MASK28;
                n.ddr3_rd = true;
                n.state = ST_READ_CONF;
                n.next_state = ST_READ_ADRFILL_FW_ROM;
            } else {
                ram_d = ram_pack(r.ram_addr, (uint32_t)r.conf[4] << 9 | (uint32_t)r.conf[3] << 1, 1);
                n.data_size = ((uint32_t)(r.conf[4] & 7) << 22 | (uint32_t)r.conf[3] << 14) & 0x1FFFFFF;
                n.state = ST_FILL_RAM;
            }
            break;
        case BLOCK_FLASH:
            n.state = ST_READ_CONF;
            n.next_state = ST_LOAD_CONF;
            if (ram_size_of(ram_q) == (((flash_used >> 13) & 0x3FFF)) && flash_used < flash_size) {
                ram_we = true;
                ram_wa = (uint8_t)lay_q0_ref_ram;
                ram_d = ram_pack(ram_addr_of(ram_q), (uint32_t)r.conf[3] << 9 | (uint32_t)r.conf[4] << 1, ram_ro_of(ram_q));
                n.data_size = (flash_size - flash_used) & 0x1FFFFFF;
                n.fill_ddr = false;
                n.fill_byte = 0xFF;
                n.fill_mask = 0;
                n.state = ST_FILL_RAM;
                n.next_state = ST_READ_CONF;
            }
            break;
        case BLOCK_CART: {
            n.next_state = ST_LOAD_CONF;
            n.state = ST_READ_CONF;
            const int c = r.conf[3] & 1;
            n.cart_id = c;
            n.fw_mem = false;
            const uint32_t conf_rom_size = src->rom[c].size;
            if (r.fdc_cart_off && !c) {
                // cartridge A is left out: the machine has its own FDC
            } else if (rq->cart_typ[c] == CART_TYP_ROM) {
                if (conf_rom_size > ROM_MAX) {
                    n.error = ERR_ROM_TOO_BIG;
                    n.state = ST_STOP;
                } else if (conf_rom_size > 0) {
                    ram_we = true;
                    ram_d = ram_pack(r.ram_addr, (conf_rom_size >> 13) & 0x1FFFF, 1);
                    n.state = ST_FILL_RAM;
                    n.next_state = ST_SEARCH_CRC32_INIT;
                    n.save_addr = (r.ddr3_addr - 1) & MASK28;
                    n.ddr3_addr = c ? DDR3_ROM_B : DDR3_ROM_A;
                    n.data_size = conf_rom_size & 0x1FFFFFF;
                    n.ddr3_rd = true;
                    n.ref_add = true;
                    n.crc_en = true;
                    n.fill_ddr = true;
                    n.ref_sram = c ? 2 : 1;
                }
            } else {
                if (src->firmware.size > 0) {
                    n.save_addr = (r.ddr3_addr - 1) & MASK28;
                    n.ddr3_addr = (DDR3_FW_PACK + 0x10 + ((uint32_t)(rq->cart_typ[c] & 15) << 2)) & MASK28;
                    n.ddr3_rd = true;
                    n.read_cnt = 4;
                    n.fw_space = true;
                    n.ref_sram = c ? 2 : 1;
                    n.state = ST_READ_CONF;
                    n.next_state = ST_GET_FW_ADDR;
                } else {
                    n.error = ERR_NOT_FW_CONF;
                    n.state = ST_STOP;
                }
            }
            break;
        }
        case BLOCK_MAPPER:
            n.mapper = r.conf[3] & 63;
            n.offset = r.conf[4] & 3;
            n.mapper_param = (r.conf[4] >> 2) & 3;
            n.mapper_fw = (r.conf[4] >> 5) & 1;
            n.set_offset = (r.conf[4] >> 7) & 1;
            n.fix_offset = (r.conf[4] >> 6) & 1;
            n.state = ST_SET_LAYOUT;
            break;
        case BLOCK_DEVICE: {
            n.state = ST_SET_LAYOUT;
            n.device = r.conf[3] & 31;
            n.last_device = r.conf[3] & 31;
            if ((r.conf[3] & 31) == DEV_TC8566AF || (r.conf[3] & 31) == DEV_WD2793) {              // FDC: fixed position
                if ((r.fw_space && r.cart_id) || !((dev_ok >> fdc_pos) & 1)) {
                    n.error = ERR_MISSING_SOURCE;
                    n.state = ST_STOP;
                    n.device = DEV_NONE;
                    n.last_device = DEV_NONE;
                } else if (fdc_busy && (r.fw_space || r.fdc_cart_used) && !r.fdc_cart_off) {
                    n.restart = true;                                                  // machine FDC + FDC cartridge: again without the cartridge
                    n.state = ST_IDLE;
                    n.fdc_cart_off = true;
                    n.device = DEV_NONE;
                    n.last_device = DEV_NONE;
                } else if (fdc_busy) {
                    n.error = ERR_FDC_PRESENT;
                    n.state = ST_STOP;
                    n.device = DEV_NONE;
                    n.last_device = DEV_NONE;
                } else {
                    dc.wk = fdc_pos;
                    dc.bits = 1 | 8 | 16 | 64;
                    n.io_ref_mapper = r.current_io_ref_mapper == 0 ? (uint8_t)((r.io_ref_mapper + 1) & 7) : r.io_ref_mapper;
                    n.current_io_ref_mapper = r.current_io_ref_mapper == 0 ? r.io_ref_mapper : r.current_io_ref_mapper;
                    n.last_device_num = fdc_pos;
                    if (r.fw_space) n.fdc_cart_used = true;
                }
            } else if (dev_slot_free) {                                                // first free synthesized copy
                dc.wk = (dev_free & 1) ? 0 : (dev_free & 2) ? 1 : 2;
                dc.bits = 1 | 8 | 16 | 64;
                n.io_ref_mapper = r.current_io_ref_mapper == 0 ? (uint8_t)((r.io_ref_mapper + 1) & 7) : r.io_ref_mapper;
                n.current_io_ref_mapper = r.current_io_ref_mapper == 0 ? r.io_ref_mapper : r.current_io_ref_mapper;
                n.last_device_num = dc.wk;
                if ((r.conf[5] & 1) && !r.fw_mem) {                                    // its ROM is not in the FW pack
                    dc.bits = 0;
                    n.error = ERR_NOT_FW_CONF;
                    n.state = ST_STOP;
                    n.device = DEV_NONE;
                    n.last_device = DEV_NONE;
                } else if (r.conf[5] & 1) {                                            // the device uses the memory of its block
                    dc.bits |= 32;
                    t.iomem[r.io_ref_mem & 7].memory = ram_addr_of(ram_q);
                    t.iomem[r.io_ref_mem & 7].size = (uint8_t)((ram_size_of(ram_q) >> 1) & 0xFF);
                    n.io_ref_mem = (r.io_ref_mem + 1) & 7;
                }
            } else {
                n.error = dev_ok == 0 ? ERR_MISSING_SOURCE : ERR_DEVICE_MISSING;
                n.state = ST_STOP;
                n.device = DEV_NONE;
                n.last_device = DEV_NONE;
            }
            break;
        }
        case BLOCK_IO_DEVICE:
            dc.wt = r.last_device;
            dc.wk = r.last_device_num;
            dc.bits = 2 | 4 | 8 | 16;
            dc.port = r.conf[3];
            dc.mask = r.conf[4];
            dc.param = r.conf[5];
            n.last_device = DEV_NONE;
            n.state = ST_READ_CONF;
            n.next_state = ST_LOAD_CONF;
            break;
        case BLOCK_REF_DEV:
            n.state = ST_SET_LAYOUT;
            n.ref_dev_block = true;
            break;
        case BLOCK_REF_MEM:
            n.state = ST_SET_LAYOUT;
            n.ref_dev_mem = true;
            break;
        case BLOCK_EXPANDER:
            t.exp[r.slot & 3].en = r.conf[3] & 1;
            t.exp[r.slot & 3].wo = (r.conf[3] >> 1) & 1;
            t.exp[r.slot & 3].init = r.conf[4];
            n.next_state = ST_LOAD_CONF;
            n.state = ST_READ_CONF;
            break;
        default:
            n.error = ERR_NOT_SUPPORTED_BLOCK;
            n.state = ST_STOP;
            break;
        }
        break;
    }
    case ST_READ_ADRFILL_FW_ROM:
        n.ddr3_addr = (DDR3_FW_PACK + ((uint32_t)(r.conf[3] & 15) << 24 | (uint32_t)r.conf[2] << 16 | (uint32_t)r.conf[1] << 8 | r.conf[0])) & MASK28;
        n.ddr3_rd = true;
        n.next_state = ST_READ_CONF;
        n.state = ST_FILL_RAM;
        break;
    case ST_FILL_RAM:
        fill_ram(r, n);
        break;
    case ST_SET_LAYOUT: {
        if (r.size == 0) {
            if (r.ref_add) n.ref_ram = (r.ref_ram + 1) & 15;
            if (r.save_addr2 != 0) {
                n.ddr3_addr = r.save_addr2;
                n.save_addr2 = 0;
                n.ddr3_rd = true;
            }
            n.ref_add = false;
            n.ref_sram_add = false;
            n.set_offset = false;
            n.fix_offset = false;
            n.mapper = MAPPER_NONE;
            n.mapper_param = 0;
            n.mapper_fw = false;
            n.state = r.next_state;
            n.next_state = ST_LOAD_CONF;
        }
        n.block = (r.block + 1) & 3;
        n.size = (r.size - 1) & 3;
        if (!r.fix_offset) n.offset = (r.offset + 1) & 3;
        lay_we = true;
        uint32_t ref_ram = lay_ref_ram(lay_d), ref_sram = (lay_d >> 14) & 3, offset_ram = lay_offset_ram(lay_d), device_ref = lay_device_ref(lay_d);
        uint32_t mapper = lay_mapper(lay_d), mapper_param = lay_mapper_param(lay_d), cart_num = lay_d & 1;
        if (r.ref_add) ref_ram = r.ref_ram;
        if (r.set_offset) offset_ram = r.offset;
        if (r.mapper != MAPPER_NONE) {
            mapper = r.mapper;
            mapper_param = r.mapper_param;
            if (r.mapper_fw) L->t.fw_block |= (uint64_t)1 << lay_wa; else L->t.fw_block &= ~((uint64_t)1 << lay_wa);
            if (r.mapper == MAPPER_FSA1FM1) n.fw_mapper = true;
            if (r.fw_space && (r.mapper == MAPPER_ASCII16X || r.mapper == MAPPER_KUC || r.mapper == MAPPER_YAMANOOTO || r.mapper == MAPPER_MFRSD1 || r.mapper == MAPPER_MFRSD3)) {
                const int k = (r.cart_id ? 2 : 0) | (r.mapper == MAPPER_MFRSD3 ? 1 : 0);
                n.fl_en |= 1 << k;
                n.fl_ref[k] = (uint8_t)ref_ram;
                if (r.mapper == MAPPER_MFRSD1) n.fl_mf |= 1 << k; else n.fl_mf &= ~(1 << k);
            }
            if (r.mapper == MAPPER_PANASONIC_RAM) L->main_ram_en = true;
        } else {
            // the module writes fw_block only in the branch above
        }
        if (((r.conf[0] & 7) == CONF_BLOCK) && ((r.conf[2] & 15) == BLOCK_CART)) cart_num = r.conf[3] & 1;
        if (r.ref_sram_add) ref_sram = r.ref_sram;
        if (r.device != DEV_NONE) device_ref = r.current_io_ref_mapper;
        if (r.ref_dev_block) {
            // lay_q1: block conf[3] of this slot, or of the slot / subslot in conf[4] (bit 7)
            const uint32_t q1 = lay_get((uint8_t)((((r.conf[4] & 0x80) ? (r.conf[4] & 15) : ((r.slot & 3) << 2 | (r.subslot & 3))) << 2) | (r.conf[3] & 3)));
            device_ref = lay_device_ref(q1);
            n.ref_dev_block = false;
        }
        if (r.ref_dev_mem) {
            const uint32_t q1 = lay_get((uint8_t)((((r.conf[4] & 0x80) ? (r.conf[4] & 15) : ((r.slot & 3) << 2 | (r.subslot & 3))) << 2) | (r.conf[3] & 3)));
            ref_ram = lay_ref_ram(q1);
            mapper = lay_mapper(q1);
            mapper_param = lay_mapper_param(q1);
            offset_ram = lay_offset_ram(q1);
            n.ref_dev_mem = false;
        }
        lay_d = lay_pack(ref_ram, ref_sram, offset_ram, device_ref, mapper, mapper_param, cart_num);
        if (r.device == DEV_TC8566AF || r.device == DEV_WD2793) {                  // drive pair of the controller
            dc.wt = r.device;
            dc.wk = r.last_device_num;
            dc.bits = 16;
            dc.param = (uint8_t)(r.fw_space ? 0 : 0x80);
            if (r.last_device_num & 1) n.fdd = (uint8_t)((r.fdd & ~0x0C) | ((r.conf[4] >> 2) & 3) << 2); else n.fdd = (uint8_t)((r.fdd & ~0x03) | ((r.conf[4] >> 2) & 3));
        }
        break;
    }
    case ST_SEARCH_CRC32_INIT:
        search_crc(r, n);
        break;
    case ST_SEARCH_CRC32:
        n.state = ST_STOP;
        break;
    case ST_GET_FW_ADDR:
        n.ddr3_addr = (DDR3_FW_PACK + ((uint32_t)(r.conf[2] & 15) << 16 | (uint32_t)r.conf[1] << 8 | r.conf[0])) & MASK28;
        n.ddr3_rd = true;
        n.read_cnt = 5;
        n.state = ST_READ_CONF;
        n.next_state = ST_LOAD_CONF;
        break;
    case ST_LOAD_KBD_LAYOUT:
        // 512 bytes of the table, one per step, each asking for the next
        n.ddr3_rd = true;
        if (r.kb_left == 511) {
            n.kb_left = 0;
            n.state = ST_READ_CONF;
        } else {
            n.kb_left = r.kb_left + 1;
        }
        break;
    default:
        break;
    }
    // the writes of this step
    if (lay_we) L->t.lay[lay_wa & 63] = lay_d;
    if (ram_we) L->t.ram[ram_wa & 15] = ram_d;
    dev_apply();
    L->r = n;
    return true;
}

}  // namespace

const char *error_text(int err)
{
    switch (err) {
    case ERR_NONE: return "no error";
    case ERR_BAD_MSX_CONF: return "the machine pack is not a machine pack";
    case ERR_NOT_SUPPORTED_CONF: return "the machine pack needs a newer core";
    case ERR_NOT_SUPPORTED_BLOCK: return "the machine pack holds a block this core does not know";
    case ERR_BAD_MSX_FW_CONF: return "the firmware pack is not a firmware pack";
    case ERR_NOT_FW_CONF: return "no firmware configuration for the cartridge";
    case ERR_DEVICE_MISSING: return "the machine needs more copies of a device than this core has";
    case ERR_MISSING_SOURCE: return "the machine needs a device this core does not have";
    case ERR_NO_CRC_DB: return "the ROM needs a mapper: vampier.db is missing";
    case ERR_NO_CRC_FOUND: return "the ROM is not in vampier.db: its mapper is not known";
    case ERR_NO_MEMORY: return "not enough system memory";
    case ERR_FDC_PRESENT: return "the machine has a disk controller already";
    case ERR_ROM_TOO_BIG: return "the ROM is too big";
    case ERR_IO: return "a file could not be read";
    case ERR_BUFFER: return "the firmware pack does not fit the loader's buffer";
    default: return "unknown loader error";
    }
}

void init(Loader *l) { memset(l, 0, sizeof *l); }

void build(Loader *l, const Request &rq, const Sources &src, Result *out)
{
    static Walk w;
    memset(&w.dc, 0, sizeof w.dc);
    w.L = l;
    w.rq = &rq;
    w.src = &src;
    w.out = out;
    w.io_err = w.buf_err = false;
    w.ram_end = 0;
    w.mp_base = 0;
    w.mp_len = 0;
    w.db_base = 0;
    w.db_len = 0;
    w.ncopies = 0;
    w.fw_len = 0;
    if (src.machine.size && src.machine.rewind) src.machine.rewind(src.machine.ctx);
    // the firmware pack's tables: header, directory, configurations, the table of ROM addresses
    if (src.firmware.size) {
        if (!src.firmware.rewind || !src.firmware.rewind(src.firmware.ctx)) w.io_err = true;
        const uint32_t want = src.firmware.size < FW_BUF ? src.firmware.size : FW_BUF;
        uint32_t got = 0;
        while (got < want && !w.io_err) {
            const uint32_t k = src.firmware.read(src.firmware.ctx, w.fw_buf + got, want - got);
            if (!k) { w.io_err = true; break; }
            got += k;
        }
        w.fw_len = got;
    }
    // the load event: a load request ends what runs and starts over through IDLE (restart; fdc_cart_off cleared)
    l->r.restart = true;
    l->r.state = ST_IDLE;
    l->r.fdc_cart_off = false;
    l->r.ddr3_rd = false;
    uint32_t steps = 0;
    while (w.step()) {
        if (++steps > 400000000u) { w.io_err = true; break; }
    }
    memset(out, 0, sizeof *out);
    out->error = l->r.error;
    if (w.buf_err) out->error = ERR_BUFFER;
    if (w.io_err) out->error = ERR_IO;
    if (out->error == ERR_NONE && l->r.state == ST_STOP) out->error = l->r.error;
    if (out->error == ERR_NONE && !w.flush_copies()) out->error = ERR_IO;
    Tables &t = l->t;
    t.config = (uint16_t)((l->r.cpu & 3) | (l->r.wait_count & 7) << 2 | (l->r.cpu_clock_sel & 7) << 5 | (l->r.cmos_z80 & 1) << 8 | (l->r.vdp_io_wait & 1) << 9 | (l->r.fdd & 63) << 10);
    out->t = t;
    out->fw_switch = l->t.fw_block != 0 || l->r.fw_mapper;
    memcpy(out->machine_id, l->machine_id, 32);
    out->rom_crc[0] = l->rom_crc[0];
    out->rom_crc[1] = l->rom_crc[1];
    out->main_ram_en = l->main_ram_en;
    out->ram_end = w.ram_end;
    for (int k = 0; k < 4; k++) {
        out->flash[k].en = (l->r.fl_en >> k) & 1;
        const uint64_t e = l->t.ram[l->r.fl_ref[k] & 15];
        out->flash[k].addr = (uint32_t)(e >> 18) & MASK27;
        out->flash[k].size = (uint32_t)(e >> 1) & 0x1FFFF;
        out->flash[k].lo = (k & 1) ? 0x700000 : ((l->r.fl_mf >> k) & 1) ? 0x010000 : 0;
    }
}

void write_tables(const Bus &bus, const Result &r)
{
    auto w = [&](uint32_t off, uint8_t v) { bus.ld(bus.ctx, off, v); };
    const Tables &t = r.t;
    for (int i = 0; i < 64; i++) for (int b = 0; b < 3; b++) w(LD_LAY + 4 * i + b, (uint8_t)(t.lay[i] >> (8 * b)));
    for (int i = 0; i < 16; i++) for (int b = 0; b < 6; b++) w(LD_RAM + 8 * i + b, (uint8_t)(t.ram[i] >> (8 * b)));
    for (int b = 0; b < 8; b++) w(LD_FWBLK + b, (uint8_t)(t.fw_block >> (8 * b)));
    for (int i = 0; i < 4; i++) {
        for (int b = 0; b < 4; b++) w(LD_SRAM + 8 * i + b, (uint8_t)(t.sram[i].addr >> (8 * b)));
        w(LD_SRAM + 8 * i + 4, (uint8_t)t.sram[i].size);
        w(LD_SRAM + 8 * i + 5, (uint8_t)(t.sram[i].size >> 8));
    }
    for (int i = 0; i < 8; i++) {
        for (int b = 0; b < 4; b++) w(LD_IOMEM + 8 * i + b, (uint8_t)(t.iomem[i].memory >> (8 * b)));
        w(LD_IOMEM + 8 * i + 4, t.iomem[i].size);
    }
    for (int i = 0; i < 4; i++) {
        w(LD_EXP + 4 * i, (uint8_t)((t.exp[i].wo ? 2 : 0) | (t.exp[i].en ? 1 : 0)));
        w(LD_EXP + 4 * i + 1, t.exp[i].init);
    }
    w(LD_CONFIG, (uint8_t)t.config);
    w(LD_CONFIG + 1, (uint8_t)(t.config >> 8));
    for (int g = 0; g < 32; g++) {
        for (int k = 0; k < 3; k++) {
            const Device &d = t.dev[g][k];
            const uint32_t o = LD_DEV + 4 * (g * 4 + k);
            w(o, d.port);
            w(o + 1, d.mask);
            w(o + 2, d.param);
            w(o + 3, (uint8_t)((d.enable ? 0x40 : 0) | (d.device_ref & 7) << 3 | (d.mem_ref & 7)));
        }
    }
}

int load(Loader *l, const Bus &bus, const Request &rq, const Sources &src, Result *out, uint32_t timeout_ms)
{
    const uint8_t c0 = bus.ctrl_get(bus.ctx);
    bus.ctrl_set(bus.ctx, (uint8_t)(c0 | CTRL_RESET_HOLD | CTRL_LOAD_HOLD));
    build(l, rq, src, out);
    if (out->error != ERR_NONE) return out->error;
    write_tables(bus, *out);
    uint32_t t0 = bus.now_ms(bus.ctx);
    while (!(bus.status(bus.ctx) & STATUS_LOAD_DONE)) {
        if (bus.now_ms(bus.ctx) - t0 > timeout_ms) return ERR_IO;
        bus.delay_ms(bus.ctx, 1);
    }
    bus.ctrl_set(bus.ctx, (uint8_t)(bus.ctrl_get(bus.ctx) & ~CTRL_LOAD_HOLD));
    t0 = bus.now_ms(bus.ctx);
    while (bus.status(bus.ctx) & STATUS_LOAD_DONE) {
        if (bus.now_ms(bus.ctx) - t0 > timeout_ms) return ERR_IO;
        bus.delay_ms(bus.ctx, 1);
    }
    if (bus.inval) bus.inval(bus.ctx);
    return ERR_NONE;
}

}  // namespace msxload
