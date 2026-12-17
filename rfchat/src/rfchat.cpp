// RF Chat for Bruce: see rfchat.h and rfchat/README.md.
//
// Radio: CC1101 packet mode, GFSK 9.6 kbps, 16-bit sync word 0xC72A, variable length (≤ 61), hardware CRC.
// Packet: magic(1) type(1) src(2) boot(4) msg(2) frag(1) | body (AES-128-CTR) | tag(4, HMAC-SHA256)
//   type 1 DATA: body = slice of "name\x1Ftext" (≤ 46 bytes), frag = index << 4 | count
//   type 2 ACK : header msg/frag = the acknowledged ones, body = their src(2) + boot(4)
//   type 3 PING: body = name (presence, every ~20 s while the chat is open)
// Keys: PBKDF2-HMAC-SHA256(passphrase, "BruceRFChat/v1", 4096) -> 16 B AES key + 16 B HMAC key.
// Reliability: stop-and-wait per fragment; resend with backoff (0.25 s .. 4 s) for ~30 s; the receiver acks
// every copy and drops duplicates, so each message shows up once and the sender knows it arrived.
//
// The CC1101 shares the SPI bus with the display, so everything (radio, drawing, input) runs on the UI thread.
#include "rfchat.h"
#include "core/display.h"
#include "core/mykeyboard.h"
#include "core/utils.h"
#include "modules/others/audio.h"
#include "modules/rf/rf_utils.h"
#include <ArduinoJson.h>
#include <ELECHOUSE_CC1101_SRC_DRV.h>
#include <LittleFS.h>
#include <deque>
#include <globals.h>
#include <mbedtls/aes.h>
#include <mbedtls/md.h>
#include <mbedtls/pkcs5.h>
#include <vector>

void __attribute__((weak)) rfChatOnEvent(const RfChatEvent &) {}

