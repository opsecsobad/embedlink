# RF Chat for Bruce

Encrypted text chat between two (or more) Bruce devices over the CC1101 Sub-GHz radio. No Wi-Fi, no phone, no
internet. It works like TCP: every message is acknowledged by the other device and resent until it gets through,
so you always see **ok** (delivered) or **x** (not delivered).

Made for the LilyGO T-Embed CC1101 / CC1101 Plus. It should work on any Bruce board with a CC1101.

## What you get

`RF > Chat`:

| Item | What it does |
|---|---|
| **Open chat** | The chat screen. **OK** = write a message (Bruce keyboard), **turn the knob** = scroll, **Back** = leave. |
| **Username** | The name your friend sees (up to 16 characters). |
| **Encryption key** | The shared passphrase. Both devices need **the same key**. Send it to your friend some other way (text, in person). |
| **Channel** | 433.92 (default), 433.42, 434.42, 315, 868.35 or 915 MHz. Both devices need the same channel. |

Settings are saved in LittleFS as `/rfchat.json`.

On the chat screen, the top line shows the channel and who's online. Devices say hello every ~20 s, so your friend
shows up even before anyone types. Your own messages show `..` while sending, `ok` once the other device confirmed
them, and `x` if nobody answered within ~30 s.

## Install into your Bruce firmware

1. Copy `src/rfchat.h` and `src/rfchat.cpp` into your Bruce tree at `src/modules/rf/rfchat/`.
2. Add the menu entry. Either apply the patch from the Bruce root:
   ```
   git apply /path/to/rfchat/bruce-rfmenu.patch
   ```
   or make the two changes in `src/core/menu_items/RFMenu.cpp` by hand:
   ```cpp
   #include "modules/rf/rfchat/rfchat.h"
   ...
           {"Jammer",          [=]() { RFJammer(true); } },
           {"Chat",            rfChatMenu                },   // new
   ```
3. Build and flash as usual (`pio run -e lilygo-t-embed-cc1101`, or your board's env).

The module only uses what stock Bruce already has: the CC1101 helpers (`initRfModule`, `setMHZ`, `deinitRfModule`),
the SmartRC-CC1101 driver, the display/keyboard helpers, LittleFS, ArduinoJson and mbedtls from ESP-IDF. It was
written against Bruce commit `2b6ba4d` (Nov 2026). If a newer Bruce renamed one of those helpers, the compiler will
point at the line.

## Tips

- Range with the built-in antennas is roughly 100–300 m outdoors, less through walls. An external antenna helps a lot.
- While you're typing on the device, the radio can't listen (the CC1101 shares the bus with the screen). Messages
  sent to you meanwhile are resent by your friend's device, so they arrive once you're back on the chat screen,
  as long as you type in under ~30 s.
- Use a key of 8+ characters. A short one like `lol` keeps out people who don't know it, but someone who records
  the radio could guess it offline.
- Check your local rules for the band you pick. 433.92 MHz is licence-free (low power) in most of the world;
  in the US 315 / 915 MHz are the usual choices.

## Protocol (so other firmware can join)

Radio: CC1101 packet mode, GFSK, 9.6 kbps, deviation 20.63 kHz, RX bandwidth 101.56 kHz, sync word `0xC7 0x2A`
(16/16), variable length (max 61), CRC-16 on, data whitening on, power 10 dBm.

Packet:

| Bytes | Field |
|---|---|
| 1 | magic `0xC7` |
| 1 | type: 1 = DATA, 2 = ACK, 3 = PING |
| 2 | sender id (random, saved in `/rfchat.json`) |
| 4 | boot nonce (random each time the chat opens) |
| 2 | message number |
| 1 | fragment: `index << 4 \| count` (DATA), copied from the acked DATA (ACK), 0 (PING) |
| 0–46 | body, encrypted |
| 4 | tag: first 4 bytes of HMAC-SHA256(mac key, everything before it) |

- **Keys:** `PBKDF2-HMAC-SHA256(passphrase, "BruceRFChat/v1", 4096 iterations, 32 bytes)` → first 16 bytes =
  AES-128 key, last 16 = HMAC key.
- **Encryption:** AES-128-CTR. The counter block is header bytes 1..10 (type, sender, boot, message, fragment)
  followed by zeros, so every packet has its own keystream.
- **DATA body:** a slice of `username 0x1F text` (text up to 160 characters, max 15 fragments of 46 bytes).
- **ACK body:** the acknowledged sender id (2) + boot nonce (4); header message/fragment = the acknowledged ones.
- **PING body:** the username.
- **Reliability:** the sender sends one fragment at a time and waits for its ACK, retrying after 0.25, 0.5, 1, 2,
  4, 4, … s (+ random jitter), 12 tries in all (~30 s). The receiver ACKs every copy it gets (so a lost ACK is
  covered by the next resend) and shows each message once (dedupe by sender, boot nonce and message number).
  Before sending, it waits up to 120 ms for the channel to be quiet (RSSI below −75 dBm).
- Packets with a wrong tag (other key, other chat, noise) are dropped silently.

## Using it from other code

`rfchat.h` has a small API: `rfChatIsOpen()`, `rfChatSend(text)`, `rfChatConfigure(name, key, freq)`,
`rfChatPeers()`, and a weak hook `rfChatOnEvent(event)` you can define to get every message and delivery receipt
(EmbedLink uses it to chat from an iPhone). If you don't define it, nothing changes.

## License

Same as Bruce (AGPL-3.0). Made as part of the EmbedLink project.
