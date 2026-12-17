# EmbedLink roadmap (planned, not started)

Noted 2026-12-17. Nothing here is coded yet: wait for the user to say "build".
Hardware rule: only the T-Embed CC1101 Plus and the iPhone. No add-on modules.

These items add entries to stock Bruce menus (RF, RFID). The user asked for that on 2026-12-17, so it is an
approved exception to the golden rule in `CLAUDE.md`; add it to that list when it is built. Draw the new
entries in the iPhone accent color like other EmbedLink additions.

## 1. Bluetooth update (firmware + app)

- An **Update** button in the app. It reads the newest release (pre-releases included) from
  `opsecsobad/embedlink` on GitHub and shows the release notes.
- Firmware first: download the app-only bin, check it against `SHA256SUMS`, send it to the T-Embed over BLE
  (or the cable when connected), write it to the spare OTA slot, reboot. The new firmware is marked good
  only once the phone link is back; otherwise the bootloader rolls back to the old one.
- Then the app: hand the `.ipa` URL to SideStore (one tap there). Add a SideStore source JSON to the repo.
- **Needs a one-time partition change:** `custom_16Mb_embedlink.csv` has a single 5 MB `factory` slot.
  Proposed: `ota_0` 5 MB + `ota_1` 5 MB + `otadata`, LittleFS ~5.9 MB. One last USB flash, which wipes
  LittleFS and the Bluetooth pairing. Ship backup/restore to the phone before that release.
- Protocol: add `ota.begin / ota.data / ota.end / ota.status` under **Proposed changes** in `PROTOCOL.md`.

## 2. Find LilyGO

- App button (and Siri) → T-Embed sets the speaker to max, plays a siren, flashes the LED ring red and white,
  and shows "Here I am · press knob to stop". Stops by knob or from the app. Hot/cold gauge on the phone.
- **Not wanted:** Last seen location, Lost mode.

## 3. RF › Chat (CC1101 text chat between two T-Embeds)

New entry **Chat** in the RF menu (just before Config). Options:
- **Open chat**: on-device screen with message list; type with Bruce's keyboard, receive live.
- **Username**
- **Encryption key**: a shared passphrase the two friends agree on (texted to each other).
- (also likely: **Channel / frequency**, default 433.92 MHz)

Also usable from the **iOS app** (a Chat screen; messages go phone → T-Embed → radio and back).

Design:
- CC1101 packet mode (GFSK, sync word, hardware CRC), short packets, chunked for long messages.
- **Reliable like TCP:** each packet has sender id, sequence number and fragment index; the receiver sends an
  ACK; the sender retries with backoff until acked or it gives up (message shows ✓ delivered or ✗ failed).
  Duplicates are dropped by sequence number. Optional: delivered ✓ vs read ✓✓.
- **Encryption:** key derived from the passphrase (PBKDF2-SHA256 with a fixed salt + channel), then
  AES-128-CTR plus a truncated HMAC per packet, so wrong-key packets are dropped silently ("can't decrypt").
  Warn in the README: short keys like "lol" can be brute-forced by anyone who records the traffic.
- Legal: 433/868 MHz ISM bands have power/duty-cycle limits. Short text is fine; no flooding.
- Range with the internal antennas: expect roughly 100–300 m, plenty within a school building.

**Standalone folder** `rfchat/` at the repo root, so the friend can add it to his own Bruce:
- `rfchat/src/` the module (no EmbedLink dependency; the iPhone bridge is a separate optional hook),
- `rfchat/README.md`: what it is, how to drop it into stock Bruce (files + the one menu line in
  `RFMenu.cpp`), settings, protocol format, security notes,
- a patch file against upstream Bruce for one-command install.
The EmbedLink build pulls the same source, so both friends run identical radio code.

**Status 2026-12-17:** 1–3 and 10 shipped in v0.14.0; 4–9 shipped in v0.15.0 (verify on hardware).