namespace {

const char *CFG_PATH = "/rfchat.json";
const uint8_t MAGIC = 0xC7, T_DATA = 1, T_ACK = 2, T_PING = 3;
const size_t HDR = 11, TAG = 4, MAXPKT = 61, MAXBODY = MAXPKT - HDR - TAG; // 46
const size_t MAX_TEXT = 160;
const int MAX_TRIES = 12;
const uint32_t PEER_TTL = 90000;
const float FREQS[] = {433.92f, 433.42f, 434.42f, 315.0f, 868.35f, 915.0f};

struct Cfg {
    String name = "Bruce";
    String key = "";
    float freq = 433.92f;
    uint16_t src = 0;
} cfg;

SemaphoreHandle_t s_mx = nullptr;
volatile bool s_open = false;
std::deque<std::pair<uint32_t, String>> s_inbox; // from other modules (iPhone), protected by s_mx
uint32_t s_nextId = 1;

uint8_t encKey[16], macKey[16];
uint32_t bootNonce = 0;

struct Line {
    String who, text;
    uint32_t id; // own messages: id, else 0
    uint8_t state; // 0 = received, 1 = sending, 2 = delivered, 3 = failed, 4 = system
};
std::vector<Line> lines;

struct Out {
    uint32_t id;
    uint16_t msg;
    std::vector<String> frags; // raw plaintext slices
    size_t idx = 0;
    int tries = 0;
    uint32_t nextAt = 0;
};
std::deque<Out> outbox;
uint16_t msgCounter = 0, pingCounter = 0;

struct Partial {
    uint16_t src;
    uint32_t boot;
    uint16_t msg;
    uint8_t count;
    String parts[15];
    uint16_t have = 0;
    uint32_t at;
};
std::vector<Partial> partials;
std::deque<uint64_t> delivered; // src|boot|msg of messages already shown

struct Peer {
    uint16_t src;
    String name;
    int rssi;
    uint32_t seen;
};
std::vector<Peer> peers;

bool dirty = true;
int scrollBack = 0;

void lock() {
    if (!s_mx) s_mx = xSemaphoreCreateMutex();
    xSemaphoreTake(s_mx, portMAX_DELAY);
}
void unlock() { xSemaphoreGive(s_mx); }

// ------------------------------------------------------------------ settings
void loadCfg() {
    File f = LittleFS.open(CFG_PATH, "r");
    if (f) {
        JsonDocument d;
        if (!deserializeJson(d, f)) {
            cfg.name = d["name"] | cfg.name;
            cfg.key = d["key"] | "";
            cfg.freq = d["freq"] | 433.92f;
            cfg.src = d["src"] | 0;
        }
        f.close();
    }
    if (!cfg.src) cfg.src = (uint16_t)(esp_random() | 1);
}
void saveCfg() {
    JsonDocument d;
    d["name"] = cfg.name;
    d["key"] = cfg.key; // stored on the device's own flash, like Wi-Fi passwords
    d["freq"] = cfg.freq;
    d["src"] = cfg.src;
    File f = LittleFS.open(CFG_PATH, "w");
    if (f) {
        serializeJson(d, f);
        f.close();
    }
}

// ------------------------------------------------------------------ crypto
void deriveKeys() {
    uint8_t out[32];
    const char *salt = "BruceRFChat/v1";
    mbedtls_pkcs5_pbkdf2_hmac_ext(MBEDTLS_MD_SHA256, (const unsigned char *)cfg.key.c_str(), cfg.key.length(),
                                  (const unsigned char *)salt, strlen(salt), 4096, sizeof(out), out);
    memcpy(encKey, out, 16);
    memcpy(macKey, out + 16, 16);
}
void ctr(const uint8_t *hdr, uint8_t *data, size_t n) {
    uint8_t nonce[16] = {0}, stream[16];
    memcpy(nonce, hdr + 1, HDR - 1); // type, src, boot, msg, frag: unique per packet and key
    size_t off = 0;
    mbedtls_aes_context a;
    mbedtls_aes_init(&a);
    mbedtls_aes_setkey_enc(&a, encKey, 128);
    mbedtls_aes_crypt_ctr(&a, n, &off, nonce, stream, data, data);
    mbedtls_aes_free(&a);
}
void tag(const uint8_t *p, size_t n, uint8_t out[TAG]) {
    uint8_t full[32];
    mbedtls_md_hmac(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), macKey, 16, p, n, full);
    memcpy(out, full, TAG);
}

// ------------------------------------------------------------------ radio
void radioRx() {
    ioExpander.turnPinOnOff(IO_EXP_CC_TX, LOW);
    ioExpander.turnPinOnOff(IO_EXP_CC_RX, HIGH);
    ELECHOUSE_cc1101.SetRx();
}

bool radioStart() {
    if (!initRfModule("", cfg.freq)) return false;
    ELECHOUSE_cc1101.setCCMode(1);         // packet mode registers
    ELECHOUSE_cc1101.setModulation(1);     // GFSK
    ELECHOUSE_cc1101.setDeviation(20.63);
    ELECHOUSE_cc1101.setDRate(9.6);
    ELECHOUSE_cc1101.setRxBW(101.56);      // room for two crystals' drift
    ELECHOUSE_cc1101.setSyncMode(2);       // 16/16 sync bits
    ELECHOUSE_cc1101.setSyncWord(0xC7, 0x2A);
    ELECHOUSE_cc1101.setPktFormat(0);      // FIFOs
    ELECHOUSE_cc1101.setLengthConfig(1);   // variable length
    ELECHOUSE_cc1101.setPacketLength(MAXPKT);
    ELECHOUSE_cc1101.setCrc(1);
    ELECHOUSE_cc1101.setWhiteData(1);
    ELECHOUSE_cc1101.setManchester(0);
    ELECHOUSE_cc1101.setAdrChk(0);
    ELECHOUSE_cc1101.setPA(10);
    setMHZ(cfg.freq); // Bruce's wrapper also sets the T-Embed antenna switch for the band
    radioRx();
    return true;
}

