# Firmware progress

## Status (2026-12-04, session 2: BUILDS, verified, FLASHED on the user's T-Embed)
- **Upstream base:** BruceDevices/firmware `2b6ba4d4` ("1.17", = main HEAD at clone time). Branch `embedlink` in `firmware/bruce`, last commit `4b2be709` "EmbedLink: builds; 5 MB app partition, wd.state hook, device request ids >= 1e6".
- Repo-local git identity set (`EmbedLink agent <embedlink@localhost>`); push URL of `origin` set to `no-push-configured` on purpose.
- **PlatformIO:** venv at `firmware/.venv` (PlatformIO Core 6.2.0, Python 3.14).
- **BLE stack:** NimBLE-Arduino 2.5.1 (not Bluedroid). Stock "Toggle BLE API" (`src/modules/ble_api`) already uses the Nordic UART UUIDs as a raw-text CLI; our link uses the same UUIDs with JSON Lines and still runs non-JSON lines as CLI lines (compat).

## Done
- Milestone 1: baseline build OK (numbers below).
- Milestones 2-7: all code compiles (warnings only, no errors) with `-DEMBEDLINK=1`.
- **Partition:** stock factory (0x470000) was 17 KB too small (add-on ≈ 93 KB: ~52 KB ours + NimBLE client/scan).
  Bruce's merge step only size-checks `ota_0`, so it silently produced an overlapping image. Fixed with
  `bruce/custom_16Mb_embedlink.csv` (app 0x500000 at 0x10000, LittleFS 0xAE0000 at 0x510000) set in the board ini,
  plus a hard size + partition-table check in `tools/build.sh`.
