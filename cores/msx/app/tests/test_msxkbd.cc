// SPDX-License-Identifier: GPL-3.0-or-later
// The host test of the MSX core's keyboard (lib/msxkbd.cc, app/desc.toml [rawkeys]), built by ci/lint.sh against the pinned SDK and the driver table of
// app/gateware.toml. The equivalence with MiSTer's keyboard.sv, every character of every table and the base's rawkeys.cc in the loop are sim/kbd/kbd.sh;
// this test is what needs no simulator:
//   K1 the USB table (desc.toml [rawkeys]) against the MSX matrix as the MSX Technical Data Book lists it (written out here, not read from the table)
//   K2 the library registers its operations and its export
//   K3 the C64 keyboard: a key goes into KEY as its cell, once, and its release once; the keys down at the first poll and across a gap are nobody's
//   K4 KEY is not written while STATUS says it is busy; nothing is lost
//   K5 the option [94:93] of the status word and its commit
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <fstream>
#include <sstream>
#include <vector>
#include "libapi.h"
#include "libfmt.h"
#include "drvtab.h"
#include "msxkbd.h"

extern "C" int msxkbd_register(const LibApi *api, LibRecord *out);

static int fails;
#define CHECK(c) do { const bool ok_ = (c); printf("%s line %d: %s\n", ok_ ? "ok  " : "FAIL", __LINE__, #c); fails += !ok_; } while (0)

// ---- K1: the table, read from the descriptor's text
static std::vector<int> list_of(const std::string &txt, const char *key)
{
    const size_t k = txt.find(std::string("\n") + key + " = [", txt.find("[rawkeys]"));
    const size_t b = txt.find('[', k), e = txt.find(']', b);
    std::string body = txt.substr(b + 1, e - b - 1), clean;
    for (size_t i = 0; i < body.size(); i++) clean += body[i];
    std::vector<int> v;
    std::stringstream ss(clean);
    std::string tok;
    while (std::getline(ss, tok, ',')) { if (tok.find("0x") != std::string::npos) v.push_back((int)strtol(tok.c_str() + tok.find("0x"), nullptr, 16)); }
    return v;
}
// the MSX matrix of the Technical Data Book: row r, bit c
static int cell(int r, int c) { return r * 8 + c; }
struct Exp { int usage, code; };

static uint8_t regs[0x10000];
static std::vector<std::pair<int, bool>> events;       // KEY events written: code, down
static uint8_t key_lo;
static uint16_t timer_ms;
static bool keys_down[64];
static uint8_t io_rd(uint32_t r) { return r < sizeof regs ? regs[r] : 0; }
static void io_wr(uint32_t r, uint8_t v)
{
    if (r >= sizeof regs) return;
    regs[r] = v;
    if (r == DRV_key_lo_ADDR - DRV_ident_ADDR) key_lo = v;
    if (r == DRV_key_hi_ADDR - DRV_ident_ADDR) events.push_back({key_lo, (v & 2) != 0});
}
static bool io_keys(uint8_t m[8], bool *restore)
{
    memset(m, 0, 8);
    for (int i = 0; i < 64; i++) if (keys_down[i]) m[i >> 3] |= (uint8_t)(1 << (i & 7));
    *restore = false;
    return true;
}
static uint16_t ms_timer() { return timer_ms; }
static void poll_once(const LibRecord &rec, int adv)
{
    timer_ms = (uint16_t)(timer_ms + adv);
    for (int i = 0; i < rec.nops; i++) {
        if (strcmp(rec.ops[i].name, "msxkbd.poll") == 0) {
            OpArgs a; OpOut o; char msg[40] = "";
            memset(&a, 0, sizeof a); memset(&o, 0, sizeof o);
            o.msg = msg; o.msglen = sizeof msg;
            rec.ops[i].fn(0, a, o);
        }
    }
}
static void op(const LibRecord &rec, const char *name, int v)
{
    for (int i = 0; i < rec.nops; i++) {
        if (strcmp(rec.ops[i].name, name) == 0) {
            OpArgs a; OpOut o; char msg[40] = "";
            memset(&a, 0, sizeof a); memset(&o, 0, sizeof o);
            a.n = 1; a.iv[0] = v; o.msg = msg; o.msglen = sizeof msg;
            rec.ops[i].fn(0, a, o);
        }
    }
}

