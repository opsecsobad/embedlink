# firmware/: Bruce + EmbedLink iPhone add-on + web flasher

Read `../CLAUDE.md` (golden rule: don't change Bruce, only add iPhone-related things) and `../PROTOCOL.md` (the BLE contract) first. `../emulator.html` shows exactly how the device UI should look and behave (search `TREE=` for the menu tree, `APP={` for screens).

## Layout

```
firmware/
  bruce/            git clone of github.com/BruceDevices/firmware (our fork lives here, branch `embedlink`)
  webflasher/       static ESP Web Tools page + manifest + built binaries
  tools/            helper scripts (build, merge bins, copy into webflasher)
  PROGRESS.md       status / next steps (keep updated)
```

## Base

- Upstream: `https://github.com/BruceDevices/firmware`. The design was mapped against commit `2b6ba4d` (2026-11-12). Clone that commit (or latest main if 2b6ba4d is gone, and note it), then create branch `embedlink`. Commit our work on that branch in small, logical commits.
- PlatformIO env: **`lilygo-t-embed-cc1101`** (see `boards/lilygo-t-embed-cc1101/`). Non-LITE build.
- PlatformIO isn't installed system-wide. Use a venv: `python3 -m venv firmware/.venv && firmware/.venv/bin/pip install platformio`, then `firmware/.venv/bin/pio`. Builds are slow (first run downloads toolchains), so run them in the background.

## What to build (in this order)

1. **Baseline:** stock Bruce builds for `lilygo-t-embed-cc1101`. Record build time and binary sizes. Check the partition table still fits after our changes (16 MB, `custom_16Mb.csv`).
2. **BLE link service** (`src/modules/iphone/`): NUS-UUID service, JSON Lines framing, hello/ok, `sh` bridged to Bruce's existing serial command interpreter, bonding. First find out which BLE stack Bruce uses (NimBLE vs Bluedroid) and how it already handles BLE (Bad BLE, Media Cmds, the existing **"Toggle BLE API"** in Config › System Config › Advanced). Reuse it if it fits. Make sure stock BLE features still work: they get the radio while active, and the phone link pauses and resumes.
3. **iPhone main-menu entry**: `src/core/menu_items/IPhoneMenu.{h,cpp}`, added to `main_menu.cpp` just before `&configMenu`, with its own icon. Items: Find Phone, Find Devices, Volume Knob, Camera Shutter, Visualizer, Notifications, Fake Call, Phone Link, Main Menu.
4. **HID consumer control** on the link (volume knob, shutter, Find Phone volume ramp). **ANCS + AMS + CTS client** (notifications list, now playing, clock sync).
5. **Storage hooks:** add **iPhone** and **LittleFS + iPhone** to Bruce's save dialogs, an **iPhone** source in file pickers, an **iPhone** entry in Files, and **GPS Source: iPhone/Module** in GPS › Config with a phone-fed GPS backend that Wardriving and GPS Tracker can use. Find the common helpers Bruce uses for "SD Card / LittleFS" choice and hook there, rather than patching every module.
6. Remaining iPhone features: Find Devices (scan + RSSI tracking, LED ring heat, ticking speaker), Find Phone + leash, Visualizer (phone mic stream → LED ring, fallback to the onboard mic), Fake Call trigger.
7. **Web flasher** (`webflasher/`): a single static page using **ESP Web Tools** (`<esp-web-install-button>`, `manifest.json` with chipFamily `ESP32-S3`, one merged bin at offset 0). `tools/build.sh` builds, merges (esptool `merge_bin`, use Bruce's existing merge step if it has one) and copies into `webflasher/firmware/`. Style it to match the emulator (dark, orange accent). Serve it locally (`python3 -m http.server` in background) to check it loads. Web Serial needs Chrome/Edge over https or localhost.

## Rules

- **Don't change stock Bruce behavior, menus, labels or order.** Every diff outside `src/modules/iphone/` and the new menu file must be a minimal, clearly-commented hook (`// EmbedLink:`). Keep a list of every touched upstream file in `PROGRESS.md` so rebasing on upstream stays easy.
- Use `#ifdef` guards (`EMBEDLINK`) so the add-on can be compiled out.
- Watch RAM: Wi-Fi + BLE + PSRAM. Use PSRAM for big buffers.
- **Flashing:** the user approved (2026-12-04) flashing the T-Embed and erasing its whole flash, including LittleFS. Do it **only once the build compiles, fits its partition and the merged bin is verified**. Flash over USB (`/dev/ttyACM*`) with a full erase + merged image at 0x0, then report what to check on the device. Don't flash half-working builds just to test.
- Don't push to GitHub or create repos.
- `PROGRESS.md` after every milestone: done, in progress, next steps, blockers, touched upstream files, build status (env, size, last result).

## Done when

`pio run -e lilygo-t-embed-cc1101` succeeds with the add-on enabled. There's a merged `.bin` in `webflasher/firmware/`, the web flasher page loads locally, and `PROGRESS.md` documents how to flash it and what's untested on hardware.
