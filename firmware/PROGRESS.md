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

## Session 4 (2026-12-04): one-command features, killswitch, dim fix, RAM
Fork commit `07349817` (exported to `firmware/patches/`, see CLAUDE.md). This exact commit is what's flashed
on the T-Embed (build 15). The killswitch-whitespace fix below is not in it yet. App 4,677,808 B (89 %).
- `menurun A|B|C`: device walks the path on the UI thread. Hardware: 0.3–0.6 s per feature.
- Heartbeat hook now `EMBEDLINK_MENU_TICK(options, menuType, subText, index)` (display.cpp): Config & co pass a
  *local* vector, so reading global `options` was wrong.
- Killswitch in NimBLE `onWrite` + queued fallback `{"t":"reboot"}`. Verified (via fallback path).
- Dim mode: Bruce maps 0 % to PWM 40/255 (still lit); EmbedLink writes duty 0 to TFT_BL and re-asserts it.
  Not visually confirmed.
- RAM (measured with `meminfo`): link up = ~56 KB internal free, 29 KB largest block. Stacks trimmed
  (worker 6 K, job 8 K, ANCS 4 K; +9 KB). NimBLE/controller and Wi-Fi are precompiled in the framework,
  `CONFIG_BT_NIMBLE_MEM_ALLOC_MODE_EXTERNAL` has no effect (tried, removed). This board has no SDR bank
  (`BRUCE_NO_SDR_JAMMER`). Wi-Fi + link crashed in `wifi_softap_start` → WiFi menu now pauses the link;
  resume measured OK from 102 KB free / 29 KB block (link costs ~61 KB).
- Find Phone: 18 spaced HID volume-up presses (35 ms + 45 ms gap).

### Next (firmware)
1. **Killswitch match must tolerate JSON spacing**: in `el_link.cpp` `NusCb::onWrite` replace the exact
   `"t":"reboot"` / `"force":true` substring test with: contains `"reboot"` && `"force"` && `true`. (Python/other
   clients put spaces after colons; Swift's serializer doesn't, so the app works, but make it robust.) Build, flash, test.
2. Wardriving keeps the link (phone GPS) and runs at ~10 KB internal free (3 KB min seen). Watch / consider pausing
   ANCS or other link extras while wardriving.
3. After leaving wardriving once, shell jobs stopped answering until reboot (not reproduced). Investigate.
4. Verify dim mode visually; verify Find Phone volume reaches 100 % on a real iPhone.

## Session 5 (2026-12-04, cloud, no hardware): wd.start, strict killswitch, CI builds
Fork commit `0bdd8766` = patch 0007 (on top of `07349817`/patch 0006).
- Killswitch match is now key/value (`"t"` : `"reboot"` and `"force"` : `true`, any spacing/order) via
  `jsonHasKV()` in `el_link.cpp`. Unit-tested on the host (spaced, reordered, `force:false`, and a `sh` line that
  only mentions the words: no reboot). Replaces "Next 1" from session 4.
- Phone `wd.start` (mode WiFi / BLE / WiFi+BLE) now walks GPS › Wardriving › Scan … with `menuRun` on the job
  task; needs GPS Source = iPhone (else `err denied`), failed walk = `err busy`. `wd.stop` = `menuEscape()`
  (Back until a menu shows; factored out of `menuRun`). The app already sends `gps.source=iphone` first.
- Local builds don't work in cloud sessions: the PlatformIO registry is blocked by the network policy (the
  pioarduino toolchain from GitHub downloads fine once the proxy CA is added to the venv's and
  `~/.platformio/penv`'s certifi bundles). New `.github/workflows/firmware.yml` builds from the patches instead.
