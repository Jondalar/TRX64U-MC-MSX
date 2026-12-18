// SPDX-License-Identifier: GPL-3.0-or-later
// The USB path of the MSX core, with the base's own code in the loop (the SDK's coreapp/src/rawkeys.cc compiled in; kbd.sh gives the include paths, which
// app/tests/ has not): the table of app/desc.toml [rawkeys] (through data.inc) and a model of the gateware's RAWKEY queue (16 deep, b0 of the read = room
// for 8 more: count <= 8, docs/specs/msx-architecture.md 9.5). Like MultiCore's cores/amiga/app/tests/test_rawkeys.cc:
//   R1 every usage of the table comes out as its code, once, and its release as code | 0x80 once; the modifiers likewise
//   R2 the menu key (SCROLL LOCK) never reaches the machine; CAPS LOCK is a key like any other (a press and a release for each of the user's)
//   R3 while the menu is open USB keys go nowhere; the keys held at the close are ignored until they have been released
//   R4 the register's room is respected: the queue never holds more than 16, whatever is pressed at once and however slowly the machine takes them
#include <stdio.h>
#include <string.h>
#include <vector>
#include "rawkeys.h"
#include "io.h"
#include "data.inc"

static int fails, checks;
#define CHECK(c) do { const bool ok_ = (c); checks++; if (!ok_) { fails++; printf("FAIL line %d: %s\n", __LINE__, #c); } } while (0)

struct QueueIo : CoreIo {
    std::vector<uint8_t> got;                 // what the machine took, in order
    int count = 0, high = 0;                  // the queue's fill and its highest value
    int room_reads = 0;
    bool machine_takes = true;                // false: the machine is frozen and the queue only fills
    uint8_t rd(uint32_t) override { room_reads++; return count <= 8; }
    void wr(uint32_t, uint8_t v) override { got.push_back(v); count++; if (count > high) high = count; }
    void drain() { if (machine_takes) count = 0; }
    void ddr_write(uint32_t, const void *, uint32_t) override {}
    void ddr_read(uint32_t, void *, uint32_t) override {}
    void rom_write(uint32_t, const void *, uint32_t) override {}
    void rom_read(uint32_t, void *, uint32_t) override {}
    void ram_write(uint32_t, const void *, uint32_t) override {}
    void ram_read(uint32_t, void *, uint32_t) override {}
    void stop(bool) override {}
    void mode_reset(bool) override {}
    uint32_t now_ms() override { return 0; }
    void delay_ms(uint32_t) override {}
    void delay_us(uint32_t) override {}
};
void hk_usb_report_filter(const uint8_t in[8], uint8_t out[8]) { memcpy(out, in, 8); }
#include "rawkeys.cc"

static QueueIo io;
static CoreCtx ctx;
static void rep(uint8_t mods, uint8_t a = 0, uint8_t b = 0, uint8_t c = 0, uint8_t d = 0, uint8_t e = 0, uint8_t f = 0)
{
    const uint8_t r[8] = { mods, 0, a, b, c, d, e, f };
    rawkeys_usb_report(r);
}
static void settle() { for (int i = 0; i < 40; i++) { rawkeys_pace(&ctx); io.drain(); } }
static std::vector<uint8_t> take() { std::vector<uint8_t> v = io.got; io.got.clear(); return v; }
static bool is(const std::vector<uint8_t> &v, std::initializer_list<uint8_t> l) { return v.size() == l.size() && std::equal(v.begin(), v.end(), l.begin()); }

int main()
{
    ctx.io = &io;
    static RawKeySpec spec;
    spec.reg_key = 0x0B2; spec.hid = (const uint8_t *)nullptr; spec.nhid = k_nhid; spec.caps_usage = 0xFF; spec.caps_code = 0; spec.held = nullptr;
    static uint8_t hid[256], mod[8];
    for (int i = 0; i < k_nhid; i++) hid[i] = k_hid[i];
    for (int i = 0; i < 8; i++) mod[i] = k_mod[i];
    spec.hid = hid; spec.mod = mod;
    rawkeys_configure(&spec);
    rawkeys_reset();

    // R1
    int n = 0;
    for (int u = 4; u < k_nhid; u++) {
        if (hid[u] == 0xFF || u == 0x47) continue;
        rep(0, (uint8_t)u); settle();
        CHECK(is(take(), { hid[u] }));
        rep(0); settle();
        CHECK(is(take(), { (uint8_t)(hid[u] | 0x80) }));
        n++;
    }
    for (int b = 0; b < 8; b++) {
        rep((uint8_t)(1 << b)); settle();
        CHECK(is(take(), { mod[b] }));
        rep(0); settle();
        CHECK(is(take(), { (uint8_t)(mod[b] | 0x80) }));
    }
    printf("R1: %d usages and 8 modifiers\n", n);
    // R2
    rep(0, 0x47); settle();
    CHECK(take().empty());
    rep(0); settle(); take();
    for (int i = 0; i < 3; i++) {
        rep(0, 0x39); settle(); CHECK(is(take(), { hid[0x39] }));
        rep(0); settle(); CHECK(is(take(), { (uint8_t)(hid[0x39] | 0x80) }));
    }
    // R3
    rep(0, 0x04); settle(); take();                                 // A is down
    rawkeys_menu(&ctx, true); io.drain();
    CHECK(is(take(), { (uint8_t)(hid[0x04] | 0x80) }));              // the menu releases it
    rep(0, 0x05); rep(0, 0x06); rep(0);                              // keys while the menu is open: the poll does not run, the reports are dropped at the close
    CHECK(take().empty());
    rep(0, 0x07);                                                    // D is held across the close
    rawkeys_menu(&ctx, false); settle();
    CHECK(take().empty());
    rep(0); settle(); CHECK(take().empty());                         // its release is nobody's
    rep(0, 0x07); settle(); CHECK(is(take(), { hid[0x07] }));        // pressed again after: the machine's
    rep(0); settle(); take();
    // R4: six keys and eight modifiers at once, the machine frozen: the queue stops at 16
    io.high = 0; io.machine_takes = false;
    rep(0xFF, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09); settle();
    rep(0); settle();
    CHECK(io.high <= 16);
    CHECK(io.high >= 9);                                             // the bench does fill it
    io.machine_takes = true; settle();
    const std::vector<uint8_t> all = take();
    int down = 0, up = 0;
    for (uint8_t v : all) (v & 0x80 ? up : down)++;
    CHECK(down == up && down >= 9);                                  // nothing lost: every press has its release
    printf("R4: queue high water %d, %d events\n", io.high, (int)all.size());
    printf("%s: %d checks, %d failed\n", fails ? "FAIL" : "PASS", checks, fails);
    return fails ? 1 : 0;
}
