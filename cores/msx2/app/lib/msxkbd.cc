// SPDX-License-Identifier: GPL-3.0-or-later
// The keys of the MSX core: the engine of msxkbd.h. Derived from MSX_MiSTer's keyboard.sv (GPL-3.0-or-later, Copyright (c) 2024 Molekula): the
// typing of a character (the machine's table -> key and modifiers, held together, the modifiers leading and trailing the key) is that file's
// state machine, ported from clocks to milliseconds; the matrix it drove is now ours (rtl/own/keyboard.sv) and the engine writes its cells.
#include <string.h>
#include "msxkbd.h"

namespace {

enum { T_MOD = 2, T_HOLD = 80 };      // MiSTer's T_MOD (modifiers lead and trail a key by 2 ms) and T_HOLD (shortest press: an MSX1 BIOS scans every 3rd frame)

inline uint16_t word(const uint8_t *t, uint32_t n, uint32_t i) { return 2 * i + 1 < n ? (uint16_t)(t[2 * i] | (t[2 * i + 1] << 8)) : 0; }

// the matrix as keyboard.sv's kb_data gives it: the positional keys, the override of SHIFT, GRAPH and CODE while a character is typed, the typed keys
void render(Msxkbd *k, uint8_t out[16])
{
    memcpy(out, k->row_pos, 16);
    if (k->ovr_on) {
        out[6] = (uint8_t)(out[6] | 0x15);
        for (int b = 0; b < 3; b++) {
            if (k->ovr_mods & (1 << b)) {
                out[6] = (uint8_t)(out[6] & ~(1 << (b * 2)));
            }
        }
    }
    for (int i = 0; i < 4; i++) {
        if (k->slot_v & (1 << i)) {
            out[k->slot_pos[i] >> 4] = (uint8_t)(out[k->slot_pos[i] >> 4] & ~(1 << (k->slot_pos[i] & 7)));
        }
    }
    if (k->tkey_v) {
        out[k->tkey >> 4] = (uint8_t)(out[k->tkey >> 4] & ~(1 << (k->tkey & 7)));
    }
}

bool qpush(Msxkbd *k, const MsxkbdEv &e)
{
    const uint8_t n = (uint8_t)((k->qh + 1) % 32);
    if (n == k->qt) {
        return false;
    }
    k->q[k->qh] = e;
    k->qh = n;
    return true;
}

void delay(Msxkbd *k, uint32_t ms, int ret)
{
    k->tmr_until = k->now + ms;
    k->ret = (decltype(k->ret))ret;
    k->state = Msxkbd::S_DELAY;
}

void pos_key(Msxkbd *k, uint8_t pos, bool down)
{
    if (pos == 0xFF) {
        return;
    }
    uint8_t &r = k->row_pos[pos >> 4];
    r = down ? (uint8_t)(r & ~(1 << (pos & 7))) : (uint8_t)(r | (1 << (pos & 7)));
}

// the state machine of keyboard.sv, one event at a time; returns when it waits for time or has nothing to do
void run(Msxkbd *k)
{
    for (int guard = 0; guard < 64; guard++) {
        switch (k->state) {
        case Msxkbd::S_IDLE: {
            if (k->qh == k->qt) {
                return;
            }
            const MsxkbdEv e = k->q[k->qt];
            k->qt = (uint8_t)((k->qt + 1) % 32);
            k->ev = e;
            const bool repeat = e.down && k->last_v && e.id == k->last_id;
            if (e.down) {
                k->last_v = true;
                k->last_id = e.id;
            } else if (e.id == k->last_id) {
                k->last_v = false;
            }
            const bool char_mode = k->by_char && k->chars != nullptr;
            if (repeat) {
                break;
            }
            if (!char_mode || !e.charkey) {
                pos_key(k, e.pos, e.down);
            } else if (!e.down) {
                bool hit = false;
                for (int i = 0; i < 4; i++) {
                    hit = hit || ((k->slot_v & (1 << i)) && k->slot_id[i] == e.id);
                }
                if (hit) {
                    k->state = Msxkbd::S_UP;
                } else {
                    pos_key(k, e.pos, false);
                }
            } else if (!(k->row_pos[6] & 0x04) || !(k->row_pos[6] & 0x10) || k->kana) {
                pos_key(k, e.pos, true);                         // GRAPH or CODE held, or kana: the user picks the key
            } else if (e.chr == MSXKBD_CHR_POS) {
                pos_key(k, e.pos, true);
            } else if (e.chr == MSXKBD_CHR_NONE) {
                // no character: nothing
            } else {
                uint8_t dpos = 0, dmods = 0;
                if (msxkbd_lookup(k->chars, k->nchars, e.chr, &k->k_pos, &k->k_mods, &k->k_dead, &dpos, &dmods)) {
                    k->d_pos = dpos;
                    k->d_mods = dmods;
                    k->state = Msxkbd::S_TYPE;
                }
            }
            break;
        }
        case Msxkbd::S_TYPE:
            // keys with the same modifiers are held together, another key takes over
            if (k->k_dead == 0 && k->slot_v != 0 && k->ovr_mods == k->k_mods) {
                if (k->slot_v != 0xF) {
                    int f = !(k->slot_v & 1) ? 0 : !(k->slot_v & 2) ? 1 : !(k->slot_v & 4) ? 2 : 3;
                    k->slot_v = (uint8_t)(k->slot_v | (1 << f));
                    k->slot_id[f] = k->ev.id;
                    k->slot_pos[f] = k->k_pos;
                    k->held_since = k->now;
                }
                k->state = Msxkbd::S_IDLE;
            } else {
                k->state = k->slot_v != 0 ? Msxkbd::S_FLUSH : Msxkbd::S_SEQ;
            }
            break;
        case Msxkbd::S_FLUSH:
            if (k->now - k->held_since < T_HOLD) {
                return;
            }
            k->slot_v = 0;
            delay(k, T_MOD, Msxkbd::S_SEQ);
            break;
        case Msxkbd::S_SEQ:
            if (k->k_dead != 0) {
                k->ovr_on = true;
                k->ovr_mods = k->d_mods;
                delay(k, T_MOD, Msxkbd::S_DEAD1);
            } else {
                k->state = Msxkbd::S_MODS;
            }
            break;
        case Msxkbd::S_DEAD1:
            k->tkey_v = true;
            k->tkey = k->d_pos;
            delay(k, T_HOLD, Msxkbd::S_DEAD2);
            break;
        case Msxkbd::S_DEAD2:
            k->tkey_v = false;
            delay(k, T_MOD, Msxkbd::S_MODS);
            break;
        case Msxkbd::S_MODS:
            k->ovr_on = true;
            k->ovr_mods = k->k_mods;
            delay(k, T_MOD, Msxkbd::S_PRESS);
            break;
        case Msxkbd::S_PRESS:
            k->slot_v = 1;
            k->slot_id[0] = k->ev.id;
            k->slot_pos[0] = k->k_pos;
            k->held_since = k->now;
            k->state = Msxkbd::S_IDLE;
            break;
        // release: the key first, the modifiers of the PC keyboard come back after it
        case Msxkbd::S_UP: {
            if (k->now - k->held_since < T_HOLD) {
                return;
            }
            for (int i = 0; i < 4; i++) {
                if ((k->slot_v & (1 << i)) && k->slot_id[i] == k->ev.id) {
                    k->slot_v = (uint8_t)(k->slot_v & ~(1 << i));
                }
            }
            k->state = Msxkbd::S_UP2;
            break;
        }
        case Msxkbd::S_UP2:
            if (k->slot_v == 0) {
                delay(k, T_MOD, Msxkbd::S_UP3);
            } else {
                k->state = Msxkbd::S_IDLE;
            }
            break;
        case Msxkbd::S_UP3:
            k->ovr_on = false;
            k->state = Msxkbd::S_IDLE;
            break;
        case Msxkbd::S_DELAY:
            if (k->now < k->tmr_until) {
                return;
            }
            k->state = k->ret;
            break;
        }
    }
}

// the keys of the C64 whose SHIFTED meaning is another MSX key: the shift is then the key's, not the MSX's
struct Shifted { uint8_t key, pos; };
const Shifted shifted_keys[] = {
    { 0, 0x82 },    // INS/DEL: INS
    { 2, 0x84 },    // CRSR right: left
    { 3, 0x83 },    // F7: F8 = DEL
    { 4, 0x66 },    // F1: F2
    { 5, 0x70 },    // F3: F4
    { 6, 0x76 },    // F5: F6 = SELECT
    { 7, 0x85 },    // CRSR down: up
};

enum { C64_LSHIFT = 15, C64_RSHIFT = 52, C64_CTRL = 58, C64_CBM = 61 };

}  // namespace