- `wd.state` hook (start/stop of Bruce Wardriving) → PROTOCOL firmware item 10 is now accurate.
- Device-originated request ids start at 1,000,000 (PROTOCOL iOS item 2).
- Web flasher: page/manifest/bin served and checked with curl (http://localhost:8000). Erase guidance updated
  for the partition change.

## Flashed (2026-12-04)
- Full `erase-flash` + `write-flash 0x0` of the merged image (sha256 3cd46918…) via /dev/ttyACM0, esptool verify OK.
  Port access: udev rule `/etc/udev/rules.d/70-esp32.rules` (303a → uaccess; must sort before 73-seat-late).
- Checked over serial: boots to main menu, CLI works, LittleFS mounted + read/write/remove OK (bruce.conf created).
  SD errors are expected (no card).
- BLE from the laptop: advertises as `Keyboard_4d` (Bruce's bleName) with HID 0x1812 + NUS 6E400001 → link autostarts.
- **Watch:** internal heap after setup is ~56 KB free (largest block ~29.7 KB), down from ~155 KB before
  WiFi/BLE init. Check stock Bruce's figure for comparison; if Wi-Fi-heavy features (WebUI, evil portal) fail
  with the link up, consider not autostarting the link or trimming NimBLE buffers.
- Re-flash: `PY=~/.platformio/penv/bin/python; ET=~/.platformio/packages/tool-esptoolpy/esptool.py;`
  `$PY $ET --chip esp32s3 --port /dev/ttyACM0 --baud 921600 write-flash 0x0 webflasher/firmware/Bruce-EmbedLink-lilygo-t-embed-cc1101.bin`
  (add `erase-flash` first only to wipe LittleFS).

## Session 3 (2026-12-04): Bruce remote + dim mode
- `menu` shell command (Bruce optionsJSON + `live` heartbeat), `cfg.set screen.off`, `knob.mode` accepted.
- Built from fork commit `b8b52e73`; app 4,671,632 B (89 %); merged image verified (checksums, partition table, app bytes).
- **Not flashed yet** (device unplugged). Flash without erase to keep LittleFS:
  `$PY $ET --chip esp32s3 --port /dev/ttyACM0 --baud 921600 write-flash 0x0 webflasher/firmware/Bruce-EmbedLink-lilygo-t-embed-cc1101.bin`
- Check on hardware: app Home › Bruce tiles open the real menus; rows follow the knob; a feature shows
  "Running on T-Embed"; Back stops it. Dim mode: screen off, knob still works, screen returns when the app disconnects.

## Session 3b (2026-12-04): hardware-tested over BLE, crash fixed
- Flashed fork `ad32b597` (no erase; LittleFS kept). App 4,673,104 B (89 %). sha256 of merged bin `65ecab02…`.
- **Crash found and fixed:** `main_menu.cpp` EmbedLink hook read the lambda's captures after `optionsMenu()`
  had cleared `options` (which destroys that lambda) → LoadProhibited at 0x4 in loopTask under fast menu switching.
  Decoded from the coredump partition (`esp-coredump` + `firmware.elf`). Now copies the item pointer to the stack.
- `menu`/`menusel` served on the UI thread via `menuTick()`; new `menunav` (stock `nav` prints options cross-thread).
- Verified on hardware from a Linux BLE client (bleak, Just Works pairing): hello, `menu`, `menusel` (+ out of
  range), RF/IR enter/leave ×24 at 0.6 s pacing, `cfg.set screen.off` on/off, `menunav esc` while dark. No reboot.
  USB: 40 fast enter/leave rounds via stock `options N` / `nav esc`, no reboot.
- Opening BLE from the main menu drops the link by design (EMBEDLINK_MENU_ENTER); app shows "link paused".

## Untested on hardware (check after flashing)
- Boot, stock menus unchanged, **iPhone** entry before Config; LittleFS formats on first boot after erase.
- Pairing (encrypted TX subscribe), app hello/cfg/fs.ls, Terminal `sh`.
- HID volume knob / camera shutter, ANCS notifications, AMS, CTS clock.
- Save prompts (IR Read, RF, RFID) with iPhone / LittleFS + iPhone; iPhone source in pickers; Files › iPhone.
- GPS Source: iPhone with Wardriving + GPS Tracker; `wd.state`/`wd.net` to the app.
- Find Devices LED heat + ticks, Find Phone + leash, Visualizer frames, Fake Call.
- Stock BLE apps pause/resume the link.

## Next steps
1. Go through the hardware list with the iPhone app (install via SideStore).
2. Optional polish: status-bar phone indicator, phone `wd.start` (currently `err denied`).

## Blockers
None.

## Touched upstream files (all minimal `// EmbedLink:` hooks, guarded)
- `boards/lilygo-t-embed-cc1101/lilygo-t-embed-cc1101.ini` (`-DEMBEDLINK=1`, EmbedLink partition CSV)
- `src/main.cpp` (include + `EMBEDLINK_BOOT()` after serial cmds task)
- `src/core/main_menu.h`, `src/core/main_menu.cpp` (iPhone entry before Config; menu enter/exit hooks)
- `src/core/settings.cpp` (Toggle BLE API pauses/resumes link)
- `src/core/display.cpp` (dim mode: `wakeUpScreen()` bypass; `loopOptions()` heartbeat for phone remote menus)
- `src/core/menu_items/FileMenu.cpp` (Files › iPhone)
- `src/core/menu_items/GpsMenu.cpp` (GPS › Config › GPS Source)
- `src/modules/gps/wardriving.h`, `wardriving.cpp`, `gps_tracker.h` (GPS serial shim, keep BLE, wd.net, wd.state)
- `src/modules/ir/ir_read.cpp` (save prompt), `src/modules/ir/custom_ir.cpp` (iPhone source)
- `src/modules/rf/rf_scan.cpp`, `src/modules/rf/save.cpp` (save prompt), `src/modules/rf/rf_send.cpp` (iPhone source)
- `src/modules/rfid/PN532.cpp` (save prompt + load source prompt)
- `src/modules/badusb_ble/ducky_typer.cpp` (iPhone source + materialize), `src/modules/bjs_interpreter/interpreter.cpp` (iPhone source)
- `custom_16Mb_embedlink.csv` (new file, Bruce root)

## Build status
- **Baseline (stock Bruce 2b6ba4d):** firmware.bin 4,577,456 B (98.4 % of stock 0x470000 factory). RAM 129,760 B.
- **EmbedLink (`4b2be709`, 2026-12-04):** SUCCESS (~21 min full build). firmware.bin **4,670,656 B of 5,242,880 B (89 %)**
  in `custom_16Mb_embedlink.csv`. RAM 131,024 B / 327,680 B (40.0 %).
  Merged `webflasher/firmware/Bruce-EmbedLink-lilygo-t-embed-cc1101.bin` 4,736,192 B,
  sha256 `3cd46918896f8c33e7693ed536f6b59054ee4683687b7adc3f4abd490c82aa74`.
  Verified: bootloader + app checksums/hashes valid (esptool image-info), partition table in the image is the
  EmbedLink one, app bytes in the merged image == firmware.bin.
