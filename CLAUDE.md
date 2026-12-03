# EmbedLink — LilyGO T-Embed CC1101 Plus × iPhone

A modded **Bruce** firmware for the LilyGO T-Embed CC1101 Plus plus a sideloaded **iPhone app**, talking over **Bluetooth LE**.
The phone is the brain and storage, and the T-Embed is the radio. Everything stock Bruce does stays exactly as it is. We only **add** iPhone-related things.

## Layout

| Path | What | Owner |
|---|---|---|
| `emulator.html` | Clickable design emulator (iPhone app + T-Embed + live BLE log). **This is the UI/UX source of truth.** Open it in a browser. | design |
| `PROTOCOL.md` | The BLE contract between firmware and app. Both sides must follow it. | shared |
| `firmware/` | Bruce fork + iPhone add-on + web flasher. See `firmware/CLAUDE.md`. | firmware agent |
| `ios/` | SwiftUI iPhone app, built to an unsigned `.ipa` for SideStore. See `ios/CLAUDE.md`. | iOS agent |

Each sub-project keeps a `PROGRESS.md` (done / in progress / next / blockers) so work can stop and resume at any time.

## Hardware (user's device)

- LilyGO **T-Embed CC1101 Plus**: ESP32-S3, 16 MB flash, 8 MB PSRAM, 1.9" 320×170 screen, rotary encoder with click, ring of 8 WS2812 LEDs around the knob, CC1101 sub-GHz, PN532 NFC (I2C), IR TX/RX, mic, speaker, USB-C (HID capable), battery.
- **Internal antennas only.** No microSD card yet (optional later), so LittleFS is the device storage.
- Bruce build env: `lilygo-t-embed-cc1101` (flags: HAS_RGB_LED, HAS_SPEAKER, HAS_MICROPHONE, USB_as_HID; non-LITE).
- User's phone: iPhone, sideloading with **SideStore** (free Apple ID, 7-day re-sign).

## Golden rule: don't change Bruce

- Every stock Bruce menu, label, order and behavior stays identical. The emulator mirrors Bruce's real menu tree from `src/core/menu_items/*`.
- Allowed changes are **only iPhone-related**:
  1. New main-menu entry **iPhone** (just before **Config**): Find Phone, Find Devices (hot/cold BLE finder), Volume Knob, Camera Shutter, Visualizer, Notifications, Fake Call, Phone Link.
  2. **Save dialogs** (IR Read, RF Scan/copy, Record RAW, RFID Read tag, …) get extra options **iPhone** and **LittleFS + iPhone** (SD Card stays when present).
  3. **File pickers** (Custom IR, Custom SubGhz, RFID Load file, BadUSB, Bad BLE, JS Load…) get an **iPhone** source. For IR, only the single chosen signal is fetched.
  4. **Files** menu gets an **iPhone** entry (browse phone storage).
  5. **GPS › Config** gets **GPS Source: iPhone / Module**. Bruce's own Wardriving and GPS Tracker then use the phone's GPS.
  6. Clock time sync from the phone.
- iPhone additions are drawn in a distinct accent color (blue `#5ac8fa` in the emulator) so they're recognizable.

## iPhone app (summary, details in `ios/CLAUDE.md`)

Tabs: **Home** (link card, Find Phone, Sub-GHz, NFC, Visualizer, Knob, Fake Call, Storage & Settings, activity), **Remotes** (Flipper-format `.ir` files parsed into real remote layouts, IR DB search, learn), **Finder** (hot/cold gauge), **Wardrive** (map, XP/achievements, WiGLE CSV), **Terminal** (Linux-style shell over BLE).
Storage choice: default Device / iPhone / Both, per-capture prompt, per-file move, "Sync favorites to device".
Stays alive in the background via a silent audio loop (background modes: audio + bluetooth-central).

## Working agreements (for every agent)

- Read `PROTOCOL.md` before touching BLE code. If you need a protocol change, add it under **Proposed changes** in `PROTOCOL.md` with your reasoning and implement it **backward-compatibly**. Never silently diverge.
- Stay inside your own folder (`firmware/` or `ios/`). Don't edit the other side's code.
- Update your `PROGRESS.md` after every meaningful step. If told to **save and stop**: finish the edit in progress, commit (if the folder is a git repo), update `PROGRESS.md` with exact next steps, then stop.
- Git: the project root is one repo (private GitHub repo `embedlink`, branch `main`). `firmware/bruce/` is a separate nested repo (Bruce fork, branch `embedlink`), ignored by the root repo. Only stage your own paths.
- The user approved: a **private** GitHub repo for this project (pushing to it is fine, never make it public), and wiping + flashing the T-Embed once the firmware build is verified (see `firmware/CLAUDE.md`). Anything else outward-facing (new accounts, sign-ins, public posts) still needs the user's OK.
- Don't commit secrets. Nothing personal in code or configs.