int main()
{
    std::ifstream in("cores/msx/app/desc.toml");
    std::stringstream ss;
    ss << in.rdbuf();
    const std::string txt = ss.str();
    const std::vector<int> hid = list_of(txt, "hid"), mod = list_of(txt, "mod");
    CHECK(hid.size() >= 0x8C && mod.size() == 8);
    // the keys, by usage (USB HID usage tables, keyboard page) and by the position of the key on an MSX keyboard
    static const Exp exp[] = {
        {0x04, cell(2, 6)}, {0x05, cell(2, 7)}, {0x06, cell(3, 0)}, {0x07, cell(3, 1)}, {0x08, cell(3, 2)}, {0x09, cell(3, 3)}, {0x0A, cell(3, 4)}, {0x0B, cell(3, 5)},
        {0x0C, cell(3, 6)}, {0x0D, cell(3, 7)}, {0x0E, cell(4, 0)}, {0x0F, cell(4, 1)}, {0x10, cell(4, 2)}, {0x11, cell(4, 3)}, {0x12, cell(4, 4)}, {0x13, cell(4, 5)},
        {0x14, cell(4, 6)}, {0x15, cell(4, 7)}, {0x16, cell(5, 0)}, {0x17, cell(5, 1)}, {0x18, cell(5, 2)}, {0x19, cell(5, 3)}, {0x1A, cell(5, 4)}, {0x1B, cell(5, 5)},
        {0x1C, cell(5, 6)}, {0x1D, cell(5, 7)},
        {0x1E, cell(0, 1)}, {0x1F, cell(0, 2)}, {0x20, cell(0, 3)}, {0x21, cell(0, 4)}, {0x22, cell(0, 5)}, {0x23, cell(0, 6)}, {0x24, cell(0, 7)}, {0x25, cell(1, 0)},
        {0x26, cell(1, 1)}, {0x27, cell(0, 0)},
        {0x28, cell(7, 7)}, {0x29, cell(7, 2)}, {0x2A, cell(7, 5)}, {0x2B, cell(7, 3)}, {0x2C, cell(8, 0)}, {0x2D, cell(1, 2)}, {0x2E, cell(1, 3)}, {0x2F, cell(1, 5)},
        {0x30, cell(1, 6)}, {0x31, cell(1, 4)}, {0x33, cell(1, 7)}, {0x34, cell(2, 0)}, {0x35, cell(2, 1)}, {0x36, cell(2, 2)}, {0x37, cell(2, 3)}, {0x38, cell(2, 4)},
        {0x39, cell(6, 3)},                                                                       // CAPS
        {0x3A, cell(6, 5)}, {0x3B, cell(6, 6)}, {0x3C, cell(6, 7)}, {0x3D, cell(7, 0)}, {0x3E, cell(7, 1)},   // F1-F5
        {0x43, cell(6, 4)},                                                                       // F10 = CODE
        {0x44, cell(7, 6)},                                                                       // F11 = SELECT
        {0x46, cell(7, 4)},                                                                       // PrtSc = STOP
        {0x49, cell(8, 2)}, {0x4A, cell(8, 1)}, {0x4C, cell(8, 3)},                               // INS, HOME, DEL
        {0x4F, cell(8, 7)}, {0x50, cell(8, 4)}, {0x51, cell(8, 6)}, {0x52, cell(8, 5)},           // RIGHT LEFT DOWN UP
        {0x48, MSXKBD_PAUSE_CODE},
        {0x8A, cell(11, 1)}, {0x8B, cell(11, 3)}, {0x65, cell(11, 1)},                            // the JIS keys: row 11
    };
    bool known[256] = {false};
    for (const Exp &e : exp) {
        CHECK(e.usage < (int)hid.size() && hid[e.usage] == e.code);
        known[e.usage] = true;
    }
    // the rest: the other usages the table has a key for are the keypad's (the main key's cell) and the second yen/underscore keys; no usage maps to a cell
    // outside the matrix the tables use (rows 0-8 and 11) except the pause cell
    int stray = 0;
    for (size_t u = 0; u < hid.size(); u++) {
        if (hid[u] == 0xFF) continue;
        const int row = hid[u] >> 3;
        const bool okrow = (row <= 8 || row == 11 || hid[u] == MSXKBD_PAUSE_CODE);
        if (!okrow) stray++;
    }
    CHECK(stray == 0);
    // the modifiers: L CTRL, L SHIFT, L ALT = GRAPH, L GUI, R CTRL, R SHIFT, R ALT = GRAPH, R GUI
    CHECK(mod[0] == cell(6, 1) && mod[1] == cell(6, 0) && mod[2] == cell(6, 2) && mod[4] == cell(6, 1) && mod[5] == cell(6, 0) && mod[6] == cell(6, 2));
    CHECK(mod[3] == cell(11, 3) && mod[7] == cell(11, 1));
    CHECK(txt.find("caps_usage = 0xFF") != std::string::npos);        // CAPS LOCK is no toggle of the base's
    // the keypad takes the main key's cell
    CHECK(hid[0x59] == hid[0x1E] && hid[0x62] == hid[0x27] && hid[0x58] == hid[0x28]);

    // ---- K2..K5
    SvcSys sys; memset(&sys, 0, sizeof sys); sys.ms_timer = ms_timer;
    SvcIo io; memset(&io, 0, sizeof io); io.rd = io_rd; io.wr = io_wr; io.keys_read = io_keys;
    LibApi api; memset(&api, 0, sizeof api);
    api.struct_size = sizeof api; api.abi_major = U2A_ABI_MAJOR; api.sys = &sys; api.io = &io;
    LibRecord rec; memset(&rec, 0, sizeof rec);
    CHECK(msxkbd_register(&api, &rec) == 0);
    bool has_poll = false, has_mode = false, has_kana = false;
    for (int i = 0; i < rec.nops; i++) {
        has_poll = has_poll || !strcmp(rec.ops[i].name, "msxkbd.poll");
        has_mode = has_mode || !strcmp(rec.ops[i].name, "msxkbd.c64_mode");
        has_kana = has_kana || !strcmp(rec.ops[i].name, "msxkbd.kana_layout");
    }
    CHECK(has_poll && has_mode && has_kana);
    CHECK(rec.nexport_list == 1 && !strcmp(rec.export_list[0].name, "msxkbd") && rec.export_list[0].major == 1);
    for (const char *s : { "msxkbd.poll", "msxkbd.c64_mode", "msxkbd.kana_layout" }) CHECK(txt.find(s) != std::string::npos);    // desc.toml names what is registered

    // K3: by position. col 1 row 2 is A: the cell of A
    poll_once(rec, 5);
    keys_down[1 * 8 + 2] = true;
    poll_once(rec, 5);
    poll_once(rec, 5);
    CHECK(events.size() == 1 && events[0].first == cell(2, 6) && events[0].second);
    keys_down[1 * 8 + 2] = false;
    poll_once(rec, 5);
    CHECK(events.size() == 2 && events[1].first == cell(2, 6) && !events[1].second);
    // a key held at the first poll, or across a gap (the menu), is ignored until it has been released
    events.clear();
    keys_down[2 * 8 + 5] = true;                                       // F
    poll_once(rec, 200);
    poll_once(rec, 5);
    CHECK(events.empty());
    keys_down[2 * 8 + 5] = false;
    poll_once(rec, 5);
    keys_down[2 * 8 + 5] = true;
    poll_once(rec, 5);
    CHECK(events.size() == 1 && events[0].first == cell(3, 3) && events[0].second);
    keys_down[2 * 8 + 5] = false;
    poll_once(rec, 5);
    CHECK(events.size() == 2 && !events[1].second);
    // SHIFT and CRSR right: the left arrow, no SHIFT
    events.clear();
    keys_down[1 * 8 + 7] = true; keys_down[0 * 8 + 2] = true;
    poll_once(rec, 5); poll_once(rec, 5);
    CHECK(events.size() == 1 && events[0].first == cell(8, 4) && events[0].second);
    keys_down[1 * 8 + 7] = false; keys_down[0 * 8 + 2] = false;
    poll_once(rec, 5); poll_once(rec, 5);
    CHECK(events.size() == 2 && events[1].first == cell(8, 4) && !events[1].second);

    // K4: STATUS b4 (key busy) holds the next event back
    events.clear();
    regs[DRV_machine_status_ADDR - DRV_ident_ADDR] = 0x10;
    keys_down[1 * 8 + 2] = true;
    poll_once(rec, 5); poll_once(rec, 5);
    CHECK(events.empty());
    regs[DRV_machine_status_ADDR - DRV_ident_ADDR] = 0x00;
    poll_once(rec, 5);
    CHECK(events.size() == 1 && events[0].first == cell(2, 6) && events[0].second);
    keys_down[1 * 8 + 2] = false;
    poll_once(rec, 5);

    // K5: option [94:93]: byte 11 of the status word, b6:5, and the commit
    regs[DRV_status_word_w2_ADDR - DRV_ident_ADDR + 3] = 0x81;         // other bits stay
    op(rec, "msxkbd.kana_layout", 2);
    CHECK(regs[DRV_status_word_w2_ADDR - DRV_ident_ADDR + 3] == 0xC1);
    CHECK(regs[DRV_status_word_commit_ADDR - DRV_ident_ADDR] == 1);
    op(rec, "msxkbd.kana_layout", 0);
    CHECK(regs[DRV_status_word_w2_ADDR - DRV_ident_ADDR + 3] == 0x81);

    printf("%s\n", fails ? "FAIL" : "PASS");
    return fails ? 1 : 0;
}