void radioTx(const uint8_t *p, uint8_t n) {
    ELECHOUSE_cc1101.setSidle();
    ioExpander.turnPinOnOff(IO_EXP_CC_RX, LOW);
    ioExpander.turnPinOnOff(IO_EXP_CC_TX, HIGH);
    // preamble 4 + sync 2 + length 1 + n + crc 2 bytes at 9.6 kbps, plus margin
    int ms = (int)((n + 9) * 8 * 1000 / 9600) + 6;
    ELECHOUSE_cc1101.SendData((byte *)p, n, ms);
    radioRx();
}

// Listen before talk: wait (≤ 120 ms) for a quiet channel.
void waitClear() {
    uint32_t t0 = millis();
    while (millis() - t0 < 120 && ELECHOUSE_cc1101.getRssi() > -75) delay(4 + (esp_random() & 7));
}

void sendPacket(uint8_t type, uint16_t msg, uint8_t frag, const uint8_t *body, size_t blen) {
    uint8_t p[MAXPKT];
    p[0] = MAGIC;
    p[1] = type;
    p[2] = cfg.src >> 8;
    p[3] = cfg.src & 0xFF;
    p[4] = bootNonce >> 24;
    p[5] = bootNonce >> 16;
    p[6] = bootNonce >> 8;
    p[7] = bootNonce;
    p[8] = msg >> 8;
    p[9] = msg & 0xFF;
    p[10] = frag;
    memcpy(p + HDR, body, blen);
    ctr(p, p + HDR, blen);
    tag(p, HDR + blen, p + HDR + blen);
    waitClear();
    radioTx(p, HDR + blen + TAG);
}

// ------------------------------------------------------------------ chat state
void addLine(const String &who, const String &text, uint32_t id, uint8_t state) {
    lines.push_back({who, text, id, state});
    if (lines.size() > 60) lines.erase(lines.begin());
    scrollBack = 0;
    dirty = true;
}
void setState(uint32_t id, uint8_t st) {
    for (auto &l : lines)
        if (l.id == id) l.state = st;
    dirty = true;
}

void notePeer(uint16_t src, const String &name, int rssi) {
    for (auto &p : peers)
        if (p.src == src) {
            bool back = millis() - p.seen > PEER_TTL;
            if (name.length()) p.name = name;
            p.rssi = rssi;
            p.seen = millis();
            if (back) rfChatOnEvent({"peer", 0, p.name, "", rssi});
            dirty = true;
            return;
        }
    peers.push_back({src, name.length() ? name : String("?"), rssi, millis()});
    rfChatOnEvent({"peer", 0, peers.back().name, "", rssi});
    dirty = true;
}

void queueText(uint32_t id, String text) {
    text.trim();
    if (!text.length()) return;
    if (text.length() > MAX_TEXT) text = text.substring(0, MAX_TEXT);
    String plain = cfg.name + "\x1F" + text;
    Out o;
    o.id = id;
    o.msg = ++msgCounter;
    for (size_t i = 0; i < plain.length(); i += MAXBODY) o.frags.push_back(plain.substring(i, i + MAXBODY));
    if (o.frags.size() > 15) o.frags.resize(15);
    outbox.push_back(o);
    addLine(cfg.name, text, id, 1);
    rfChatOnEvent({"tx", id, cfg.name, text, 0});
}

void pumpOutbox() {
    if (outbox.empty()) return;
    Out &o = outbox.front();
    if (millis() < o.nextAt) return;
    if (o.tries >= MAX_TRIES) {
        setState(o.id, 3);
        rfChatOnEvent({"fail", o.id, cfg.name, "", 0});
        outbox.pop_front();
        return;
    }
    const String &f = o.frags[o.idx];
    sendPacket(T_DATA, o.msg, (uint8_t)((o.idx << 4) | o.frags.size()), (const uint8_t *)f.c_str(), f.length());
    uint32_t backoff = min<uint32_t>(4000, 250u << min(o.tries, 4));
    o.nextAt = millis() + backoff + (esp_random() % 200);
    o.tries++;
}

