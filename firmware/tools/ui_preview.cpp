// Renders the T-Embed's EmbedLink screens on a PC, from the firmware's own drawing code:
//   g++ -O2 -std=c++17 -o /tmp/ui_preview firmware/tools/ui_preview.cpp && /tmp/ui_preview <folder>   (writes .ppm files)
#include "../bruce/src/modules/iphone/el_canvas.h"
#include <stdlib.h>
#include <string>
using namespace ELC;
static uint16_t a[W * H], b[W * H];
static const char *MAIN[] = {"WiFi", "BLE", "RF", "NRF24", "LoRa", "FM", "IR", "Ethernet", "GPS", "RFID", "Files", "JS Interpreter", "Clock", "Others", "Wire Tools", "Pixie", "iPhone", "Config"};
static const char *RFM[] = {"Scan/copy", "Record RAW", "Custom SubGhz", "Spectrum", "Jammer Intermittent and a very long name", "Chat", "Config", "Main Menu"};
static void mainItem(void *, int i, Item &o) { o.label = MAIN[i], o.color = i == 16 ? 0x5E5F : 0; }
static void rfItem(void *, int i, Item &o) { o.label = RFM[i], o.current = i == 3, o.enabled = i != 1, o.color = i == 5 ? 0x5E5F : 0; }
static void save(const std::string &f) {
    FILE *o = fopen(f.c_str(), "wb");
    fprintf(o, "P6 %d %d 255\n", W, H);
    for (int i = 0; i < W * H; i++) {
        uint8_t c[3] = {(uint8_t)((a[i] >> 11) * 255 / 31), (uint8_t)(((a[i] >> 5) & 63) * 255 / 63), (uint8_t)((a[i] & 31) * 255 / 31)};
        fwrite(c, 1, 3, o);
    }
    fclose(o);
}
int main(int argc, char **argv) {
    std::string d = argc > 1 ? argv[1] : ".";
    Canvas c;
    c.px = a, c.bg = b;
    c.p = {0x18A6, 0x292B, 0xFBC3, 0xFF59, 0x7797, 0xFC55, 0x9C99, 0x1064, 0x398A, 0x4A0E, 0x5E5F};
    c.makeBackground();
    Status s;
    s.title = "Bruce", s.clock = "14:32", s.battery = 87, s.phone = true, s.wifi = true;
    auto top = [&](const char *t) { s.title = t, c.status(s); };
    c.background(); top("Bruce"); c.tiles(mainItem, 0, 18, 2, 0); save(d + "/1_tile.ppm");
    c.background(); top("Bruce"); c.tiles(mainItem, 0, 18, 16, 0); save(d + "/2_tile_iphone.ppm");
    c.background(); top("Bruce"); c.list(mainItem, 0, 18, 7, 29, 5 * 29, 7 * 29, true, 0); save(d + "/3_mainlist.ppm");
    s.charging = true, s.wifi = false;
    c.background(); top("RF"); c.list(rfItem, 0, 8, 2, 24, 0, 48, false, 0); save(d + "/4_list.ppm");
    c.background(); top("RF"); c.list(rfItem, 0, 8, 4, 24, 48, 96, false, 30); save(d + "/5_long.ppm");
    c.splash(420, "v0.16.0"); save(d + "/6_boot_a.ppm");
    c.splash(1000, "v0.16.0"); save(d + "/7_boot_b.ppm");
    int t;
    c.background(); top("RFID"); c.message("CC1101 not found", 0xF9C6, -1, t); save(d + "/8_error.ppm");
    c.background(); top("Update"); c.message("Installing firmware", c.p.ember, 640, t); save(d + "/9_progress.ppm");
}
