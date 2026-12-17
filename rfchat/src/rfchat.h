// RF Chat: encrypted text chat between two (or more) Bruce devices over the CC1101 (Sub-GHz).
// Self-contained module: needs only stock Bruce (CC1101 helpers, display, keyboard) and mbedtls from ESP-IDF.
// Menu: RF > Chat > Open chat / Username / Encryption key / Channel. Protocol and setup: rfchat/README.md.
#pragma once
#include <Arduino.h>

// RF > Chat submenu (Bruce's RFMenu calls this).
void rfChatMenu();

// ---- API for other modules (EmbedLink uses it to chat from an iPhone) --------------------------------
// The chat screen is open (radio on, messages flow).
bool rfChatIsOpen();
// Queue a message as if typed on the device. Returns its id (> 0), or 0 when the chat isn't open / queue full.
// Thread-safe.
uint32_t rfChatSend(const String &text);
// Current settings. The key is never returned, only whether one is set.
String rfChatName();
float rfChatFreq();
bool rfChatHasKey();
// Change settings (empty string = keep). Thread-safe; takes effect the next time the chat opens.
void rfChatConfigure(const String &name, const String &key, float freqMHz);
// Online peers (heard in the last 90 s): "name|rssi" per entry.
String rfChatPeers();

// ---- Optional hook ------------------------------------------------------------------------------------
// Called on the UI thread for every chat event. Weak no-op unless another module defines it.
//   kind: "rx"   a message from `from` arrived (text)
//         "tx"   your message `id` was queued (text)
//         "ok"   your message `id` was delivered (acknowledged)
//         "fail" your message `id` wasn't acknowledged after ~30 s
//         "peer" `from` is online (rssi)
//         "open" / "close" the chat screen opened / closed
struct RfChatEvent {
    const char *kind;
    uint32_t id;
    String from;
    String text;
    int rssi;
};
void rfChatOnEvent(const RfChatEvent &e);