void onAck(uint16_t msg, uint8_t frag, const uint8_t *body, size_t n) {
    if (n < 6 || outbox.empty()) return;
    uint16_t to = (body[0] << 8) | body[1];
    uint32_t boot = ((uint32_t)body[2] << 24) | ((uint32_t)body[3] << 16) | ((uint32_t)body[4] << 8) | body[5];
    if (to != cfg.src || boot != bootNonce) return;
    Out &o = outbox.front();
    if (o.msg != msg || (frag >> 4) != o.idx) return;
    o.idx++;
    o.tries = 0;
    o.nextAt = 0;
    if (o.idx >= o.frags.size()) {
        setState(o.id, 2);
        rfChatOnEvent({"ok", o.id, cfg.name, "", 0});
        outbox.pop_front();
    }
}

void onData(uint16_t src, uint32_t boot, uint16_t msg, uint8_t frag, const uint8_t *body, size_t n, int rssi) {
    uint8_t ack[6] = {(uint8_t)(src >> 8), (uint8_t)src, (uint8_t)(boot >> 24), (uint8_t)(boot >> 16),
                      (uint8_t)(boot >> 8), (uint8_t)boot};
    sendPacket(T_ACK, msg, frag, ack, sizeof(ack)); // every copy, so a lost ack gets another chance
    uint64_t key = ((uint64_t)src << 48) | ((uint64_t)boot << 16) | msg;
    for (auto k : delivered)
        if (k == key) return;
    uint8_t idx = frag >> 4, count = frag & 15;
    if (!count || idx >= count) return;
    Partial *p = nullptr;
    for (auto &q : partials)
        if (q.src == src && q.boot == boot && q.msg == msg) p = &q;
    if (!p) {
        if (partials.size() >= 4) partials.erase(partials.begin());
        partials.push_back(Partial{src, boot, msg, count, {}, 0, millis()});
        p = &partials.back();
    }
    if (!(p->have & (1 << idx))) {
        p->parts[idx] = "";
        for (size_t i = 0; i < n; i++) p->parts[idx] += (char)body[i];
        p->have |= 1 << idx;
    }
    if (p->have != (1 << p->count) - 1) return;
    String all;
    for (int i = 0; i < p->count; i++) all += p->parts[i];
    for (auto it = partials.begin(); it != partials.end(); ++it)
        if (&*it == p) {
            partials.erase(it);
            break;
        }
    delivered.push_back(key);
    if (delivered.size() > 32) delivered.pop_front();
    int cut = all.indexOf('\x1F');
    String who = cut > 0 ? all.substring(0, cut) : String("?");
    String text = cut >= 0 ? all.substring(cut + 1) : all;
    notePeer(src, who, rssi);
    addLine(who, text, 0, 0);
    rfChatOnEvent({"rx", 0, who, text, rssi});
#if defined(HAS_SPEAKER)
    if (bruceConfig.soundEnabled) _tone(2400, 40);
#endif
}

void pollRadio() {
    uint8_t st = ELECHOUSE_cc1101.SpiReadStatus(CC1101_MARCSTATE) & 0x1F;
    if (st == 0x11) { // RX FIFO overflow
        ELECHOUSE_cc1101.SpiStrobe(CC1101_SFRX);
        radioRx();
        return;
    }
    if (!(ELECHOUSE_cc1101.SpiReadStatus(CC1101_RXBYTES) & 0x7F) || st != 0x01) {
        if (st == 0x01) radioRx(); // idle without data: back to RX
        return;
    }
    int rssi = ELECHOUSE_cc1101.getRssi();
    bool crc = ELECHOUSE_cc1101.CheckCRC();
    uint8_t p[64];
    uint8_t n = ELECHOUSE_cc1101.ReceiveData(p); // flushes and returns to RX
    radioRx();
    if (!crc || n < HDR + TAG || n > MAXPKT || p[0] != MAGIC) return;
    uint8_t t[TAG];
    tag(p, n - TAG, t);
    if (memcmp(t, p + n - TAG, TAG) != 0) return; // other key, other chat, or noise
    uint16_t src = (p[2] << 8) | p[3];
    if (src == cfg.src) return;
    uint32_t boot = ((uint32_t)p[4] << 24) | ((uint32_t)p[5] << 16) | ((uint32_t)p[6] << 8) | p[7];
    uint16_t msg = (p[8] << 8) | p[9];
    size_t blen = n - HDR - TAG;
    ctr(p, p + HDR, blen);
    p[HDR + blen] = 0;
    if (p[1] == T_DATA) onData(src, boot, msg, p[10], p + HDR, blen, rssi);
    else if (p[1] == T_ACK) {
        notePeer(src, "", rssi);
        onAck(msg, p[10], p + HDR, blen);
    } else if (p[1] == T_PING) notePeer(src, String((const char *)(p + HDR)), rssi);
}

