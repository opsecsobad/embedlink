# Firmware progress

## Status (SAVED AND STOPPED, 2026-12-04)
- **Upstream base:** BruceDevices/firmware `2b6ba4d4` ("1.17", = main HEAD at clone time). Branch `embedlink` in `firmware/bruce`, last commit `4213574c` "EmbedLink: iPhone add-on (WIP, not yet compiled)".
- Repo-local git identity set (`EmbedLink agent <embedlink@localhost>`); push URL of `origin` set to `no-push-configured` on purpose.
- **PlatformIO:** venv at `firmware/.venv` (PlatformIO Core 6.2.0, Python 3.14).
- **BLE stack:** NimBLE-Arduino 2.5.1 (not Bluedroid). Stock "Toggle BLE API" (`src/modules/ble_api`) already uses the Nordic UART UUIDs as a raw-text CLI; our link uses the same UUIDs with JSON Lines and still runs non-JSON lines as CLI lines (compat).

## Done
- Milestone 1: baseline build OK (numbers below).
- Code written (all milestones 2-7) but **never compiled yet**:
  - `src/modules/iphone/`: `embedlink.h` (public API), `el_internal.h`, `embedlink_hooks.h` (macros, empty without EMBEDLINK),
    `el_link.cpp` (NimBLE server, NUS, HID consumer, bonding, RX worker task + job task, request/reply, pause/resume),
    `el_proto.cpp` (hello, time.sync, cfg, fs.put/get/ls/rm, ir/sub/nfc jobs, status, leash),
    `el_shell.cpp` (sh → Bruce serialCli with captured output + Linux aliases),
    `el_ancs.cpp` (ANCS/AMS/CTS client), `el_phonefs.cpp` (PhoneFS + TeeFS fs::FS, save/source prompts, Custom IR from phone, materialize),
    `el_gps.{h,cpp}` (EmbedLinkGpsSerial NMEA shim, wd.net), `el_finder.cpp`, `el_misc.cpp` (viz frames, alarm), `el_apps.{h,cpp}` (iPhone screens), `el_hooks.cpp` (menu enter/exit).
  - `src/core/menu_items/IPhoneMenu.{h,cpp}`.
  - `webflasher/index.html` (ESP Web Tools 10.1.1, dark/orange), `tools/build.sh` (build → copies Bruce's merged bin → `webflasher/firmware/Bruce-EmbedLink-lilygo-t-embed-cc1101.bin` + writes `manifest.json`; `--serve` serves on :8000).
  - PROTOCOL.md: appended "Proposed changes" entry 2026-12-04 (items 1-11). NOTE item 10 mentions `wd.state`, which is not emitted yet (only `wd.net`): either add a wd.state hook or reword.

## In progress / background state at stop
- The first EmbedLink build (`logs/build1.log`) was **stopped** at save time, before it got to our sources. Nothing is running in the background. Flags changed, so the next build recompiles everything (~20 min).

## Exact next steps (resume here)
1. `cd firmware/bruce && ../.venv/bin/pio run -e lilygo-t-embed-cc1101 > ../logs/build2.log 2>&1` (background), then fix compile errors: `grep -n "error:" ../logs/build2.log`.
   Suspects: `tft.drawString` in el_apps.cpp (Visualizer footer), `FileAccess` access to `File::_p`, Option ctor overloads in GpsMenu hook, `EmbedLinkGpsSerial::begin` arg types (gps_bus.rx/tx types), `bleNotifyRetry` signature, `NimBLEDevice::setPower(9)`.
2. **Check flash size**: baseline leaves only ~75 KB in the 0x470000 factory partition. If the add-on doesn't fit: trim (already `#pragma GCC optimize("Os")` in our files) or, last resort, an EmbedLink partition CSV with a bigger app (moves LittleFS → data loss on flash; document it).
3. Commit "builds", update this file (sizes).
4. `tools/build.sh --no-build`, then `python3 -m http.server` in `webflasher/` (background) and check the page loads (curl / browser pane).
5. Optional polish: `wd.state` hook in wardriving, status-bar phone indicator, phone `wd.start`.
6. Final report.

## Blockers
None (only time).

## Touched upstream files (all minimal `// EmbedLink:` hooks, guarded)
- `boards/lilygo-t-embed-cc1101/lilygo-t-embed-cc1101.ini` (`-DEMBEDLINK=1`)
- `src/main.cpp` (include + `EMBEDLINK_BOOT()` after serial cmds task)
- `src/core/main_menu.h`, `src/core/main_menu.cpp` (iPhone entry before Config; menu enter/exit hooks)
- `src/core/settings.cpp` (Toggle BLE API pauses/resumes link)
- `src/core/menu_items/FileMenu.cpp` (Files › iPhone)
- `src/core/menu_items/GpsMenu.cpp` (GPS › Config › GPS Source)
- `src/modules/gps/wardriving.h`, `wardriving.cpp`, `gps_tracker.h` (GPS serial shim, keep BLE, wd.net)
- `src/modules/ir/ir_read.cpp` (save prompt), `src/modules/ir/custom_ir.cpp` (iPhone source)
- `src/modules/rf/rf_scan.cpp`, `src/modules/rf/save.cpp` (save prompt), `src/modules/rf/rf_send.cpp` (iPhone source)
- `src/modules/rfid/PN532.cpp` (save prompt + load source prompt)
- `src/modules/badusb_ble/ducky_typer.cpp` (iPhone source + materialize), `src/modules/bjs_interpreter/interpreter.cpp` (iPhone source)

## Build status
- **Baseline (stock Bruce 2b6ba4d, env lilygo-t-embed-cc1101):** SUCCESS in 22m03s (cold: toolchain + libs download).
  - firmware.bin 4,577,456 B of the 4,653,056 B `factory` partition (`custom_16Mb.csv`, 0x470000) → **98.4 % full, ~75 KB headroom.**
  - RAM (static) 129,760 B / 327,680 B (39.6 %). Merged image `Bruce-lilygo-t-embed-cc1101.bin` 4,642,992 B (offset 0x0). Copy kept at `logs/Bruce-baseline.bin`.
- **EmbedLink build:** not yet verified (see "In progress").
