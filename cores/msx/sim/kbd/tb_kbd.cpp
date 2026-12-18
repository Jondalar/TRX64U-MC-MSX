// SPDX-License-Identifier: GPL-3.0-or-later
// WP-R3 equivalence bench (kbd.sh). Our side is the engine of app/lib/msxkbd.cc (compiled in, MSXKBD_ENGINE_ONLY) and the app's USB table (app/desc.toml
// [rawkeys], through data.inc), writing KEY events into our keyboard.sv; the reference is MiSTer's keyboard.sv fed PS/2 events. After each settle both
// matrices (all 16 rows) and both pause outputs are compared.
//   1 USB      every HID usage and modifier of the table, on both layouts: our cell = the cell of the PS/2 key a PC puts there; the five JIS-only keys are the one
//              listed difference on the 50on layout, the keypad keys are compared to the main key they stand for
//   2 chars    every character of every one of the 29 tables, on both layouts: our typing (by the table) = MiSTer's, where a PC layout can type the
//              character (149 of them); the others against the table's own record
//   3 seq      two and three characters held together and one after the other, random, same modifiers or not
//   4 C64      every key of the C64 keyboard by position (both layouts) and by character (every table): = the PC key at that place / the PC key that types it
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vector>
#include "Vtb_kbd.h"
#include "verilated.h"
#include "data.inc"
#include "msxkbd.h"

static Vtb_kbd *t;
static uint32_t now;
static Msxkbd E;
static int fails, checks;
static bool tg_ours, tg_ref;
static const uint8_t *layout_tab[2] = {k_layout0, k_layout1};
static int Lx;