## 4. RFID › Upgraded NFC/RFID

New entry **Upgraded NFC/RFID** in the RFID menu, containing:

**Card analyzer** ("frequency analyzer"). Hold a card to the T-Embed and it tells you what it is and how to
read it. Honest limit: the PN532 only works at **13.56 MHz** and cannot measure frequency, and the T-Embed has
**no 125 kHz reader**. So the analyzer reports:
- a 13.56 MHz response → protocol (ISO 14443A / 14443B / FeliCa), UID, ATQA/SAK, likely type
  (MIFARE Classic 1K/4K, Ultralight, NTAG21x, DESFire, bank card, …) and the best menu to use next;
- no response with a card present → "probably 125 kHz (EM4100/HID Prox) or ISO 15693: can't be read here".

**Reader in the Flipper style.** The linked page (`sor3nt.github.io/interface.html`) is a web flasher for a
closed "Flipper Zero ESP32 port" for the T-Embed: no source code or license is published, so nothing can be
copied from it. Build our own reader with that look and flow instead: card info screen, MIFARE Classic
dictionary key check + sector dump, Ultralight/NTAG page dump, save as Flipper `.nfc`, and send to the phone.

## 5. Phone → PC file drop (USB stick)

- The T-Embed shows up as a USB flash drive (TinyUSB MSC) on any computer. Files sent from the iPhone over
  Bluetooth land on it; the computer reads them, no app or driver needed. Works like AirDrop to Windows/Linux.
- Backing store: a FAT image on LittleFS (a few MB) or straight from the phone on demand.
- USB port ownership: same rules as Phone Keyboard / BadUSB (`el_usb.cpp`); not at the same time as the cable link.

## 6. NFC business card (tap-to-share)

- The T-Embed acts as an NFC tag holding a contact card, a link (Instagram, website) or text, edited in the app.
- Builds on Bruce's own **Emulate NDEF** (PN532 target mode, IRQ-driven, `src/modules/rfid/PN532.cpp`).
- **Card mode** setting: Off / While on this screen / In the background. In the background the PN532 stays armed
  as a tag while the rest of Bruce runs; any RFID feature (Read tag, analyzer, …) pauses it and it re-arms after.
  Stops when the screen sleeps (option) to save battery.
- Shows a small NFC icon in the status bar while armed and a toast + LED flash when someone reads it.
- Verify on hardware: iPhone and Android read the emulated tag (iPhones can be picky with emulated tags),
  reading distance from the back of the device, battery cost of background mode.

## 7. Custom boot screen (idea 14)

- Pick an image on the iPhone → the app crops/dithers it to 320×170 RGB565 and sends it to LittleFS
  (`/embedlink/boot.rgb565`). The T-Embed shows it during boot instead of (or before) Bruce's logo. Reset in the app.

## 8. Themes from the app (idea 15)

- Theme editor in the app: background, text, accent, selection, iPhone accent, font (pixel / stock), corner
  style; live preview drawn like the device screen. Sent with `look.set`, stored in LittleFS, applied by
  `el_look.cpp`. A few presets (Night, Ember, Mint, Stock Bruce).

## 9. Plugin store (idea 18)

- The app lists Bruce JS scripts from a GitHub folder (index JSON: name, description, author, size, sha256),
  downloads one and installs it to LittleFS `/scripts/`. Run it from Bruce's JS Interpreter or from the app.
  Update / remove from the app. Only from repos the user adds; show the script before installing.

## 10. Agent terminal back (app)

- The Agent can't be started reliably and the user can't see why. Bring back LinuxKit's xterm.js terminal next
  to the headless Remote Control flow: a **Terminal** button on the Agent page opens it full screen. It starts
  with the live agent logs (agentd.log, login.log, claude.log); Ctrl-C drops to a bash shell.
- Plus a native **Log** sheet that works even when Debian never boots (LKHost state/error + the same log files).
