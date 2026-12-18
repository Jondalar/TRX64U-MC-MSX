// SPDX-License-Identifier: GPL-3.0-or-later
// The keys of the MSX core, made by the app (docs/specs/msx-architecture.md 6.5.3 R3, 9.5; WP-R3). The gateware keeps only the 16 x 8 matrix
// (rtl/own/keyboard.sv); everything that decides which cell goes down is here.
//
// The KEY register's 10 bits (ps2_key[9:0] of rtl/own/keyboard.sv) and the code of a RAWKEY event are the same thing:
//   code    7 bits {row[3:0], col[2:0]} of the cell, row = the PPI's port C row, col = the bit of port B
//   KEY     byte 0 = code (bit 7 = 0), byte 1 = 2 for a key down, 0 for a key up (ps2_key[9] = down); the write of byte 1 is the event
//   RAWKEY  {release, code}; the gateware turns it into the same 10 bits
//   code 0x7F (row 15, col 7) is no cell: a key down toggles the machine's pause (the PC's Pause key)
// Rows 0 to 8 and 11 are used by the MSX tables; the rest is free.
//
// Three sources set cells:
//   the USB keyboard   by the base's [rawkeys] record (desc.toml): HID usage -> code, no code of ours runs. By position only: the base turns a key into
//                      its code before the application sees it, so a character mode (the PC layouts of MiSTer's option [87:90]) cannot exist there
//   the C64 keyboard   msxkbd_c64_poll: by position, or by character (typing: MiSTer's keyboard.sv, ported), chosen by the setting "C64 keys"
//   msxkbd_event       a key with its position and, in character mode, its character: what the equivalence bench feeds in place of PS/2 events
// The engine owns what it asked the machine to hold (`sent`), so a menu or a reset has one thing to release.
#ifndef MSXKBD_H
#define MSXKBD_H

#include <stdint.h>

enum { MSXKBD_PAUSE_CODE = 0x7F };
enum { MSXKBD_LAYOUT_NONE = 0, MSXKBD_LAYOUT_50ON = 1, MSXKBD_LAYOUT_JIS = 2 };
enum { MSXKBD_CHR_NONE = 0, MSXKBD_CHR_POS = 0xFFFF };       // msxkbd_event: a character key that types nothing / that has no character and goes by position

// How the engine writes: one KEY event, false when the register has not taken the last one (the engine tries again at the next tick)
struct MsxkbdIo {
    void *ctx;
    bool (*key)(void *ctx, uint8_t code, bool down);
};

struct MsxkbdEv {
    uint16_t id, chr;
    uint8_t pos;                                            // row << 4 | col, 0xFF none: MiSTer's positional table gives it
    bool down, charkey;
};

struct Msxkbd {
    MsxkbdIo io;
    // the machine
    const uint8_t *chars;                                   // the machine's character table (words of 16 bits, low byte first), null: none
    uint32_t nchars;
    uint8_t layout;
    bool by_char;
    bool kana;                                              // the KANA LED (STATUS b5)
    // what the machine holds and what the sources want: per row, a bit per column, clear = down (the matrix as the PPI reads it)
    uint8_t sent[16], want[16];
    // the state of keyboard.sv, in ms
    uint8_t row_pos[16];                                    // cell bit clear = down, as the matrix
    enum { S_IDLE, S_TYPE, S_FLUSH, S_SEQ, S_DEAD1, S_DEAD2, S_MODS, S_PRESS, S_UP, S_UP2, S_UP3, S_DELAY } state, ret;
    MsxkbdEv q[32];
    uint8_t qh, qt;
    MsxkbdEv ev;
    uint8_t slot_v;
    uint16_t slot_id[4];
    uint8_t slot_pos[4];
    bool ovr_on, tkey_v, last_v;
    uint8_t ovr_mods, tkey, k_pos, k_mods, k_dead, d_pos, d_mods;
    uint16_t last_id;
    uint32_t now, tmr_until, held_since;
    // the C64 side
    uint8_t c64_down[8];                                    // the keys the last poll saw
    bool c64_have;
    uint32_t c64_last_ms;
    uint8_t c64_ign[8];                                     // held across the menu: ignored until released
    uint16_t c64_id[64];                                    // per key: the logical id its press was given
    uint8_t c64_pos[64], c64_kind[64];
    bool mods_shift, mods_ctrl, mods_graph, mods_code;
};

void msxkbd_init(Msxkbd *k, const MsxkbdIo *io);
void msxkbd_set_machine(Msxkbd *k, uint8_t layout, const uint8_t *chars, uint32_t nchars);
void msxkbd_set_mode(Msxkbd *k, bool by_char);
void msxkbd_set_kana(Msxkbd *k, bool led);
// All keys of ours up (a menu, a reset, a new machine): the machine is told to release what it holds
void msxkbd_release_all(Msxkbd *k, uint32_t now_ms);
// A key event as MiSTer's keyboard.sv takes it; the caller says what the PS/2 code meant
void msxkbd_event(Msxkbd *k, const MsxkbdEv *ev);
// The four modifiers of the C64 side as positional keys
void msxkbd_set_mods(Msxkbd *k, bool shift, bool ctrl, bool graph, bool code);
// Time and output: runs the typing, writes what the machine does not hold yet. Returns true while something is pending
bool msxkbd_tick(Msxkbd *k, uint32_t now_ms);
// The C64 keyboard: m[col] bit row = down (CoreIo::keys_read), the poll of the application. A gap longer than MSXKBD_GAP_MS since the last poll
// (the menu was open) takes the keys held now as the baseline
enum { MSXKBD_GAP_MS = 60 };
void msxkbd_c64_poll(Msxkbd *k, uint32_t now_ms, const uint8_t m[8]);

// The tables the application and its tests share
// the cell of each C64 key (col * 8 + row) by position, row << 4 | col, 0xFF none (the modifiers, and the shifted meaning of seven keys, are in the code)
extern const uint8_t msxkbd_c64_pos[64];
// the characters of a C64 key (unshifted, shifted), 0 none
extern const uint16_t msxkbd_c64_chr[64][2];
// a character -> its key and modifiers in the machine's table; false when it has none (table: words, dead = the table's dead key index)
bool msxkbd_lookup(const uint8_t *chars, uint32_t nchars, uint16_t chr, uint8_t *pos, uint8_t *mods, uint8_t *dead, uint8_t *dpos, uint8_t *dmods);

// What the library `msxkbd` hands to the library that loads a machine (the export "msxkbd", major 1): the machine's layout and character table
// (MachineInfo::keyboard and the table the pack writer sends: msxpack.cc k_kbd_chars) and the release of every key of ours
struct MsxkbdApi {
    uint32_t size;
    void (*set_machine)(uint8_t layout, const uint8_t *chars, uint32_t nchars);
    void (*release_all)(void);
};

#endif