// the cell of each C64 key (col * 8 + row) by position: the cell that MiSTer's positional table gives the PC key at the same place (sim/kbd/kbd.sh checks it
// against both layouts); 0xFF none. Modifiers and the keys that are special are handled in msxkbd_c64_poll
const uint8_t msxkbd_c64_pos[64] = {
    0x75,0x77,0x87,0x63,0x65,0x67,0x71,0x86,
    0x03,0x54,0x26,0x04,0x57,0x50,0x32,0xFF,
    0x05,0x47,0x31,0x06,0x30,0x33,0x51,0x55,
    0x07,0x56,0x34,0x10,0x27,0x35,0x52,0x53,
    0x11,0x36,0x37,0x00,0x42,0x40,0x44,0x43,
    0x12,0x45,0x41,0x13,0x23,0x17,0x15,0x22,
    0x14,0x16,0x20,0x81,0xFF,0x21,0x25,0x24,
    0x01,0x72,0xFF,0x02,0x80,0xFF,0x46,0x74,
};
const uint16_t msxkbd_c64_chr[64][2] = {
    {0x0000,0x0000}, {0x0000,0x0000}, {0x0000,0x0000}, {0x0000,0x0000}, {0x0000,0x0000}, {0x0000,0x0000}, {0x0000,0x0000}, {0x0000,0x0000},
    {0x0033,0x0023}, {0x0077,0x0057}, {0x0061,0x0041}, {0x0034,0x0024}, {0x007A,0x005A}, {0x0073,0x0053}, {0x0065,0x0045}, {0x0000,0x0000},
    {0x0035,0x0025}, {0x0072,0x0052}, {0x0064,0x0044}, {0x0036,0x0026}, {0x0063,0x0043}, {0x0066,0x0046}, {0x0074,0x0054}, {0x0078,0x0058},
    {0x0037,0x0027}, {0x0079,0x0059}, {0x0067,0x0047}, {0x0038,0x0028}, {0x0062,0x0042}, {0x0068,0x0048}, {0x0075,0x0055}, {0x0076,0x0056},
    {0x0039,0x0029}, {0x0069,0x0049}, {0x006A,0x004A}, {0x0030,0x0000}, {0x006D,0x004D}, {0x006B,0x004B}, {0x006F,0x004F}, {0x006E,0x004E},
    {0x002B,0x0000}, {0x0070,0x0050}, {0x006C,0x004C}, {0x002D,0x0000}, {0x002E,0x003E}, {0x003A,0x005B}, {0x0040,0x0000}, {0x002C,0x003C},
    {0x00A3,0x0000}, {0x002A,0x0000}, {0x003B,0x005D}, {0x0000,0x0000}, {0x0000,0x0000}, {0x003D,0x0000}, {0x005E,0x0000}, {0x002F,0x003F},
    {0x0031,0x0021}, {0x0000,0x0000}, {0x0000,0x0000}, {0x0032,0x0022}, {0x0000,0x0000}, {0x0000,0x0000}, {0x0071,0x0051}, {0x0000,0x0000},
};