void sendPing() {
    String n = cfg.name.substring(0, 16);
    sendPacket(T_PING, ++pingCounter, 0, (const uint8_t *)n.c_str(), n.length());
}

int onlineCount() {
    int c = 0;
    for (auto &p : peers)
        if (millis() - p.seen < PEER_TTL) c++;
    return c;
}

// ------------------------------------------------------------------ screen
void draw() {
    dirty = false;
    const int top = 38, lh = 11, cols = (tftWidth - 20) / 6, bottom = tftHeight - 16;
    drawMainBorderWithTitle("RF Chat", true);
    tft.setTextSize(1);
    tft.setTextColor(TFT_DARKGREY, bruceConfig.bgColor);
    int on = onlineCount();
    String head = String(cfg.freq, 2) + " MHz  " + (on ? String(on) + " online" : String("nobody heard yet")) +
                  "  you: " + cfg.name;
    tft.drawString(head.substring(0, cols), 10, 28);
    // wrap all lines, then show the last screenful (minus scrollBack)
    struct W {
        String s;
        uint16_t c;
    };
    std::vector<W> wrapped;
    for (auto &l : lines) {
        uint16_t c = l.state == 0 ? bruceConfig.secColor
                   : l.state == 3 ? (uint16_t)TFT_RED
                   : l.state == 4 ? (uint16_t)TFT_DARKGREY
                                  : bruceConfig.priColor;
        String mark = l.state == 1 ? " .." : l.state == 2 ? " ok" : l.state == 3 ? " x" : "";
        String s = (l.state == 4 ? String("") : l.who + ": ") + l.text + mark;
        for (size_t i = 0; i < s.length(); i += cols) wrapped.push_back({s.substring(i, i + cols), c});
    }
    int rows = (bottom - top) / lh;
    int maxBack = max(0, (int)wrapped.size() - rows);
    if (scrollBack > maxBack) scrollBack = maxBack;
    int start = max(0, (int)wrapped.size() - rows - scrollBack);
    for (int r = 0; r < rows && start + r < (int)wrapped.size(); r++) {
        tft.setTextColor(wrapped[start + r].c, bruceConfig.bgColor);
        tft.drawString(wrapped[start + r].s, 10, top + r * lh);
    }
    tft.setTextColor(TFT_DARKGREY, bruceConfig.bgColor);
    tft.drawString(scrollBack ? "[turn] scroll  [OK] write  [Back] exit" : "[OK] write  [turn] scroll  [Back] exit",
                   10, bottom + 2);
}