- v0.3.0 firmware built by CI (run 47278463727): app 4,678,944 B (89 %), merged bin sha256
  `6b254c6fe076c32bed919ac669651d6cfe48eb412908e4790dd90c6685139446`. Release not published yet (user does it;
  the session can't create releases). Notes in `release-notes/v0.3.0.md`.

### Next (firmware)
1. Flash v0.3.0 (no erase keeps LittleFS) and check: killswitch from the app, Wardrive tab Start/Stop runs
   GPS › Wardriving on the device, `wd.state` arrives.
2. Session 4 items 2–4 still open (RAM while wardriving, shell jobs after wardriving, dim + Find Phone visual checks).

## Session 6 (2026-12-04, local): v0.3.0 flashed and checked on hardware
- Flashed the v0.3.0 release asset (sha256 `a7b9778d…63166`, rebuilt by the release workflow, so not the sha in the
  release notes; app 4,678,944 B, image + partition table verified). No erase; LittleFS kept. Local fork = patch 0007
  (`a2914ca7`).
- Hardware (BLE from Linux): `menurun` 0.3 s, `menunav`, `wd.start` → `ok` and GPS › Wardriving starts; a shell line
  that only *mentions* `"t": "reboot", "force": true` does NOT reboot. Real killswitch with spaced JSON reboots,
  **even while the device was starved** (the client sees "GATT Unlikely Error" because the chip restarts inside the
  write handler before acking). No v0.3.0 coredump (the one in the partition is from an older build).
- **Problem:** wardriving + phone link = internal RAM 6 KB free, **largest block 260 B**, commands take ~12 s.
  The Wardrive tab now starts exactly this. Fix next: free RAM while wardriving (e.g. stop ANCS/HID extras, lower
  NimBLE use, or pause the link and buffer GPS differently).

## Session 7 (2026-12-04, local, hardware): optimized dev firmware (`firmware/test/`, branch `dev`)
- Fork branch `embedlink-dev` (on `embedlink` a2914ca7): `5367997a` + `18fd4623`, exported to `test/patches/`
  (verified: `git am` on `embedlink` gives the identical tree). Build: `test/build.sh`; details and numbers in
  `test/README.md`.
- **Root cause of the "NimBLE in PSRAM doesn't work" result in session 4:** sdkconfig.h (precompiled) defines
  `CONFIG_BT_NIMBLE_MEM_ALLOC_MODE_INTERNAL`. Fixed with linker `--wrap` (el_mem.cpp): +22 KB internal RAM.
- Measured (BLE from the laptop): internal free 54.6 → 76 KB with the link up; wardriving + link + phone GPS
  6 KB / 260 B block / 12 s replies (v0.3.0) → 18–26 KB / 8–12 KB block / 0.2 s. `sh help` 51 → 14 messages.
  3 × 64 KB up/down + `sys` polling + shell loop concurrently: 0 errors.
- `wd.stop` from the phone failed (`busy`) on v0.3.0 too: Wardriving reads Back only between scan passes.
  menuEscape now presses for up to ~9 s; measured `wd.stop` ok in 4.2 s.
- **Gotcha (cost hours):** the merged image (0x0) overwrites NVS, so every flash of it **deletes all Bluetooth
  bonds**. Bonded centrals then fail silently (connect timeouts). That looked like a firmware bug. Use the app-only
  image at 0x10000 for updates; after a merged flash, "Forget" the device on the phone and pair again.
- Flashed on the T-Embed: dev `18fd4623` (app-only image, policy file removed → default 7).
- After wardriving stops, internal free is back to ~57 KB but the largest block is 16 KB (was 31.7 KB):
  Wi-Fi leaves fragmentation (stock Bruce `wifiDisconnect`). Not changed.

- Round 2 (`eef8ae9b`, patch 0003): 15 ms interval while active / 30–45 ms idle (with retry: iOS answers the first
  request with HCI 0x2A transaction collision), DLE requested, packed `fs.get`/uploads, RX backlog in PSRAM,
  link-layer facts in `sys`, serial link log + health line, lab mode (`/embedlink_lab.txt`), phone-FS cache
  eviction. Laptop: round trip 60 → 30 ms, upload 14 KB/s at link speed with ≤ 732 B backlog, download 18.8 KB/s
  (laptop has no DLE/2M). **The user's iPhone is bonded and auto-connects** (Apple OUI 08:8E:DC, app sends
  `hello EmbedLink 0.1.0`): 2M PHY, DLE 251, MTU 247, 15 ms active / 45 ms idle, 71 KB internal free with ANCS.
- Overnight: `firmware/logs/serial-night.log` (serial logger, gitignored) records the iPhone session + any crash.

- Round 3 (`e75f029d`, patch 0004): link starts before the boot animation (phone back ~5 s before the main
  menu); jobs gated until Bruce is ready. Dev web flasher writes 3 parts (NVS untouched → bonds survive updates).

- Round 4 (patches 0005–0007): the link logs its RAM cost at start (131.5 → 87.9 KB internal: **43.6 KB**), so
  the resume threshold after BLE/WiFi menus drops 90 → 76 KB (same headroom; 90 KB with policy 0). Notification
  retry budget 40 → 160 ms (three 45 ms idle events). Knob/shutter HID reports keep the 15 ms interval. App:
  packed writes (`WritePacker`), real version in `hello`. Wi-Fi menu pause → resume checked with Bruce's serial
  `nav` command: the iPhone was back within 1 s of the resume. CI green for both (ipa 36 s build, 84 Core tests).