bool msxkbd_lookup(const uint8_t *chars, uint32_t nchars, uint16_t chr, uint8_t *pos, uint8_t *mods, uint8_t *dead, uint8_t *dpos, uint8_t *dmods)
{
    if (!chars) {
        return false;
    }
    uint32_t lo = 0, hi = word(chars, nchars, 1) & 0x7FF;
    while (lo < hi) {
        const uint32_t mid = (lo + hi) >> 1;
        const uint16_t c = word(chars, nchars, 16 + 2 * mid);
        if (c == chr) {
            const uint16_t info = word(chars, nchars, 17 + 2 * mid);
            *pos = (uint8_t)info;
            *mods = (uint8_t)((info >> 8) & 7);
            *dead = (uint8_t)((info >> 11) & 7);
            *dpos = 0;
            *dmods = 0;
            if (*dead) {
                const uint16_t d = word(chars, nchars, 8 + *dead);
                *dpos = (uint8_t)d;
                *dmods = (uint8_t)((d >> 8) & 7);
            }
            return true;
        }
        if (c < chr) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return false;
}

void msxkbd_init(Msxkbd *k, const MsxkbdIo *io)
{
    memset(k, 0, sizeof *k);
    k->io = *io;
    memset(k->row_pos, 0xFF, sizeof k->row_pos);
    memset(k->sent, 0xFF, sizeof k->sent);
    k->layout = MSXKBD_LAYOUT_NONE;
    k->state = Msxkbd::S_IDLE;
}

void msxkbd_set_machine(Msxkbd *k, uint8_t layout, const uint8_t *chars, uint32_t nchars)
{
    k->layout = layout;
    k->chars = chars;
    k->nchars = nchars;
}

void msxkbd_set_mode(Msxkbd *k, bool by_char) { k->by_char = by_char; }
void msxkbd_set_kana(Msxkbd *k, bool led) { k->kana = led; }

void msxkbd_event(Msxkbd *k, const MsxkbdEv *ev)
{
    qpush(k, *ev);
}

void msxkbd_set_mods(Msxkbd *k, bool shift, bool ctrl, bool graph, bool code)
{
    if (shift != k->mods_shift) {
        pos_key(k, 0x60, shift);
    }
    if (ctrl != k->mods_ctrl) {
        pos_key(k, 0x61, ctrl);
    }
    if (graph != k->mods_graph) {
        pos_key(k, 0x62, graph);
    }
    if (code != k->mods_code) {
        pos_key(k, 0x64, code);
    }
    k->mods_shift = shift;
    k->mods_ctrl = ctrl;
    k->mods_graph = graph;
    k->mods_code = code;
}

void msxkbd_release_all(Msxkbd *k, uint32_t now_ms)
{
    k->now = now_ms;
    memset(k->row_pos, 0xFF, sizeof k->row_pos);
    k->slot_v = 0;
    k->ovr_on = k->tkey_v = k->last_v = false;
    k->qh = k->qt = 0;
    k->state = Msxkbd::S_IDLE;
    k->mods_shift = k->mods_ctrl = k->mods_graph = k->mods_code = false;
    memset(k->c64_down, 0, sizeof k->c64_down);
    k->c64_have = false;
}

bool msxkbd_tick(Msxkbd *k, uint32_t now_ms)
{
    k->now = now_ms;
    run(k);
    render(k, k->want);
    bool pending = k->state != Msxkbd::S_IDLE || k->qh != k->qt;
    for (int r = 0; r < 16; r++) {
        const uint8_t diff = (uint8_t)(k->want[r] ^ k->sent[r]);
        for (int c = 0; c < 8 && diff; c++) {
            if (!(diff & (1 << c))) {
                continue;
            }
            const bool down = !(k->want[r] & (1 << c));
            if (!k->io.key || !k->io.key(k->io.ctx, (uint8_t)(r * 8 + c), down)) {
                return true;                                     // the register is busy: the rest at the next tick
            }
            k->sent[r] = (uint8_t)(k->sent[r] ^ (1 << c));
        }
    }
    return pending;
}

void msxkbd_c64_poll(Msxkbd *k, uint32_t now_ms, const uint8_t m[8])
{
    k->now = now_ms;
    if (!k->c64_have || now_ms - k->c64_last_ms > MSXKBD_GAP_MS) {
        // the first poll, or the menu was open: what is down now was down before and is nobody's key until it has been up
        memcpy(k->c64_ign, m, 8);
        memset(k->c64_down, 0, 8);
        k->c64_have = true;
    }
    k->c64_last_ms = now_ms;
    uint8_t cur[8];
    for (int c = 0; c < 8; c++) {
        k->c64_ign[c] &= m[c];
        cur[c] = (uint8_t)(m[c] & ~k->c64_ign[c]);
    }
    auto down = [&](int i) { return (cur[i >> 3] >> (i & 7)) & 1; };
    auto was = [&](int i) { return (k->c64_down[i >> 3] >> (i & 7)) & 1; };
    const bool shift = down(C64_LSHIFT) || down(C64_RSHIFT);
    for (int i = 0; i < 64; i++) {
        if (i == C64_LSHIFT || i == C64_RSHIFT || i == C64_CTRL || i == C64_CBM) {
            continue;
        }
        if (down(i) && !was(i)) {
            uint8_t pos = msxkbd_c64_pos[i], kind = 0;
            for (const Shifted &s : shifted_keys) {
                if (s.key == i && shift) {
                    pos = s.pos;
                    kind = 2;                                    // this key's shift is its own
                }
            }
            MsxkbdEv e = {};
            e.id = (uint16_t)i;
            e.down = true;
            e.pos = pos;
            const uint16_t ch = msxkbd_c64_chr[i][shift ? 1 : 0];
            uint8_t p, mo, d, dp, dm;
            if (kind == 0 && k->by_char && k->chars && ch && msxkbd_lookup(k->chars, k->nchars, ch, &p, &mo, &d, &dp, &dm)) {
                e.charkey = true;
                e.chr = ch;
                kind = 1;
            }
            k->c64_pos[i] = pos;
            k->c64_kind[i] = kind;
            qpush(k, e);
        } else if (!down(i) && was(i)) {
            MsxkbdEv e = {};
            e.id = (uint16_t)i;
            e.down = false;
            e.pos = k->c64_pos[i];
            e.charkey = k->c64_kind[i] == 1;
            qpush(k, e);
        }
    }
    // the modifiers as positional keys; a key with a shift of its own takes the SHIFT, CTRL and C= together are CODE (the KANA key of a JIS machine is
    // the same cell: no chord there, Q5)
    bool consumed = false;
    for (int i = 0; i < 64; i++) {
        consumed = consumed || (down(i) && k->c64_kind[i] == 2);
    }
    const bool chord = down(C64_CTRL) && down(C64_CBM) && k->layout != MSXKBD_LAYOUT_JIS;
    msxkbd_set_mods(k, shift && !consumed, down(C64_CTRL) && !chord, down(C64_CBM) && !chord, chord);
    memcpy(k->c64_down, cur, 8);
}

// ---- the library: the base calls the poll every 5 ms while the machine runs (desc.toml [core] service_op), the settings call the other two operations
#ifndef MSXKBD_ENGINE_ONLY
#include <stddef.h>
#include "libapi.h"
#include "libfmt.h"
#include "drvtab.h"

namespace {

const LibApi *g_api;
Msxkbd g_k;
uint32_t g_now;
uint16_t g_last_t;

enum { ST_KEY_BUSY = 0x10, ST_KANA = 0x20 };
uint32_t reg(uint32_t addr) { return addr - DRV_ident_ADDR; }

bool key_write(void *, uint8_t code, bool down)
{
    if (g_api->io->rd(reg(DRV_machine_status_ADDR)) & ST_KEY_BUSY) {
        return false;
    }
    g_api->io->wr(reg(DRV_key_lo_ADDR), code);
    g_api->io->wr(reg(DRV_key_hi_ADDR), down ? 2 : 0);          // the write of this byte is the event
    return true;
}

int poll(CoreCtx *, const OpArgs &, OpOut &)
{
    if (!g_api->io) {
        return OPE_OK;
    }
    const uint16_t t = g_api->sys->ms_timer();
    g_now += (uint16_t)(t - g_last_t);
    g_last_t = t;
    uint8_t m[8];
    bool restore;
    if (g_api->io->keys_read(m, &restore)) {
        msxkbd_c64_poll(&g_k, g_now, m);
    }
    msxkbd_set_kana(&g_k, (g_api->io->rd(reg(DRV_machine_status_ADDR)) & ST_KANA) != 0);
    msxkbd_tick(&g_k, g_now);
    return OPE_OK;
}

int c64_mode(CoreCtx *, const OpArgs &a, OpOut &)
{
    msxkbd_set_mode(&g_k, a.i(0) == 1);
    return OPE_OK;
}

// option [94:93] of the status word (9.5): which kana arrangement the PSG's port B shows (0 the machine's own, 1 JIS, 2 50on); a read-modify-write of
// byte 11, then the commit of the whole word
int kana_layout(CoreCtx *, const OpArgs &a, OpOut &)
{
    if (!g_api->io) {
        return OPE_OK;
    }
    const uint32_t b = reg(DRV_status_word_w2_ADDR) + 3;
    const uint8_t v = g_api->io->rd(b);
    g_api->io->wr(b, (uint8_t)((v & ~0x60) | ((a.i(0) & 3) << 5)));
    g_api->io->wr(reg(DRV_status_word_commit_ADDR), 1);
    return OPE_OK;
}

void set_machine(uint8_t layout, const uint8_t *chars, uint32_t nchars) { msxkbd_set_machine(&g_k, layout, chars, nchars); }
void release_all(void) { msxkbd_release_all(&g_k, g_now); }

const ArgSpec mode_arg[] = { ARG_INT("value", 0, 1) };
const ArgSpec kana_arg[] = { ARG_INT("value", 0, 2) };
const LibOpDecl ops[] = { { "msxkbd.poll", nullptr, 0, poll }, { "msxkbd.c64_mode", mode_arg, 1, c64_mode }, { "msxkbd.kana_layout", kana_arg, 1, kana_layout } };
const MsxkbdApi api_table = { sizeof(MsxkbdApi), set_machine, release_all };
const LibExportDecl exports[] = { { "msxkbd", 1, &api_table, (uint32_t)sizeof api_table } };

}  // namespace

extern "C" int msxkbd_register(const LibApi *api, LibRecord *out)
{
    if (api->abi_major != U2A_ABI_MAJOR) {
        return 1;
    }
    g_api = api;
    const MsxkbdIo io = { nullptr, key_write };
    msxkbd_init(&g_k, &io);
    g_last_t = api->sys ? api->sys->ms_timer() : 0;
    out->ops = ops;
    out->nops = 3;
    out->export_list = exports;
    out->nexport_list = 1;
    return 0;
}
#endif