void chatScreen() {
    if (!cfg.key.length()) {
        displayError("Set an encryption key first", true);
        return;
    }
    deriveKeys();
    bootNonce = esp_random();
    if (!radioStart()) return;
    lines.clear();
    outbox.clear();
    partials.clear();
    addLine("", "Chat on " + String(cfg.freq, 2) + " MHz. Only devices with the same key can read it.", 0, 4);
    s_open = true;
    rfChatOnEvent({"open", 0, cfg.name, "", 0});
    uint32_t nextPing = millis() + 500, lastDraw = 0;
    delay(150);
    while (true) {
        if (check(EscPress) || returnToMenu) break;
        if (check(SelPress)) {
            String t = keyboard("", MAX_TEXT, "Message:");
            radioRx(); // the keyboard may have redrawn over a shared bus: make sure the radio listens again
            if (t.length()) queueText(s_nextId++, t);
            dirty = true;
        }
        if (check(NextPress)) {
            if (scrollBack > 0) scrollBack--;
            dirty = true;
        }
        if (check(PrevPress)) {
            scrollBack++;
            dirty = true;
        }
        lock();
        while (!s_inbox.empty()) {
            auto m = s_inbox.front();
            s_inbox.pop_front();
            unlock();
            queueText(m.first, m.second);
            lock();
        }
        unlock();
        pollRadio();
        pumpOutbox();
        if (millis() > nextPing) {
            sendPing();
            nextPing = millis() + 18000 + (esp_random() % 4000);
        }
        if (dirty && millis() - lastDraw > 120) {
            draw();
            lastDraw = millis();
        }
        delay(5);
    }
    s_open = false;
    for (auto &o : outbox) {
        setState(o.id, 3);
        rfChatOnEvent({"fail", o.id, cfg.name, "", 0});
    }
    outbox.clear();
    rfChatOnEvent({"close", 0, cfg.name, "", 0});
    deinitRfModule();
}

} // namespace

// ------------------------------------------------------------------ public API
void rfChatMenu() {
    loadCfg();
    int idx = 0;
    while (true) {
        bool back = false;
        std::vector<Option> opts = {
            {"Open chat", [&]() { chatScreen(); }},
            {"Username: " + cfg.name,
             [&]() {
                 String n = keyboard(cfg.name, 16, "Username:");
                 n.trim();
                 if (n.length()) {
                     n.replace("\x1F", "");
                     cfg.name = n;
                     saveCfg();
                 }
             }},
            {String("Encryption key: ") + (cfg.key.length() ? "set" : "not set"),
             [&]() {
                 String k = keyboard("", 64, "Shared key (same on both):", true);
                 if (k.length()) {
                     cfg.key = k;
                     saveCfg();
                     if (k.length() < 8) displayWarning("Short keys are easy to guess", true);
                     else displaySuccess("Key saved");
                 }
             }},
            {"Channel: " + String(cfg.freq, 2) + " MHz",
             [&]() {
                 std::vector<Option> ch;
                 for (float f : FREQS) ch.push_back({String(f, 2) + " MHz", [&, f]() {
                                                         cfg.freq = f;
                                                         saveCfg();
                                                     }});
                 loopOptions(ch);
             }},
            {"Back", [&]() { back = true; }},
        };
        idx = loopOptions(opts, idx);
        if (back || idx < 0 || returnToMenu) break;
    }
}

bool rfChatIsOpen() { return s_open; }

uint32_t rfChatSend(const String &text) {
    if (!s_open || !text.length()) return 0;
    lock();
    uint32_t id = 0;
    if (s_inbox.size() < 8) {
        id = s_nextId++;
        s_inbox.push_back({id, text});
    }
    unlock();
    return id;
}

String rfChatName() {
    if (!cfg.key.length() && cfg.name == "Bruce") loadCfg();
    return cfg.name;
}
float rfChatFreq() { return cfg.freq; }
bool rfChatHasKey() { return cfg.key.length() > 0; }

void rfChatConfigure(const String &name, const String &key, float freqMHz) {
    lock();
    loadCfg();
    if (name.length()) cfg.name = name.substring(0, 16);
    if (key.length()) cfg.key = key.substring(0, 64);
    if (freqMHz > 0) cfg.freq = freqMHz;
    saveCfg();
    unlock();
}

String rfChatPeers() {
    String out;
    for (auto &p : peers)
        if (millis() - p.seen < PEER_TTL) out += (out.length() ? "\n" : "") + p.name + "|" + String(p.rssi);
    return out;
}