- Considered and left alone: freeing the ~34 KB Wi-Fi keeps after `WIFI_OFF` (lwIP/event tasks, arduino-esp32
  never frees them), moving the worker/host stacks to PSRAM (both write flash: LittleFS uploads, NVS bonds),
  BT controller config (Arduino's is already minimal: 3 activities, 30-entry dup filter), slower advertising
  after 30 s (the iPhone reconnects within 1 s now; saves ~1 % of the device's draw).

- **Promoted to main as v0.4.0 (2026-12-05):** fork `embedlink` fast-forwarded to `03b5c7eb`, `firmware/patches/`
  re-exported (14 patches, tree verified identical), `test/patches/` emptied.

### Next (firmware, dev)
1. Soak test: 45 min heavy-load soak passed (603 rounds, 0 errors, RAM flat; menu pause/resume ×6 no leak).
   Device now runs `03b5c7eb` (lab mode off, iPhone reconnected). The overnight serial log keeps the idle
   iPhone session's health lines.
2. Then promote (see `test/README.md`). The 3-part web flasher is now in `tools/build.sh` (dev branch), so main's
   flasher gets it with the merge; parts verified byte-identical to the merged image.

## Session 8 (2026-12-05, local, hardware): Wi-Fi + BLE beside the link, ANCS removed (dev, v0.5.0 candidate)
User request: "make the wifi and ble work without disconnecting it from the phone. remove phone notifications."
- **No menu pauses the link any more** (`el_hooks.cpp`). Wi-Fi runs beside it; a guard in the link worker pauses
  the link if internal RAM < 9 KB free / 3 KB block while Wi-Fi is on (`EL_WIFI_MIN_*`, `el_link.cpp`). Idle Wi-Fi a
  feature left on (Bruce keeps the STA up after a scan) is switched off when the user goes back to the main menu.
- **BLE features share the link's NimBLE stack** (`el_share.cpp`): linker `--wrap` of `NimBLEDevice::init` and
  `::deinit` (mangled names in the board ini). `EMBEDLINK_BLE_SHARE()` (hook in `ble_common.cpp` BLE Scan,
  `ble_spam.cpp` iBeacon + spam advertiser) makes the next init a no-op on the running stack and turns the
  feature's deinit into "restore the link": scan stopped/cleared, public address, TX power, advertising data
  rebuilt (`advSetup`), advertising restarted if not connected. Any other stock init/deinit with the link up pauses
  the link (`pauseForStock`, held until the menu is left). `onConnect` refuses a second central (and any while
  shared: spam advertises connectable).
- **`radioHasMemForBle()`** (`core/radio_mem.h`) calls `EMBEDLINK_BLE_GATE()`: shared → go; otherwise the link
  pauses and, with NimBLE pools in PSRAM, the link's own room check (76 KB free, 24 KB block) replaces Bruce's
  48 KB-block rule (a whole stack + HID server starts fine in a 26 KB block). Without it BLE Keyboard failed with
  "Low RAM" after any Wi-Fi use (Wi-Fi's first start keeps ~19 KB internal for good, stable over cycles).
- **Bluetooth MAC**: iBeacon / BLE Spam set a random BT MAC until reboot, so the link came back under another
  address and the bonded iPhone didn't reconnect. The factory BT MAC is remembered at boot and restored before
  every link start and after a shared feature (`restoreBtMac`).
- **ANCS removed**: `el_ancs.cpp` keeps AMS + CTS only; iPhone › Notifications, `appNotifications`, `ancs` cap,
  svc row removed. Hello caps gain `radioshare` (the app uses it to know Wi-Fi/BLE keep the link).
- Hardware results with the iPhone linked (serial `option N` / `nav`):
  - WiFi › Connect to Wifi (scan): link stays, 24 KB internal free during the scan.
  - BLE Scan, iBeacon, BLE Spam (Windows Swift Pair; laptop saw 443 fake devices): link stays, settings restored,
    iPhone stays connected afterwards.
  - BLE Keyboard / Media Cmds: link pauses when the feature starts, resumes on exit (iPhone back in ~1 s); BLE
    Keyboard works after Wi-Fi use now.
  - Evil Portal: AP + web server leave ~9 KB with the link, so the guard paused the link (no crash); portal
    worked ("Free Wifi" AP visible). Resume after the portal: see next steps.
- Known log noise: `E NimBLEAdvertising: ble_gap_adv_set_data: 30` once per pause (harmless).

### Next (firmware, Session 8)
1. Check that the link resumes after Evil Portal (new "link waits for RAM" log says why if not).
2. Commit on `embedlink-dev`, `test/build.sh --export`, push `dev`; release v0.5.0 when the user asks.

## Session 9 (2026-12-17, local, no hardware attached): v0.14.0
- **New flash layout** `custom_16Mb_embedlink.csv`: nvs, otadata 0xE000, ota_0 0x10000 (5 MB), ota_1 0x510000 (5 MB),
  LittleFS 0xA10000 (5.9 MB), coredump. One USB flash of the merged bin is needed (wipes LittleFS + bonds).
- `el_ota.cpp`: firmware update over the link (`ota.*`, windowed acks + nack, SHA-256, rollback via
  `verifyRollbackLater()`: confirmed on the phone's hello or after 3 min uptime) and **Find LilyGO** (`findme`:
  siren at full volume + LED ring, overlay drawn from `menuTick`, knob stops it, volume restored).
- **RF › Chat** (`src/modules/rf/rfchat/`, standalone, copy in `../rfchat/` with README + patch): CC1101 packet mode,
  AES-128-CTR + 4-byte HMAC tag, PBKDF2 key, per-fragment ack/resend, presence pings. Everything on the UI thread
  (CC1101 shares the TFT SPI bus). Phone bridge `el_rfchat.cpp` (`rfchat.*`, cap `rfchat`).
- `build.sh`: size check against ota_0; also writes `otadata-blank-0xE000.bin` for app-only flashes.
- Build: SUCCESS, app **4,783,088 B of 5,242,880 (91 %)**.
- **Verify on hardware:** USB flash of the merged bin → boots ota_0; app Update sends to ota_1 and reboots; a bad
  image rolls back; findme volume/LEDs/knob stop; RF Chat between two devices (range, acks, keyboard while a
  message arrives, 433/868/915 antenna switch), RF Chat from the phone.

## Session 9b (2026-12-17): v0.15.0
- `el_nfcx.cpp`: RFID › **Upgraded NFC/RFID** (Card analyzer: InListPassiveTarget A / FeliCa / B / Jewel + GET_VERSION;
  Read card: own MIFARE Classic dictionary loop per sector, UL/NTAG pages + READ_SIG, Flipper `.nfc` v4 writer;
  **NFC Card**: own T4T responder (CC + NDEF ≤ 500 B), on screen or in the background from `menuTick` with the
  PN532 IRQ pin, paused inside RFID/Others/JS and while the phone's nfc jobs run (`nfcJobBegin/End` mutex)).
- `el_drop.cpp`: iPhone › **USB Drop**: virtual read-only FAT16 (16 MB, LFN) over `/embedlink/drop`, TinyUSB MSC,
  watcher task re-presents the media when the folder changes. `fs.put` allows 4 MB in that folder.
- `el_look.cpp`: palette variables + `cfg.set theme`. Boot screen = Bruce's own `/boot.jpg` (app-side only).
- **Verify on hardware:** analyzer on Classic/NTAG/bank card/FeliCa/125 kHz fob; Read card dump loads on a Flipper;
  NFC Card read by an iPhone and an Android (on screen and background; menus stay smooth; battery cost);
  USB Drop on Windows/macOS/Linux (names, sizes, refresh after a new file); themes; boot.jpg.

## Untested on hardware (check after flashing)
- Boot, stock menus unchanged, **iPhone** entry before Config; LittleFS formats on first boot after erase.
- Pairing (encrypted TX subscribe), app hello/cfg/fs.ls, Terminal `sh`.
- HID volume knob / camera shutter, AMS, CTS clock (ANCS removed in v0.5.0).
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
- `src/main.cpp` (include + `EMBEDLINK_BOOT()` after serial cmds task); dev adds `EMBEDLINK_EARLY_BOOT()` after `_late_setup_gpio()`
- `src/core/main_menu.h`, `src/core/main_menu.cpp` (iPhone entry before Config; menu enter/exit hooks)
- `src/core/settings.cpp` (Toggle BLE API pauses/resumes link)
- `src/core/radio_mem.h` (`EMBEDLINK_BLE_GATE()` in `radioHasMemForBle`), `src/modules/ble/ble_common.cpp`, `src/modules/ble/ble_spam.cpp` (`EMBEDLINK_BLE_SHARE()`); board ini `--wrap` of `NimBLEDevice::init/deinit` (v0.5)
- `src/core/display.cpp` (dim mode: `wakeUpScreen()` bypass; `loopOptions()` heartbeat for phone remote menus)
- `src/core/menu_items/FileMenu.cpp` (Files › iPhone)
- `src/core/menu_items/GpsMenu.cpp` (GPS › Config › GPS Source)
- (Session 5 touched only `src/modules/iphone/`.)
- `src/modules/gps/wardriving.h`, `wardriving.cpp`, `gps_tracker.h` (GPS serial shim, keep BLE, wd.net, wd.state)
- `src/modules/ir/ir_read.cpp` (save prompt), `src/modules/ir/custom_ir.cpp` (iPhone source)
- `src/modules/rf/rf_scan.cpp`, `src/modules/rf/save.cpp` (save prompt), `src/modules/rf/rf_send.cpp` (iPhone source)
- `src/modules/rfid/PN532.cpp` (save prompt + load source prompt)
- `src/modules/badusb_ble/ducky_typer.cpp` (iPhone source + materialize), `src/modules/bjs_interpreter/interpreter.cpp` (iPhone source)
- `custom_16Mb_embedlink.csv` (new file, Bruce root; v0.14: two OTA slots)
- `src/core/menu_items/RFMenu.cpp` (v0.14: RF › Chat entry before Config, user-approved addition)
- `src/core/menu_items/RFIDMenu.cpp` (v0.15: Upgraded NFC/RFID entry before Config, user-approved addition)

## Build status
- **Baseline (stock Bruce 2b6ba4d):** firmware.bin 4,577,456 B (98.4 % of stock 0x470000 factory). RAM 129,760 B.
- **EmbedLink (`4b2be709`, 2026-12-04):** SUCCESS (~21 min full build). firmware.bin **4,670,656 B of 5,242,880 B (89 %)**
  in `custom_16Mb_embedlink.csv`. RAM 131,024 B / 327,680 B (40.0 %).
  Merged `webflasher/firmware/Bruce-EmbedLink-lilygo-t-embed-cc1101.bin` 4,736,192 B,
  sha256 `3cd46918896f8c33e7693ed536f6b59054ee4683687b7adc3f4abd490c82aa74`.
  Verified: bootloader + app checksums/hashes valid (esptool image-info), partition table in the image is the
  EmbedLink one, app bytes in the merged image == firmware.bin.

## Session 9 (2026-12-05, local, hardware): v0.6 full remote control + WebUI removed (dev)
User request: every Bruce option runnable from the app with no device navigation; keep the BLE link
alive during Wi-Fi/BLE ops with an explicit STOP; import custom Evil Portal HTML + pick template;
import/manage custom BLE lists; remove the WebUI entirely. Decision: build it all on dev, ONE release
at the end; remove the WebUI fully.

Done (fork `embedlink-dev`, exported to `firmware/test/patches/`, 2 patches):
- **WebUI removed entirely** (patch 0001). Deleted `src/core/wifi/webInterface.cpp`; `webInterface.h` is now
  a stub with a no-op `cleanlyStopWebUiForWiFiFeature()`. Removed every entry point: Files › WebUI, the WebUI
  startup app, the `webui` serial command, `set webUI` creds, the status-bar WebUI icon, `isWebUIActive`
  (globals.h), the System Monitor "WebUI" svc row, the boot-banner "Connect to the WebUI" tip. Evil Portal's
  own captive server is untouched. Vestigial BruceConfig webUI creds/session storage left in place to keep the
  config-file format stable. Frees ~41 KB flash + ~1.5 KB RAM.
- **Full remote control** (patch 0002), all behind the new `ctrl` hello cap, backward compatible:
  - `sh stop` = universal STOP (menuEscape; keeps the link for Wi-Fi + stack-sharing BLE).
  - Evil Portal custom template: cfg `portal.template` (file under /portals, persisted in /embedlink.json);
    `EvilPortal::setup()` auto-loads /portals/<name> via `EMBEDLINK_PORTAL_TEMPLATE()` and skips the picker.
  - Beacon SPAM custom SSIDs: BeaconMode 3 uses /embedlink_ssids.txt if present, skipping the picker.
  - BLE-spam names: `blespam.names` / `blespam.names.set` read/write Bruce NVS (bs_sp, bs_bn) via EL wrappers
    in ble_spam.cpp (max 32, <=29 B).
  - `cfg.get` returns `portal.template` + `beacon.listPresent`.

Build: SUCCESS, image 4,631,679 B (88% of the 5 MB app partition), RAM 129,448 B.
Flashed app-only (0x10000, bonds kept) and verified on hardware: boots; stock menus intact with iPhone
before Config; WebUI gone from `loader list` and `help`.

Touched upstream files this session: src/core/wifi/webInterface.{cpp(deleted),h}, src/core/menu_items/FileMenu.cpp,
src/core/startup_app.cpp, src/core/serial_commands/{wifi,util,settings}_commands.cpp, src/core/display.cpp,
src/main.cpp, include/globals.h, src/modules/wifi/evil_portal.cpp, src/modules/wifi/wifi_atks.cpp,
src/modules/ble/ble_spam.cpp, src/modules/iphone/embedlink_hooks.h.

### Next (firmware, Session 9)
1. Verify the new BLE features end-to-end with the iOS app: `stop`, portal.template + custom HTML, beacon
   SSID list, blespam.names get/set. (Firmware side compiles + flashes; app UI built by CI.)
2. At the end (one release): promote embedlink-dev → embedlink, re-export firmware/patches/ from 2b6ba4d4,
   empty test/patches/, merge dev → main, release v0.6.0.

## Session 10 (2026-12-06, local, hardware): v0.7 — restricted STOP-only link + native WPS Pixie-Dust tab (dev)
User request: during Evil Portal, don't drop the BLE link — keep it alive but limited so the T-Embed only
accepts a STOP; add the ../pixielab WPS Pixie-Dust auditor into Bruce as a new top-level tab (like WiFi/BLE);
plus iOS cleanups and showing firmware/app versions (done app-side, see ios/PROGRESS).

Done (fork `embedlink-dev`, exported to `firmware/test/patches/`, 1 patch, commit 92bdeff3):
- **Restricted (STOP-only) link** (el_link.cpp / el_proto.cpp). Under the Wi-Fi RAM floor, if a phone-launched
  Evil Portal is active (`activePortalSsid()`), the link now enters `enterRestricted()` — stays connected but
  `dispatch()` accepts only `portal.stop` / `reboot` / `hello` / `cfg.get` / `sh stop`; everything else gets
  `err busy`. Only below a new hard floor (EL_WIFI_CRIT_FREE 4 KB / EL_WIFI_CRIT_BLOCK 1.5 KB) does it still
  `pauseForStock` (tear the stack down) to avoid OOM. New device→phone `link.limited {on,ssid}` event +
  `restricted` on `portal.state`. Exits restricted when the portal's Wi-Fi goes down.
- **Native WPS Pixie-Dust** tab. Ported pixielab's engine into `src/modules/wifi/pixie/` (wps_crypto.c,
  pixie.c, wps_reg.c + headers), adapted to Bruce's classic mbedTLS (includes `mbedtls/{bignum,aes,md}.h`, PSA
  init now non-fatal) and renamed `wps_kdf`/`wps_derive_keys` → `px_wps_*` to avoid a libwpa_supplicant clash.
  Bruce's existing raw-TX sanity override (wifi_atks.cpp + patch.py weaken) is reused — no rawtx component.
  New `src/modules/wifi/wps_pixie.cpp` UI (scan → pick target → run audit on a 24 KB task → VULNERABLE/PSK or
  NOT) and new top-level `PixieMenu` (src/core/menu_items/PixieMenu.{h,cpp}) inserted after WiFi in main_menu.
- EMBEDLINK_VERSION 0.1.0 → 0.7.0 (was stale; this is the fw string the app shows).

Build: SUCCESS, app 4,651,216 B (88% of the 5 MB partition; pixie added ~17 KB since mbedTLS + BruceWifite are
already linked). RAM dram0 69.96%.
Flashed app-only (0x10000, bonds kept) and verified on hardware: clean boot (setup-start → setup-end →
first-mainMenu, no panic), BLE link reconnected to its bond, encrypted. The main menu built with the Pixie tab
present (reaching first-mainMenu proves the carousel + PixieMenu constructed OK).

Touched upstream files this session: src/core/main_menu.{h,cpp} (register pixieMenu), src/modules/iphone/
{el_link.cpp,el_proto.cpp,el_internal.h,embedlink.h}. New (ours): src/core/menu_items/PixieMenu.{h,cpp},
src/modules/wifi/wps_pixie.{h,cpp}, src/modules/wifi/pixie/*.

### Next (firmware, Session 10)
1. Verify on hardware against a real WPS AP: the Pixie audit end-to-end (auth → assoc → M1..M7, VULNERABLE/PSK).
   Only `zero nonce` mode was ever proven on the pixielab firmware; the rest are untested. Confirm the restricted
   link during Evil Portal with the iPhone (watch for `link.limited`, that STOP still works, no disconnect).
2. At the end (one release, with all of v0.6.x + v0.7 scope): promote embedlink-dev → embedlink, re-export
   firmware/patches/ from 2b6ba4d4, empty test/patches/, merge dev → main, release v0.7.0.

### Promoted (2026-12-06): v0.7.0 → main
Fast-forwarded fork `embedlink` to `embedlink-dev` (92bdeff3), re-exported firmware/patches/ from 2b6ba4d4
(now 20 patches; 0001–0019 differ only in the [PATCH n/20] count), emptied firmware/test/patches/. Merged
dev → main (fast-forward) and cut the v0.7.0 GitHub pre-release. CI (release:published) builds + attaches the
.ipa and the merged firmware bin. Still to verify on hardware: the Pixie audit against a real WPS AP and the
restricted link during Evil Portal with the iPhone.

## Session 11 (2026-12-06, local, hardware): v0.7.1 — Evil Portal fully releases the link; Pixie moved
User, after hardware-testing v0.7.0: for Evil Portal, DON'T keep the link (restricted was a half-measure) —
fully disconnect to free max RAM (the custom template didn't load and the AP took ages). Free RAM as soon as an
operation stops (saw 213 KB PSRAM still used after stopping the portal). Move Pixie between Wire Tools and iPhone.

Done (fork embedlink-dev aafd9198 → test/patches, built + flashed app-only + boot-verified):
- **Evil Portal full teardown.** jobPortal (portal.start) now: tells the phone (portal.state released:true),
  replies ok, waits ~250 ms to flush, then requestPortalRelease() — the link task pauseForStock()'s the whole
  NimBLE stack (frees ~44 KB internal + the link's PSRAM) BEFORE the EvilPortal ctor loads the template and
  starts the AP. Held down until the portal exits; onMenuExit() resumes it and the phone reconnects. hello()
  now emits portal.state(off) on (re)connect so the app clears the banner; portalState(off) also forgets the
  phone's AP name on any stop path (on-device ESC included).
- Removed v0.7.0 restricted/STOP-only mode (enterRestricted/exitRestricted, EL_WIFI_CRIT_*). linkRestricted()
  kept (always false) for protocol compat; linkLimited() now unused (harmless).
- evil_portal.cpp beginAP(): the blind 3 s settle → 1 s for a phone-launched portal (EMBEDLINK_PORTAL_SSID set);
  stock on-device timing unchanged.
- main_menu.cpp: Pixie tab moved from after WiFi to between Wire Tools and iPhone.
- EMBEDLINK_VERSION 0.7.1.

Measured on hardware: build 4,650,816 B (88% of partition, ~400 B smaller than v0.7.0), clean boot
(setup→first-mainMenu, no panic), link reconnected bonded+encrypted. Idle PSRAM ~26 KB used — so the 213 KB the
user saw was portal-time (v0.7.0 kept the link alive, restricted, the whole time); with the full teardown there
is no link up during the portal to accumulate it.

Touched upstream this session: src/core/main_menu.cpp (Pixie position), src/modules/wifi/evil_portal.cpp
(1 s settle for headless). iphone module: el_link.cpp, el_proto.cpp, embedlink.h.

### Next (firmware, Session 11)
1. Verify WITH THE PHONE: start Evil Portal → link drops (Home banner "released"), custom template loads, AP
   starts fast; watch System Monitor PSRAM drop during the portal; stop on the device → phone reconnects and
   the banner clears. Still to verify: the Pixie audit against a real WPS AP (zero-nonce only proven).
2. Promote + release v0.7.1 on the user's word (notes in release-notes/v0.7.1.md).

### Promoted (2026-12-06): v0.7.1 → main
Fast-forwarded fork `embedlink` to `embedlink-dev` (aafd9198), re-exported firmware/patches/ from 2b6ba4d4 (now
21 patches; 0001–0020 differ only in the [PATCH n/21] count), emptied firmware/test/patches/. Merged dev → main
(fast-forward) and cut the v0.7.1 GitHub pre-release. Evil Portal full BLE teardown (was v0.7.0 restricted),
Pixie moved between Wire Tools and iPhone, app 0.7.1. Firmware flashed + boot-verified; portal behaviour to be
confirmed with the phone.

## Session 12 (2026-12-12, local, no hardware attached): v0.10 USB cable link (dev)
- **What:** the phone link over a cable. The iPhone (Lightning to USB Camera Adapter + USB-A→USB-C cable) hosts
  the T-Embed as a USB MIDI device "EmbedLink"; JSON Lines travel in SysEx (PROTOCOL.md, 2026-12-12 entry).
- Fork `embedlink-dev` commit "EmbedLink v0.10 (dev)…", exported to `firmware/test/patches/0001-…`.
  - `el_usb.cpp` (new): TinyUSB MIDI interface via `tinyusb_enable_interface` (no core USBMIDI lib), SysEx
    7-bit codec, RX task, unplug detection in `usbTick()`, BQ25896 input limit 100 mA re-applied after mount.
  - `el_link.cpp`: separate USB RX buffer, each line tagged with its source; `hello` picks the TX route
    (`helloFrom`); `linkReady()`/`ensureLink()` true while cable-routed; BLE drop doesn't call onLinkDown then.
  - Phone Link › options: **USB cable link** (until reboot), **USB cable at boot: ON/OFF** (`usbBoot`).
  - Touched upstream: `src/hal/power/pmic.{h,cpp}` (+`hal_pmic_set_input_current_limit`, `// EmbedLink:`).
- Build: `test/build.sh` OK, app 4,655,584 B (88 %). **Not flashed.**
- **Verify on hardware:** iPhone shows no "accessory uses too much power" (else try the USB 3 camera adapter
  with a charger in its Lightning port); app Home says "Connected · USB cable"; file transfer speed vs BLE;
  unplug → back to Bluetooth; USB cable at boot; BadUSB after cable link says reboot; screen-lock behaviour.

## Session 13 (2026-12-12): v0.11 pixel release

Done (on `embedlink-dev`, then promoted to `embedlink` for the v0.11.0 release):
- `el_hid.cpp`: Phone Keyboard (USB HID keyboard + mouse for a computer, `hid` / `hid.run` / `hid.stop`, payloads via
  Bruce's `key_input`), Scroll Wheel (knob → wheel, OK → double click) over the cable's USB mouse (added next to MIDI in
  `usbStart`) or the link's BLE HID mouse (report ID 2 added to `HID_MAP`).
- `el_look.cpp`: pixel look (`applyLook`), List main menu renderer, lock screen + 4-digit safe with open/shake
  animations, boot lock, `scr` screen mirror (tft draw log, base64). iPhone menu: Phone Keyboard, Scroll Wheel,
  Lock & Look. Config: `look`, `lockOn`, `lockCode`.
- Touched upstream files (all `// EmbedLink:` hooks): `core/config.h` (MAIN_MENU_LIST), `core/config.cpp` (clamp),
  `core/settings.cpp` (Menu Layout › List), `core/main_menu.cpp` (list renderer), `core/display.cpp` (main-menu Back
  hook, no status bar over the list).
- Verify on hardware: lock/safe flow and animation timing, list menu icons at 18 px, Phone Keyboard on a PC/Mac,
  payload run + stop, Scroll Wheel over BLE (AssistiveTouch) and over the cable, Screen tab frame rate.

## Session 14 (2026-12-13): v0.12.0 / v0.12.1, cable link without an adapter

- **Done:** T-Embed as USB host for a plain Lightning/USB-C cable (`el_usbhost.cpp`): OTG 5 V, IDF USB host,
  config 3 picked via `-Wl,--wrap=usbh_dev_submit_ctrl_urb`, usbmux v2 + TCP-like connection to the app on
  127.0.0.1:62790, lockdown 62078 probe. Charging cap (`hal_pmic_set_boost_limit`, upstream hook in
  `hal/power/pmic.*`), 20% cut-off, Charge iPhone screen, ⚡ in the pixel status bar (`EMBEDLINK_BATT_TEXT` hook in
  `core/display.cpp` drawBatteryStatus), Back = lock screen reads GPIO 6 directly (dimmed-screen wake ate EscPress).
  Screen mirror `scr` sliced with CRC (4 KB line limit).
- **Verified on hardware:** iPhone enumerates (05AC:12A8), config 3, usbmux v2 answers, lockdown SYN-ACK, app
  connection carried 1.5 KB in / 7.3 KB out.
- **Open:** the app connection drops after the first exchange (screen now shows "Last drop" + link count; get a
  photo + the app's Home activity list). Lock screen fix and bolt not yet confirmed by the user.
- Touched upstream files added: `src/hal/power/pmic.{h,cpp}` (boost limit), `src/core/display.cpp`
  (battery text hook), board ini (`--wrap=usbh_dev_submit_ctrl_urb`).

## Session 15 (2026-12-13): v0.12.2 → v0.13.3, antenna mode over the cable

- v0.12.2: usbmux data segments with a plain ACK (the iPhone reset PSH segments). User confirmed: links stay at 1.
- v0.13.0 antenna mode (`el_cable.cpp`): while `usbLinked()`, Bruce runs headless (`tft.setSleepMode(true)`, its
  draws only go to the tft log) and the screen shows a pixel scene; on unplug the screen is handed back
  (`EMBEDLINK_WANTS_REDRAW` in loopOptions, or the log is replayed). Evil Portal keeps the cable link. `scr.text`.
- v0.13.1: logger fix (drawString paused logging and never re-armed it while sleeping, so headless screens logged
  nothing: "it just sits there"), log 192 entries on EmbedLink builds, `print()` advances the cursor while
  sleeping, Bruce's keyboard()/hex/num prompts go to the phone (`prompt` / `prompt.answer`, EMBEDLINK_KEYBOARD hook
  in mykeyboard.cpp). Flashed + hash verified.
- v0.13.3: USB port ownership. `-Wl,--wrap=_ZN6ESPUSB5beginEv`: every USB.begin() claims the port; host mode with
  nothing plugged in is stopped cleanly (`hostStop`: tasks exit, transfers/client freed, `usb_host_uninstall`,
  OTG off), with an iPhone plugged in the feature is refused with a message. After keyboard mode, "iPhone cable"
  offers a reboot straight into host mode (RTC_NOINIT flag, `bootIntoCable`). Pushed screen `scr.sub`/`scr.f`.
- **Verify on hardware:** Phone Keyboard after a cable session without rebooting (host stop → TinyUSB start);
  BadUSB the same; reboot-into-cable; pushed screen frame rate; prompts; screen hand-back on unplug.
- Touched upstream files added: `include/tftLogger.h` (192 entries), `src/core/tftLogger/tftLogger.cpp` (re-arm
  logging + cursor while sleeping), `src/core/mykeyboard.cpp` (keyboard hook), `src/core/display.cpp` (redraw hook),
  board ini (`--wrap=_ZN6ESPUSB5beginEv`).

## Session 16 (2026-12-21, local, hardware): v0.15.0 flashed

- Full `erase-flash` + `write-flash 0x0` of the merged v0.15.0 image (fork `0cd08f93`, sha256 `09b52c73…`), hash
  verified. First time the two-slot layout (v0.14+) is on the device.
- Checked over serial: boots from flash without a crash; first boot formats the blank LittleFS (one "Corrupted dir
  pair" / "mount failed" error is expected), later boots mount it; mkdir / list / rmdir OK; link advertises.
- The iPhone connected and dropped in a loop (reason 0x213) on the first boot. Probably its old bond: Forget the
  T-Embed on the iPhone and pair again. Not confirmed yet.
- **Flashing gotcha:** after knob + reset (forced download mode), esptool's normal reset leaves the chip in
  "waiting for download". Boot it with `esptool.py ... --after watchdog-reset read-mac`, or tap reset.
- Stock Bruce's serial `storage free littlefs` prints garbage sizes (same number three times); file is unmodified
  upstream code.
- **Still to verify on hardware:** everything listed under Sessions 9 and 9b (Bluetooth update, Find T-Embed, RF Chat,
  NFC analyzer / card, USB Drop, themes, boot screen).

## Session 17 (2026-12-21/22, local, hardware): v0.16.0 EmbedLink look on the panel + optimization pass

**Look** (`el_canvas.h` drawing code without Arduino, `el_ui.cpp` glue, `el_font.h` Pixelify Sans, `el_icons.h`)
- Frames are composed in PSRAM (2 x 109 KB) and pushed whole: tile main menu (Carousel), rows with icons (List), lists,
  status bar, messages, progress, 1 s boot splash. Pixel look + landscape only; Grid and the stock look are Bruce's.
- `tools/ui_preview.cpp` renders every screen on a PC from the same code. Look at those images before flashing.
- The phone mirror reads Bruce's draw log, not pixels, so each finished frame also logs a few rects and strings with
  the panel muted (`tft.getSleepMode()` is new in `tftLogger.h`). The log stays paused after a bare `fillScreen()`, so
  `LogArm` re-arms it first; without that the mirror went blank after leaving a submenu.
- One-time switch: `uiRev` in `/embedlink.json` moves existing pixel-look installs from List to Carousel once.

**Optimization**
- `heap_caps_malloc_extmem_enable(1024)` right after `psramInit()`: plain mallocs above 1 KB go to PSRAM. 256 B gave
  1 KB more free RAM but doubled file times (LittleFS's 512 B caches moved too).
- Static buffers out of internal RAM: NetCut device table, RF stream allocation table, OTA chunk buffer.
- SD: after one failed full mount, later tries first send CMD0 (~2 ms). `ToggleSDCard()` always does the full try. No
  SD card here, so **finding a real card after a failed first try is untested**.
- Link: 15 ms interval is requested after encryption instead of inside `onConnect` (collided with iOS, status 554).
- Bug fixed: serial `display dump` needed >= 12 KB of an 8 KB stack since the log grew to 192 entries.
- `flto_prep.py`: link-time optimization on up to 3 cores (build 6:44 -> 4:48).
- Radios checked, nothing to gain in software: CC1101 at max power with the right antenna path per band, Wi-Fi at the
  20 dBm default. BLE left at 9 dBm.

| | v0.15.0 | v0.16.0 |
|---|---|---|
| Reset to main menu | 8.59 s | 2.68 s |
| Free internal RAM at the main menu | 59,767 B | 70,091 B |
| Largest internal block | 29,684 B | 31,732 B |
| Saving a setting (no SD card) | 681 ms | 61 ms |
| Listing / copying files | 23 to 79 ms / ~120 to 140 ms | same (drifts with LittleFS's journal, not with the build) |
| Main menu slide | (redrawn in place) | ~52 fps (6 frames in 115 ms) |
| App size | 4,823,440 B | 4,838,528 B (92 % of the slot) |

**New hooks in upstream files:** `include/tftLogger.h`, `src/main.cpp`, `src/core/display.cpp` (displayRedStripe,
loopOptions, progressHandler, drawStatusBar), `src/core/main_menu.cpp`, `src/core/sd_functions.cpp`,
`src/core/serial_commands/util_commands.cpp`, `src/modules/wifi/netcut.cpp`,
`src/modules/rf/protocols/rf_stream_memory.c`.

**Test notes:** serial `storage md5` / `read` on a file over 4 KB shows "File is too big" on the screen and waits for a
knob press, so the console looks dead until then (stock Bruce). Don't mistake it for a hang. `serialDevice->printf` over
USB prints garbage numbers (`storage free`, `display dump`): `USBSerial::vprintf` passes its `va_list` to `printf`. Stock
bug, left alone; the phone link has its own class.

**Verified on the T-Embed:** boots clean, 11 submenus open and close, error box, mirror log of main menu / list / box,
laptop pairing (encrypted after 0.75 s, 15 ms interval granted on the first request). **Not verified:** how it looks to
the eye on the panel, knob feel, the iPhone link and its live screen, themes, Bluetooth update, a real SD card.