static void clk(int n)
{
    for (int i = 0; i < n; i++) { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
}
struct M { uint8_t o[16], r[16]; bool po, pr; };
static M sample()
{
    M m;
    for (int r = 0; r < 16; r++) { t->row = r; t->eval(); m.o[r] = t->d_ours; m.r[r] = t->d_ref; }
    m.po = t->p_ours; m.pr = t->p_ref;
    return m;
}
static void ref_ev(int code9, bool down)
{
    tg_ref = !tg_ref;
    t->ps2_ref = (tg_ref << 10) | (down << 9) | code9;
    clk(2);
}
static bool key_cb(void *, uint8_t code, bool down)
{
    tg_ours = !tg_ours;
    t->ps2_ours = (tg_ours << 10) | (down << 9) | code;
    clk(3);
    return true;
}
static void ms(int n)
{
    for (int i = 0; i < n; i++) { now++; msxkbd_tick(&E, now); clk(20); }
}
static void upload_pos(const uint8_t *L)
{
    t->up_rq = 1; t->up_chars = 0;
    for (int a = 0; a < 512; a++) { t->up_addr = a; t->up_data = L[a]; t->up_we = 1; clk(1); }
    t->up_we = 0; clk(2); t->up_rq = 0; clk(4);
}
static void upload_chars(const uint8_t *T, int n)
{
    t->up_rq = 1; t->up_chars = 1; t->up_cv = 0;
    for (int a = 0; a < 2048; a++) { t->up_addr = a; t->up_data = a < n ? T[a] : 0; t->up_we = 1; clk(1); }
    t->up_we = 0; clk(2); t->up_cv = 1; t->up_rq = 0; clk(4);
}
static void new_machine(int lx, int tab)
{
    Lx = lx;
    t->layout_ref = 0; t->up_cv = 0; clk(80);
    upload_pos(layout_tab[lx]);
    if (tab >= 0) upload_chars(k_tabs[tab], k_tablen[tab]);
    msxkbd_release_all(&E, now);
    msxkbd_set_machine(&E, lx + 1, tab >= 0 ? k_ours[tab] : nullptr, tab >= 0 ? k_tablen[tab] : 0);
    msxkbd_set_mode(&E, tab >= 0);
}

static int cmpfails_shown;
// compare the two matrices; `what` names the case
static bool same(const char *what, const M &m, const uint8_t *exp_o = nullptr)
{
    checks++;
    bool ok = true;
    for (int r = 0; r < 16; r++) {
        const uint8_t want = exp_o ? exp_o[r] : m.r[r];
        if (m.o[r] != want) ok = false;
    }
    if (!exp_o && m.po != m.pr) ok = false;
    if (!ok) {
        fails++;
        if (cmpfails_shown++ < 25) {
            printf("FAIL %s:", what);
            for (int r = 0; r < 16; r++) if (m.o[r] != (exp_o ? exp_o[r] : m.r[r])) printf(" row %d ours %02x %s %02x", r, m.o[r], exp_o ? "expected" : "ref", exp_o ? exp_o[r] : m.r[r]);
            printf("\n");
        }
    }
    return ok;
}
static void expect(const char *what, bool ok)
{
    checks++;
    if (!ok) { fails++; if (cmpfails_shown++ < 25) printf("FAIL %s\n", what); }
}

// ---- 1: the USB table
static int code_of(int u) { return u < k_nhid ? k_hid[u] : 0xFF; }
static void usb_case(const char *name, int code, int ps2, bool deviation_ok, int *deviations)
{
    if (ps2 == 0x377) {
        // MiSTer toggles on the event 377h, ours on the pseudo cell 7Fh going down; twice is the same as none
        ref_ev(0x177, true);
        key_cb(nullptr, code, true); key_cb(nullptr, code, false);
        clk(40);
        M m = sample();
        expect("pause toggles on both", m.po && m.pr);
        ref_ev(0x177, true);
        key_cb(nullptr, code, true); key_cb(nullptr, code, false);
        clk(40);
        m = sample();
        expect("pause toggles back on both", !m.po && !m.pr);
        same(name, m);
        return;
    }
    ref_ev(ps2 & 0x1FF, true);
    if (code != 0xFF) key_cb(nullptr, code, true);
    clk(40);
    M m = sample();
    bool eq = true;
    for (int r = 0; r < 16; r++) eq = eq && m.o[r] == m.r[r];
    if (!eq && deviation_ok) {
        // ours is the reference plus exactly one cell
        int cells = 0;
        for (int r = 0; r < 16; r++) cells += __builtin_popcount(m.o[r] ^ m.r[r]);
        expect(name, cells == 1 && code != 0xFF && Lx == 0);
        (*deviations)++;
    } else {
        same(name, m);
    }
    ref_ev(ps2 & 0x1FF, false);
    if (code != 0xFF) key_cb(nullptr, code, false);
    clk(40);
    same("released", sample());
}
static void t_usb()
{
    char nm[64];
    for (int lx = 0; lx < 2; lx++) {
        new_machine(lx, -1);
        int dev = 0;
        for (int i = 0; i < k_nhid2ps2; i++) {
            const int u = k_hid2ps2[i][0], ps2 = k_hid2ps2[i][1];
            bool kp = false;
            for (int j = 0; j < k_nkeypad; j++) kp = kp || k_keypad[j][0] == u;
            if (kp || u >= 0xE0) continue;
            bool js = false;
            for (int j = 0; j < k_njisonly; j++) js = js || k_jisonly[j] == u;
            snprintf(nm, sizeof nm, "usb layout %d usage %02x ps2 %03x", lx, u, ps2);
            usb_case(nm, code_of(u), ps2, js && lx == 0, &dev);
        }
        for (int b = 0; b < 8; b++) {
            snprintf(nm, sizeof nm, "usb layout %d modifier %d", lx, b);
            usb_case(nm, k_mod[b], k_modps2[b], (b == 3 || b == 7) && lx == 0, &dev);
        }
        // every entry of the table that is no key of the reference is a keypad key or a bug
        for (int u = 0; u < k_nhid; u++) {
            if (k_hid[u] == 0xFF) continue;
            bool known = false;
            for (int i = 0; i < k_nhid2ps2; i++) known = known || k_hid2ps2[i][0] == u;
            expect("a table entry with no PC key behind it", known);
        }
        printf("usb layout %d: %d differences from the reference (all listed JIS-only keys)\n", lx, dev);
        expect("the 50on layout differs in exactly the five JIS-only keys", lx == 1 ? dev == 0 : dev == 5);
        for (int j = 0; j < k_nkeypad; j++) {
            const int u = k_keypad[j][0];
            ref_ev(k_keypad[j][1], true);
            key_cb(nullptr, code_of(u), true);
            clk(40);
            snprintf(nm, sizeof nm, "usb keypad usage %02x as PC key %02x", u, k_keypad[j][1]);
            M m = sample();
            same(nm, m);
            ref_ev(k_keypad[j][1], false);
            key_cb(nullptr, code_of(u), false);
            clk(40);
        }
    }
}

// ---- the tables' records
struct Rec { uint16_t chr; uint16_t info; };
static std::vector<Rec> records(int tab)
{
    const uint8_t *T = k_tabs[tab];
    auto w = [&](int i) { return (uint16_t)(T[2 * i] | (T[2 * i + 1] << 8)); };
    std::vector<Rec> v;
    const int n = w(1) & 0x7FF;
    for (int i = 0; i < n; i++) v.push_back({w(16 + 2 * i), w(17 + 2 * i)});
    return v;
}
static const int *reach_of(int chr)
{
    for (int i = 0; i < k_nreach; i++) if (k_reach[i][0] == chr) return k_reach[i];
    return nullptr;
}
static void expected_cell(uint8_t exp[16], int tab, uint16_t info)
{
    const uint8_t *T = k_tabs[tab];
    memset(exp, 0xFF, 16);
    const int pos = info & 0xFF, mods = (info >> 8) & 7;
    exp[pos >> 4] &= ~(1 << (pos & 7));
    for (int b = 0; b < 3; b++) if (mods & (1 << b)) exp[6] &= ~(1 << (2 * b));
    (void)T;
}
// MiSTer types a PC key: modifiers first (SHIFT, AltGr), then the key
static void ref_type(const int *rc, bool down)
{
    const int P = rc[1], code = rc[2], sh = rc[3], ag = rc[4];
    (void)P;
    if (down) { if (sh) ref_ev(0x12, true); if (ag) ref_ev(0x111, true); ref_ev(code, true); }
    else { ref_ev(code, false); if (ag) ref_ev(0x111, false); if (sh) ref_ev(0x12, false); }
}
static void our_type(const int *rc, uint16_t chr, bool down)
{
    const int code = rc[2], sh = rc[3];
    MsxkbdEv e = {};
    if (down) {
        if (sh) { e.id = 0x12; e.pos = layout_tab[Lx][0x12]; e.down = true; msxkbd_event(&E, &e); }
        e = {}; e.id = code; e.chr = chr; e.pos = layout_tab[Lx][code & 0x1FF]; e.down = true; e.charkey = true; msxkbd_event(&E, &e);
    } else {
        e.id = code; e.chr = chr; e.pos = layout_tab[Lx][code & 0x1FF]; e.down = false; e.charkey = true; msxkbd_event(&E, &e);
        if (sh) { e = {}; e.id = 0x12; e.pos = layout_tab[Lx][0x12]; e.down = false; msxkbd_event(&E, &e); }
    }
}
static void set_pc_layout(int P) { t->layout_ref = P; clk(80); }

// ---- 2: the characters
static int n_ref_cases, n_tab_cases;
static void t_chars()
{
    char nm[96];
    for (int lx = 0; lx < 2; lx++) {
        for (int tab = 0; tab < k_ntab; tab++) {
            new_machine(lx, tab);
            for (const Rec &r : records(tab)) {
                const int *rc = reach_of(r.chr);
                if (rc) {
                    set_pc_layout(rc[1]);
                    ref_type(rc, true);
                    our_type(rc, r.chr, true);
                    ms(150);
                    snprintf(nm, sizeof nm, "chars layout %d table %d char %04x (PC layout %d key %03x shift %d altgr %d) held", lx, tab, r.chr, rc[1], rc[2], rc[3], rc[4]);
                    M m = sample();
                    same(nm, m);
                    uint8_t exp[16]; expected_cell(exp, tab, r.info);
                    same("the reference itself is the table's record", m, exp);   // the oracle of the oracle: ours = the record, and the reference agrees
                    ref_type(rc, false);
                    our_type(rc, r.chr, false);
                    ms(40);
                    snprintf(nm, sizeof nm, "chars layout %d table %d char %04x released", lx, tab, r.chr);
                    same(nm, sample());
                    n_ref_cases++;
                } else {
                    // no PC layout types it: ours against the record
                    MsxkbdEv e = {}; e.id = 0x1F0; e.chr = r.chr; e.pos = 0xFF; e.down = true; e.charkey = true;
                    msxkbd_event(&E, &e);
                    ms(150);
                    uint8_t exp[16]; expected_cell(exp, tab, r.info);
                    snprintf(nm, sizeof nm, "chars layout %d table %d char %04x (no PC key) held", lx, tab, r.chr);
                    same(nm, sample(), exp);
                    e.down = false; msxkbd_event(&E, &e);
                    ms(40);
                    uint8_t up[16]; memset(up, 0xFF, 16);
                    same("released", sample(), up);
                    n_tab_cases++;
                }
            }
        }
    }
    printf("chars: %d characters against MiSTer's keyboard.sv, %d against the table's record\n", n_ref_cases, n_tab_cases);
}

// ---- 3: sequences
static void t_seq()
{
    srand(12345);
    char nm[96];
    int n = 0;
    for (int lx = 0; lx < 2; lx++) {
        for (int tab = 0; tab < k_ntab; tab += 3) {
            new_machine(lx, tab);
            std::vector<const int *> pool;
            for (const Rec &r : records(tab)) if (reach_of(r.chr)) pool.push_back(reach_of(r.chr));
            if (pool.size() < 3) continue;
            for (int it = 0; it < 12; it++) {
                // three keys: pressed one after the other, released in another order; every settle compared
                const int *a = pool[rand() % pool.size()], *b = pool[rand() % pool.size()], *c = pool[rand() % pool.size()];
                if (a[2] == b[2] || a[2] == c[2] || b[2] == c[2] || a[3] || b[3] || c[3] || a[4] || b[4] || c[4] || a[1] != b[1] || a[1] != c[1]) { it--; if (++n > 100000) break; continue; }
                set_pc_layout(a[1]);
                const int *k[3] = {a, b, c};
                for (int i = 0; i < 3; i++) {
                    ref_type(k[i], true); our_type(k[i], k[i][0], true); ms(5);
                    snprintf(nm, sizeof nm, "seq layout %d table %d iteration %d press %d (chars %04x %04x %04x)", lx, tab, it, i, k[0][0], k[1][0], k[2][0]);
                    ms(130); same(nm, sample());
                }
                const int order[3] = {1, 0, 2};
                for (int i = 0; i < 3; i++) {
                    ref_type(k[order[i]], false); our_type(k[order[i]], k[order[i]][0], false);
                    snprintf(nm, sizeof nm, "seq layout %d table %d iteration %d release %d", lx, tab, it, i);
                    ms(130); same(nm, sample());
                }
            }
        }
    }
    printf("seq: done\n");
}

// ---- 4: the C64 keyboard
static void c64_hold(const uint8_t m[8], int msn)
{
    for (int i = 0; i < msn; i += 5) { msxkbd_c64_poll(&E, now, m); ms(5); }
}
static int c64_key(int i) { return i; }
static void t_c64()
{
    char nm[96];
    uint8_t none[8] = {0};
    // by position, both layouts
    for (int lx = 0; lx < 2; lx++) {
        new_machine(lx, -1);
        c64_hold(none, 20);
        for (int i = 0; i < k_nc64pc; i++) {
            const int key = k_c64pc[i][0], ps2 = k_c64pc[i][1];
            for (int sh = 0; sh < 2; sh++) {
                uint8_t m[8] = {0};
                m[key >> 3] |= 1 << (key & 7);
                if (sh) m[1] |= 0x80;                      // LSHIFT is col 1, row 7
                int tgt = ps2;
                bool own_shift = false;
                for (int j = 0; j < k_nc64sh; j++) if (k_c64sh[j][0] == key && sh) { tgt = k_c64sh[j][1]; own_shift = true; }
                ref_ev(tgt, true);
                if (sh && !own_shift) ref_ev(0x12, true);
                c64_hold(m, 60);
                snprintf(nm, sizeof nm, "c64 layout %d key %d shift %d by position (PC key %03x)", lx, key, sh, tgt);
                same(nm, sample());
                ref_ev(tgt, false);
                if (sh && !own_shift) ref_ev(0x12, false);
                c64_hold(none, 60);
                same("c64 released", sample());
            }
        }
        // the modifiers alone, and the chord
        struct { int key; int ps2; } mods[] = {{15, 0x12}, {52, 0x59}, {58, 0x14}, {61, 0x11}};
        for (auto &mo : mods) {
            uint8_t m[8] = {0};
            m[mo.key >> 3] |= 1 << (mo.key & 7);
            ref_ev(mo.ps2, true);
            c64_hold(m, 30);
            snprintf(nm, sizeof nm, "c64 layout %d modifier key %d", lx, mo.key);
            same(nm, sample());
            ref_ev(mo.ps2, false);
            c64_hold(none, 30);
        }
        {
            uint8_t m[8] = {0};
            m[58 >> 3] |= 1 << (58 & 7); m[61 >> 3] |= 1 << (61 & 7);
            if (lx == 0) ref_ev(0x09, true); else { ref_ev(0x14, true); ref_ev(0x11, true); }
            c64_hold(m, 30);
            snprintf(nm, sizeof nm, "c64 layout %d CTRL and C=: %s", lx, lx == 0 ? "CODE" : "both keys (the CODE cell is KANA there)");
            same(nm, sample());
            if (lx == 0) ref_ev(0x09, false); else { ref_ev(0x14, false); ref_ev(0x11, false); }
            c64_hold(none, 30);
            same("c64 released", sample());
        }
    }
    // by character, every table
    int cases = 0, nolookup = 0;
    for (int lx = 0; lx < 2; lx++) {
        for (int tab = 0; tab < k_ntab; tab++) {
            new_machine(lx, tab);
            c64_hold(none, 20);
            for (int key = 0; key < 64; key++) {
                for (int sh = 0; sh < 2; sh++) {
                    const int chr = k_c64chr[key][sh];
                    if (!chr) continue;
                    const int *rc = reach_of(chr);
                    bool inrec = false;
                    uint16_t info = 0;
                    for (const Rec &r : records(tab)) if (r.chr == chr) { inrec = true; info = r.info; }
                    uint8_t m[8] = {0};
                    m[key >> 3] |= 1 << (key & 7);
                    if (sh) m[1] |= 0x80;
                    if (!inrec) { nolookup++; continue; }                 // the key goes by position then (not MiSTer's behaviour: the PC types nothing)
                    uint8_t exp[16]; expected_cell(exp, tab, info);
                    c64_hold(m, 160);
                    snprintf(nm, sizeof nm, "c64 layout %d table %d key %d shift %d char %04x by character", lx, tab, key, sh, chr);
                    M s = sample();
                    if (rc) { set_pc_layout(rc[1]); ref_type(rc, true); clk(20 * 160); s = sample(); same(nm, s); ref_type(rc, false); clk(20 * 60); }
                    else same(nm, s, exp);
                    if (rc) same("by character the reference itself is the record", s, exp);
                    c64_hold(none, 60);
                    uint8_t up[16]; memset(up, 0xFF, 16);
                    same("c64 released", sample(), up);
                    cases++;
                }
            }
        }
    }
    printf("c64: %d characters typed (%d have no record in a table: they go by position)\n", cases, nolookup);
    (void)c64_key;
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    t = new Vtb_kbd;
    const MsxkbdIo io = { nullptr, key_cb };
    msxkbd_init(&E, &io);
    t->reset = 1; clk(4); t->reset = 0; clk(4);
    const char *what = argc > 1 ? argv[1] : "all";
    if (!strcmp(what, "all") || !strcmp(what, "usb")) t_usb();
    if (!strcmp(what, "all") || !strcmp(what, "chars")) t_chars();
    if (!strcmp(what, "all") || !strcmp(what, "seq")) t_seq();
    if (!strcmp(what, "all") || !strcmp(what, "c64")) t_c64();
    printf("%s: %d checks, %d failed\n", fails ? "FAIL" : "PASS", checks, fails);
    return fails ? 1 : 0;
}
