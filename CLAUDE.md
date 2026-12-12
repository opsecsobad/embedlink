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
  1. New main-menu entry **iPhone** (just before **Config**): Find Phone, Find Devices (hot/cold BLE finder), Volume Knob, Camera Shutter, Visualizer, Fake Call, Phone Link. (Notifications / ANCS was removed in v0.5.0 at the user's request.)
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
- Git: the project root is one repo (**public** GitHub repo `opsecsobad/embedlink`, branch `main`; made public 2026-12-10 at the user's request so Actions minutes are free). `firmware/bruce/` is a separate nested repo (Bruce fork, branch `embedlink`), ignored by the root repo. Only stage your own paths.
- The user approved: pushing to the project's GitHub repo (public since 2026-12-10, so everything committed is world-readable: no secrets, no personal data, commits authored as `EmbedLink <embedlink@localhost>`), and wiping + flashing the T-Embed once the firmware build is verified (see `firmware/CLAUDE.md`). Anything else outward-facing (new accounts, sign-ins, public posts) still needs the user's OK.
- Don't commit secrets. Nothing personal in code or configs.

## Resuming (cloud sessions, no hardware)

Last local session: 2026-12-04. The T-Embed and the laptop are **not** available in cloud sessions: no flashing,
no serial, no BLE tests. Build and test what you can, and mark the rest as "verify on hardware" in `PROGRESS.md`.

- **Bruce fork:** `firmware/bruce/` is not in this repo. Restore it from the exported patches:
  ```
  git clone https://github.com/BruceDevices/firmware firmware/bruce
  cd firmware/bruce && git checkout -b embedlink 2b6ba4d4 && git am --keep-cr ../patches/*.patch
  git submodule update --init --recursive   # lib/Adafruit-BusIO etc. are submodules
  ```
  (`--keep-cr` matters: some upstream files have CRLF line endings. Verified: reproduces the fork exactly.)
  After committing fork changes, re-export: `git format-patch -q 2b6ba4d4..embedlink -o ../patches` (delete the
  old patches first) and commit `firmware/patches/` in this repo. Never push the fork anywhere else.
- **Firmware build:** see `firmware/CLAUDE.md` (PlatformIO venv, `tools/build.sh`, ~5 min). Builds must fit the
  factory partition (`custom_16Mb_embedlink.csv`, 5 MB; currently 89 %). **Cloud sessions can't build locally**:
  the PlatformIO registry (`*.registry.platformio.org`) is blocked by the network policy. GitHub Actions does it
  instead: `.github/workflows/firmware.yml` restores the fork from `firmware/patches/` and runs `tools/build.sh`
  on push (main, `claude/**`) and on release; artifact `EmbedLink-firmware` (merged bin, SHA256SUMS, manifest, elf).
- **iOS:** Core tests on Linux with `ios/scripts/test-core-linux.sh` (needs a Swift toolchain or Docker). The app is
  built by GitHub Actions (`.github/workflows/ios.yml`) on push; artifact `EmbedLink-ipa`.
- **Releases (automatic, always from main, never from dev):** `.github/workflows/release.yml` runs on every push
  to main. If `ios/project.yml` `MARKETING_VERSION` has no `vX.Y.Z` tag yet, it creates the pre-release (notes
  from `release-notes/vX.Y.Z.md`) and starts the iOS and firmware workflows, which attach the plain
  `EmbedLink.ipa` and the firmware bins. So to ship: bump `MARKETING_VERSION` (and `EMBEDLINK_VERSION`), write the
  release notes, promote dev, merge into main, push. Give the user the release link, never a dev artifact (those
  come zipped). Releases published by hand still work (`release: published`). Cloud sessions can't call the
  releases API (HTTP 403) but the workflow can.
- **`dev` branch = staging for firmware experiments.** v0.4.0 promoted the optimized firmware + System Monitor to
  main (2026-12-05); `firmware/test/patches/` is empty again.
  - New experiments: fork branch `embedlink-dev` (on top of `embedlink`), exported to `firmware/test/patches/`
    (applied *after* `firmware/patches/`). `firmware/test/build.sh [--export] [--no-build]` builds into
    `firmware/test/webflasher/`. On `dev`, CI builds this variant (artifact `EmbedLink-firmware-dev`). How it was
    measured (soak, lab mode, serial `nav`): `firmware/test/README.md`.
  - Promote = fast-forward fork `embedlink` to `embedlink-dev`, re-export `firmware/patches/` from 2b6ba4d4, empty
    `firmware/test/patches/`, merge `dev` into main.
  - Every build (`tools/build.sh`) makes the merged bin (0x0, wipes Bluetooth bonds), an app-only bin (0x10000,
    keeps them) and a 3-part web-flasher manifest that never touches NVS.
  - Protocol `sys` / shell `top` (System Monitor): the app falls back to `sh meminfo` on older firmware.
- **Where things stand / next steps:** `firmware/PROGRESS.md` (Session 7) and `ios/PROGRESS.md`. v0.4.0 = optimized
  firmware (NimBLE in PSRAM, 15 ms link, early boot, packed transfers) + System Monitor. Firmware ran 16.6 h with the
  iPhone without a crash; the new app screens are untested on the iPhone. Open: a ~1 s link drop every ~108 min
  overnight (supervision timeout; the app now logs the drop reason).
- **Design facts learned the hard way:**
  - Bruce menus run on the UI thread. Never read Bruce's `options` from EmbedLink tasks; use the heartbeat hook
    (`EMBEDLINK_MENU_TICK(options, menuType, subText, index)`).
  - Internal RAM is the limit: the phone link's Bluetooth stack costs ~44 KB (pools in PSRAM). Since v0.5.0 Wi-Fi
    runs beside it (a low-RAM guard pauses the link below 9 KB free, e.g. Evil Portal), and BLE Scan / iBeacon /
    BLE Spam share the link's NimBLE stack (linker `--wrap` of `NimBLEDevice::init/deinit`, `el_share.cpp`;
    features mark themselves with `EMBEDLINK_BLE_SHARE()`). Other BLE features pause the link when they start
    the stack. Wi-Fi's first start costs ~19 KB internal for good (netif, coex). Check with `meminfo`.
  - Crash dumps: the `coredump` partition (0xFF0000) decodes with `esp-coredump` + `firmware.elf`.
  - NimBLE memory placement comes from the framework's precompiled `sdkconfig.h` (`..._MEM_ALLOC_MODE_INTERNAL`),
    so `-D` flags do nothing. The dev build moves it to PSRAM with linker `--wrap` (`el_mem.cpp`), which gives
    +22 KB internal RAM. Policy bitmask: 1 = HCI transport, 2 = msys, 4 = other; default 7. Override it
    without a rebuild by writing one digit to `/embedlink_mem.txt` on LittleFS (`0` = stock).
  - The merged image (flashed at 0x0) erases NVS, which wipes **all Bluetooth bonds**. After that the phone (or a
    laptop) has to "Forget" the device and pair again, or connects silently time out. Reflash with the app-only
    bin at 0x10000 to keep the bonds.
  - BLE testing from Linux: BlueZ forgets unpaired devices as soon as a scan stops. Use `bluetoothctl` with
    `scan le` + `pair` in one session. Host-side test scripts must serialize writes (20-byte chunks from two
    coroutines interleave and corrupt the JSON lines).
