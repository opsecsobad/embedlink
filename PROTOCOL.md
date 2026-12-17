# EmbedLink BLE protocol — v0.1

Contract between the T-Embed firmware (peripheral) and the iPhone app (central). Both sides implement exactly this.
Change process: see **Proposed changes** at the bottom.

## 1. Transport

- The T-Embed advertises as `Bruce` (Bruce's configurable BLE name) and includes the EmbedLink service UUID in its advertisement or scan response.
- **EmbedLink service** = Nordic UART Service UUIDs (so generic apps like Bluefruit Connect / nRF Toolbox can test it):
  - Service `6E400001-B5A3-F393-E0A9-E50E24DCCA9E`
  - RX `6E400002-…` (phone → device, Write / Write Without Response)
  - TX `6E400003-…` (device → phone, Notify)
- Request MTU 247 and 2M PHY when available.
- **Bonding + encryption are required.** iOS only exposes AMS/CTS to bonded peers.
- Also on the same connection:
  - **HID over GATT, Consumer Control only** (Volume Up/Down, Play/Pause, Next, Previous). No keyboard report, so iOS doesn't hide the on-screen keyboard.
  - The device acts as a **GATT client** to the iPhone's **AMS** (now playing) and **CTS** (time). (ANCS notifications: removed in v0.5.0.)

## 2. Framing

- UTF-8 **JSON Lines**: one JSON object per message, terminated by `\n`. Messages longer than one ATT payload are split across writes/notifications. The receiver buffers until `\n`.
- Every message has `"t"` (type). Requests that expect an answer carry `"id"` (uint, per-sender counter). The reply echoes `"id"`.
- Generic replies: `{"t":"ok","id":N, ...extra}` / `{"t":"err","id":N,"code":"…","msg":"…"}`.
- Binary data travels base64 in `"b64"` fields, in chunks of ≤ 180 raw bytes per message.
- Unknown `"t"` → reply `err` with `code:"unknown_type"`, never crash. Unknown fields are ignored.

## 3. Session

| Dir | Message | Notes |
|---|---|---|
| P→D | `{"t":"hello","id":1,"app":"EmbedLink","ver":"0.1.0","proto":1}` | first message after subscribe |
| D→P | `{"t":"ok","id":1,"fw":"Bruce <ver>+embedlink <ver>","board":"T-Embed CC1101","proto":1,"caps":["ir","sub","nfc","bt","gps","fs","sh","viz","hid","ancs"],"fs":{"littlefs":[used,total],"sd":null}}` | |
| P→D | `{"t":"time.sync","epoch":1764800000,"tz":"Europe/Amsterdam"}` | after hello, then hourly |
| D→P | `{"t":"status","batt":87,"heap":182000,"screen":"IR Read"}` | on change, ≤ 1/s |
| P→D | `{"t":"cfg.set","id":N,"key":"storage.default","val":"device"\|"phone"\|"both"}` | also `gps.source` = `iphone`\|`module` |
| P→D | `{"t":"cfg.get","id":N}` → `ok` with `{"cfg":{…}}` | |

## 4. Shell (Terminal tab)

- P→D `{"t":"sh","id":N,"line":"ls /littlefs"}`
- D→P `{"t":"sh.out","id":N,"data":"…"}` (0..n), then `{"t":"sh.end","id":N,"code":0}`
- Built on Bruce's existing serial command interpreter, plus Linux-style aliases: `ls cat rm mkdir df free uptime uname whoami reboot clear` and the radio commands (`ir tx`, `ir rx`, `subghz rx|tx`, `nfc read`, `led`, `bt scan`, `wardrive start|stop`).

## 5. IR

- P→D `{"t":"ir.tx","id":N,"proto":"NEC","addr":"0x04","cmd":"0x08","rep":1}`. Protocols use Flipper/Bruce names (NEC, NECext, Samsung32, RC5, RC6, SIRC, …).
- P→D raw: `{"t":"ir.tx","id":N,"freq":38000,"duty":0.33,"raw":[9000,4500,560,…]}`
- P→D `{"t":"ir.rx","id":N,"timeout":10}` → D→P `{"t":"cap","kind":"ir","name":"Learned_1.ir","file":"<Flipper .ir text>","meta":"NEC a=0x20 c=0x10","save":"phone"|"both"|"none"}`
- Device-side picker needing a phone file: D→P `{"t":"ir.get","id":N,"file":"LG_TV.ir","button":"Power"}` → P→D `ok` with the signal fields (`proto/addr/cmd` or `freq/raw`).

## 6. Sub-GHz (CC1101)

- P→D `{"t":"sub.rx","id":N,"freq":433.92,"preset":"AM650","raw":false}` → D→P `{"t":"cap","kind":"sub",…,"file":"<Flipper .sub text>"}`
- P→D `{"t":"sub.tx","id":N,"path":"/littlefs/sub/Garage.sub","rep":3}` (file already on device), or upload first with `fs.put` to `psram:` and then `sub.tx` with `"path":"psram:"`. Never stream live while transmitting; BLE timing is too jittery.

## 7. NFC (PN532)

- P→D `{"t":"nfc.read","id":N}` → D→P `{"t":"cap","kind":"nfc","uid":"04:A2:…","type":"NTAG215","atqa":"00 44","sak":"00","file":"<Flipper .nfc text>",…}`
- P→D `{"t":"nfc.write","id":N,"ndef":{"uri":"https://…"}}` → `ok` when written.

## 8. Files

- Roots: `/littlefs`, `/sd` (if mounted), `psram:` (one temp buffer, up to 4 MB). The phone's own storage is addressed by the device as `iphone:`.
- P→D `{"t":"fs.ls","id":N,"path":"/littlefs/ir"}` → `ok` with `{"files":[{"name":"LG_TV.ir","size":2048,"dir":false}]}`
- Upload P→D: `{"t":"fs.put","id":N,"path":"/littlefs/ir/X.ir","size":2048,"crc32":"…"}` → `ok`, then `{"t":"fs.chunk","id":N,"seq":0,"b64":"…"}` … then `{"t":"fs.end","id":N}` → `ok`/`err crc`.
- Download P→D: `{"t":"fs.get","id":N,"path":"…"}` → D→P `fs.chunk` stream + `fs.end` with `crc32`.
- `{"t":"fs.rm","id":N,"path":"…"}`.
- Device browsing the phone (Files › iPhone, pickers): D→P `{"t":"fs.ls","id":N,"path":"iphone:/ir"}` → P→D `ok` + files. D→P `fs.get` with `iphone:` path → phone streams chunks. Device save to phone: D→P `fs.put` with `iphone:` path (same chunk flow, roles swapped).
- A `cap` message with `"save":"phone"|"both"` means the user picked that on the device. The phone stores the `file` text under the matching folder (`ir/`, `sub/`, `nfc/`).

## 9. Bluetooth finder

- P→D `{"t":"bt.scan","id":N,"dur":4}` → D→P `{"t":"adv","mac":"…","name":"AirPods Pro","rssi":-61}` (deduped, ≤ 10/s) → `ok` at end.
- P→D `{"t":"bt.track","id":N,"mac":"…"}` → D→P `{"t":"rssi","mac":"…","rssi":-58}` at ~4 Hz until `{"t":"bt.track.stop"}`.

## 10. GPS / wardriving

- While `gps.source=iphone` and the device needs GPS: D→P `{"t":"gps.want","on":true}`; the phone then sends at 1 Hz `{"t":"gps","lat":52.37,"lon":4.89,"alt":4,"acc":4.0,"spd":1.2,"ts":1764800000}` until `{"t":"gps.want","on":false}`.
- D→P per new network `{"t":"wd.net","bssid":"…","ssid":"…","sec":"WPA2","ch":6,"rssi":-70,"lat":…,"lon":…}`. D→P `{"t":"wd.state","on":true,"mode":"WiFi"|"BLE"|"WiFi+BLE","count":123}`.
- The phone can request `{"t":"wd.start","id":N,"mode":"WiFi"}` / `{"t":"wd.stop","id":N}`. Logs are WiGLE CSV, saved per `storage.default`.

## 11. iPhone section features

- **Find Phone:** D→P `{"t":"alarm","on":true,"sound":"siren"|"voice"|"horn"}` (device first sends HID Volume Up ×16), `{"t":"alarm","on":false}`. Either side may stop it (P→D same message).
- **Leash:** P→D `{"t":"cfg.set","key":"leash","val":{"on":true,"m":8}}`. The device watches link RSSI and sends D→P `{"t":"leash","rssi":-88}`. The phone plays the alarm.
- **Link RSSI:** both sides can read it locally. The device shows it in Phone Link / Find Phone.
- **Fake call:** D→P `{"t":"fakecall","name":"Mom","delay":3}` → the phone shows a CallKit incoming call.
- **Visualizer:** D→P `{"t":"viz","on":true}` asks the phone to start the mic. The phone streams `{"t":"viz.f","b":"<8 bytes base64: LED levels 0-255>","beat":true}` at ~20 Hz, and `{"t":"viz","on":false}` to stop. Modes: P→D `cfg.set` `viz.mode` = `pulse|rainbow|spectrum`. Fallback without a phone: the T-Embed's own mic.
- **Volume knob / camera shutter:** pure HID consumer reports, no JSON.
- **Notifications:** removed in v0.5.0 (the device no longer reads ANCS; `caps` no longer lists `"ancs"`). AMS (now playing) and CTS (clock) stay.

## 12. Errors / limits

- Max JSON line: 4096 bytes. Max file via BLE: 1 MB (firm since v0.6.0 — the Bruce WebUI fallback was removed).
- `err` codes: `unknown_type, bad_args, busy, no_hw, no_file, crc, too_big, denied, timeout`.

## Proposed changes

_(Add proposals here: date, side, message, reason, backward-compat plan.)_

### 2026-12-04 · firmware · implementation notes + small additions (all backward compatible)

1. **`time.sync` optional `"off"`** (int, seconds east of UTC incl. DST, e.g. `3600`). The device has no tz database, so it cannot resolve `"tz":"Europe/Amsterdam"` itself. Without `off` it falls back to Bruce's own timezone setting (Config › Clock). Phones should send both. The device also reads CTS once paired, which already carries local time.
2. **`ir.list`** (D→P) so the device can show button names before fetching a single signal (§5 "only the chosen signal is fetched"): `{"t":"ir.list","id":N,"file":"LG_TV.ir","path":"iphone:/ir/LG_TV.ir"}` → P→D `{"t":"ok","id":N,"buttons":["Power","Vol+",…]}`. Then the existing `ir.get`. If the phone answers `err` or times out, the device falls back to `fs.get` of the whole file. `ir.get` also carries `"path"` (extra field, ignorable).
3. **`cap` echoes `"id"`** of the phone request that triggered it (`ir.rx`, `sub.rx`, `nfc.read`); no separate `ok` follows. Failures are `err` (`timeout`, …). These requests accept an optional `"timeout"` (s for ir/sub, ms for nfc) and `ir.rx`/`sub.rx` accept `"raw":true`.
4. **NFC capture format:** Bruce writes `.rfid` text (`Filetype: Bruce RFID File`), not Flipper `.nfc`. `cap` for `kind:"nfc"` uses name `Card_<UID>.rfid`, plus `uid/type/atqa/sak`. Phone should store it under `nfc/` and accept `.rfid` as well as `.nfc`.
5. **Folder mapping** used by the device for `iphone:` paths: Bruce `/BruceIR`↔`/ir`, `/BruceRF`↔`/sub`, `/BruceRFID`↔`/nfc`, `/BadUSB`↔`/badusb`, `/scripts`↔`/js`; anything else is passed through (e.g. `iphone:/` lists the phone's top-level folders). Phone `fs.ls` replies should include sub-folders as `{"dir":true}`.
6. **`fs.end` (D→P) carries `"size"`**. For a device-initiated `fs.get iphone:` the device tolerates an optional `ok` before the chunk stream and ends on `fs.end` (crc checked when present) or `err`.
7. **Non-JSON lines on RX** are executed as Bruce CLI lines with raw text output (keeps compatibility with stock "BLE API" clients that use the same NUS UUIDs). JSON clients are unaffected.
8. **`status`** is sent on battery/screen change, or every 30 s (heap alone does not trigger it, to save airtime).
9. **Extra `cfg` keys:** `alarm.sound` (`siren|voice|horn`), `fakecall.name`, `autostart` (bool, start the link at boot). `cfg.get` also returns `ble.name` (read-only).
10. **`wd.start` / `wd.stop` from the phone**: superseded, see the v0.3.0 entry below (older firmware answers `err denied`). `wd.state`/`wd.net` are sent as specified while it runs.
11. **Pause:** while a stock BLE feature that needs the stack to itself runs (Bad BLE, BLE Keyboard, Media Cmds, BLE Suite, Toggle BLE API, …) the device drops the link and stops advertising; it comes back when the user leaves that menu. Since v0.5.0 Wi-Fi, BLE Scan, iBeacon and BLE Spam keep the link (see Proposed changes, 2026-12-05). Phones should simply auto-reconnect.

### 2026-12-04 · iOS · implementation notes + small additions (all backward compatible)

1. **`crc32` text format:** 8 lowercase hex digits of the zlib/IEEE CRC-32 (`"crc32":"1c291ca3"`). Readers should accept upper case too.
2. **Device-originated request ids** (`ir.get`, `ir.list`, `fs.get iphone:`, …) use ids **≥ 1,000,000** so they never collide with phone ids in `fs.chunk`/`fs.end`/`ok`/`err`. The phone keeps its own ids below that. A device that already uses small ids keeps working as long as it never has a request outstanding with the same id as a phone request.
3. **`cfg.set knob.mode`** = `volume|camera` tells the device which knob mode to open (App › Knob segment). Devices that don't know the key answer `err bad_args`; the phone ignores that.
4. **Optional D→P `cfg` echo** `{"t":"cfg","key":"storage.default","val":"phone"}` when a setting changes on the device, so the app's Settings stay in sync. Handled keys: `storage.default`, `gps.source`. Unknown keys are ignored.
5. **`cap` with `id`:** the app accepts firmware item 3 as is (`cap` ends the request; no `ok` needed). A `cap` without `id` (device-initiated capture with save prompt) opens the save sheet, or saves directly when it carries `"save":"phone"|"both"`.
6. **Alarm sound:** the phone's own alarm-sound setting wins over `alarm.sound` in D→P `alarm` (the user picks the sound in the app). `cfg.set alarm.sound` from the phone is still sent so the device can show it.
7. **`.rfid`** (firmware item 4) is treated as an NFC file and stored under `nfc/`; the app keeps the extension.
8. **`wd.start` denied** (firmware item 10): the app shows "Start it on the T-Embed: GPS › Wardriving (GPS Source: iPhone)" and follows `wd.state`/`wd.net` as usual.

### 2026-12-04 · both · Bruce remote + dim mode (backward compatible, implemented on both sides)

1. **Bruce remote menus** use the existing `sh` message with Bruce's own CLI, plus one EmbedLink shell command:
   - `menu` → one line `{"live":bool,"screen":"…","m":<Bruce optionsJSON>}`. `live` is true only while Bruce's
     `loopOptions()` is actually polling (heartbeat hook, < 400 ms old). While a feature runs, Bruce's options list
     still holds the parent menu, so `live:false` tells the phone to show "running on T-Embed" instead of stale rows.
   - `menusel N` (EmbedLink) selects item N of the menu on screen; answers `menusel: no menu on screen` (code 1) when
     no menu is live. Use it instead of stock `options N`, which can read `options[-1]` (prints garbage, may crash)
     when the UI thread consumes the choice before the command prints it.
   - `menunav up|down|prev|next|sel|esc|nextpage|prevpage` (EmbedLink) presses one key. Prefer it to stock `nav`,
     whose trailing `optionsList()` reads the UI thread's options vector from the link task.
   - Thread safety: `menu` and `menusel` don't read Bruce's `options` from the link task. They post a request that
     `loopOptions()` answers on the UI thread (≤ 600 ms). When no menu is on screen, `menu` returns the last menu seen.
   - Opening **BLE** from the main menu pauses the link (item 11 above); the phone shows "link paused" and reconnects.
   - Labels inside `optionsJSON` are not JSON-escaped by Bruce; the phone parses leniently.
2. **Dim mode:** P→D `cfg.set` key `screen.off` (bool). On: backlight off and Bruce's wake-on-press is bypassed, so
   knob presses act normally while the screen stays dark. Not persisted. The device turns the screen back on when
   the link drops (or on reboot). Older firmware answers `err bad_args`; the app then reverts its toggle.
3. `cfg.set knob.mode` is now accepted (`ok`) by the firmware (iOS item 3).

### 2026-12-04 · both · one-command features, killswitch, Wi-Fi pause (implemented, backward compatible)

1. **`menurun A|B|C`** (sh, EmbedLink): the device walks that label path from the main menu itself, on the UI thread
   (backs out of whatever is on screen first). Answers `ok` (~0.3–0.6 s) or `menurun: <why>` (code 1), e.g.
   `'Nope' isn't in RF`. Labels match case-insensitively, then by prefix. The phone shows Bruce's menus from its own
   copy of the tree (`BruceMenuTree.swift`) and only sends `menurun` when a feature is picked. Older firmware
   answers "Command not found"; the app then falls back to `menusel` walking.
2. **Killswitch:** P→D `{"t":"reboot","force":true}`. The firmware matches it in the NimBLE write callback and calls
   `esp_restart()` at once (works with Bruce's UI or EmbedLink's tasks frozen). No reply. Without `force` it goes
   through the normal queue, answers `ok`, then restarts.
3. **`meminfo`** (sh): internal free, largest DMA block, PSRAM free, per-task stack headroom.
4. **Wi-Fi pauses the link** like BLE (item 11): entering Bruce's WiFi menu drops the link (the Wi-Fi driver needs
   the ~60 KB internal RAM the link's Bluetooth stack holds; with both up it crashed in `wifi_softap_start`).
   On leaving, the link resumes when ≥ 90 KB internal is free (idle Wi-Fi is switched off; a joined network is kept
   and the link waits, retried every 5 s). Phones just auto-reconnect.
5. **`menu`** now reports the list really on screen (many Bruce menus use a local options vector), with escaped labels.

### 2026-12-04 · firmware · wd.start/wd.stop, stricter killswitch (v0.3.0, implemented, backward compatible)

1. **`wd.start`** now starts Bruce's own GPS › Wardriving through `menurun` (`mode` `WiFi` → Scan WiFi Networks,
   `BLE` → Scan BLE Devices, `WiFi+BLE` → Scan Both) and answers `ok`; `wd.state` follows as before. Needs
   `gps.source=iphone` first, else `err denied`. A failed menu walk answers `err busy` with the reason.
   **`wd.stop`** presses Back until a menu is on screen (`ok`, or `err busy`). The app's existing `denied`
   fallback still covers older firmware.
2. **Killswitch match** is now key/value based (`"t"` : `"reboot"` and `"force"` : `true`, any JSON spacing or key
   order) instead of loose substrings, so a shell line that merely mentions those words can't reboot the device.

### 2026-12-04 · both · system monitor `sys` + firmware optimizations (dev branch, backward compatible)

1. **`sys`** P→D `{"t":"sys","id":N,"tasks":true}` → `ok` with a live snapshot (the app's System Monitor polls it
   every second while that screen is open; the app keeps these requests out of its link log):
   `up` (s), `screen`, `batt`, `cpu:{mhz,load:[core0,core1],temp}` (load in %, `-1` = not known yet),
   `ram:{int:[free,total],intMin,intBlk,dma,ps:[free,total],blePs}` (bytes; `blePs` = NimBLE host bytes placed in
   PSRAM), `fs:{littlefs:[used,total],sd:[used,total]|null}`,
   `link:{state,rssi,mtu,enc,secs,tx,rx,txMsgs,rxMsgs,txFail,rxq,itvl,lat,to,phy:[tx,rx],dl:[tx,rx]}` (`rxq` =
   largest receive backlog in bytes; link layer while connected: `itvl` interval in ms, `lat` peripheral latency,
   `to` supervision timeout in ms, `phy` 1 = 1M / 2 = 2M / 3 = coded, `dl` link-layer payload octets, 27 = no DLE),
   `tasks:[{n,c,p,s,st,cpu}]` (FreeRTOS task: name, core `-1` = either, priority, state `R|Y|B|S|D`, stack never
   used in bytes, CPU % of one core since the previous snapshot or `-1`), `svc:[{n,on,d}]` (EmbedLink/Bruce
   services: phone link, notifications, phone GPS, wardriving, BT finder, visualizer, Find Phone, dim mode, Wi-Fi,
   WebUI, stock Bluetooth, SD card). `"tasks":false` leaves the task list out.
   Answered on the link worker (not the job queue), so it stays live while a feature runs.
   **Older firmware** answers `err unknown_type`; the app then shows a reduced view from the `meminfo` shell command
   every 3 s.
2. **`top`** (sh): the same snapshot as text for the Terminal.
3. Transport-level changes only, nothing on the wire changes: the firmware asks for LE Data Length Extension
   (251 B) on connect, serializes messages into PSRAM, and coalesces shell output into fewer `sh.out` messages
   (a line goes out at once unless another one went out < 120 ms earlier; everything is flushed before `sh.end`).
   Apps must already accept `sh.out` data holding several lines (v0.3.0 does).
4. `hello` reply `caps` gains `"sys"`, so an app can skip the `unknown_type` probe.
5. More transport-level changes (dev, measured): whole JSON lines are packed back to back into full notifications
   for `fs.get` and device-side uploads (§2 already says lines are split across notifications; the receiver
   reassembles from the byte stream, v0.3.0's `LineFramer` does). Chunk size stays ≤ 180 raw bytes. The device
   asks for a 15 ms connection interval while the phone sends requests and 30–45 ms after 20 s without one,
   within Apple's accessory guidelines. Measured with the iPhone: 15 ms / latency 0 when active (after one retry,
   iOS answers the first request with a transaction collision), 45 ms when idle, 2M PHY, DLE 251/251, MTU 247.
6. The same packing phone → device (app 0.4.0): while writes wait for the radio, the next line tops up the last
   waiting write. A line that fits in one write is never split, so the device's per-write killswitch match
   (`{"t":"reboot","force":true}`) keeps working. Every firmware buffers RX bytes and splits on `\n` (§2), v0.3.0
   included, so nothing changes on the device side.

### 2026-12-05 · firmware · Wi-Fi and BLE beside the link, ANCS removed (v0.5.0, backward compatible)

Nothing on the wire changes; when the link drops and comes back is different.
1. **Opening the WiFi or BLE menu no longer pauses the link** (supersedes item 4 of "one-command features" and the
   menu part of §11 item 11).
   - Wi-Fi features run with the phone linked: with NimBLE's pools in PSRAM (v0.4.0) there is room. If internal RAM
     drops below 9 KB free (or a 3 KB block) while Wi-Fi is on, the device pauses the link (Evil Portal does this:
     its AP and web server leave ~9 KB) and resumes it when the user leaves the menu. Wi-Fi a feature left idle is
     switched off when the user goes back to the main menu; a joined network or a running AP is kept.
   - BLE Scan, iBeacon and BLE Spam (and Wardriving's BLE scan, as before) run on the link's own NimBLE stack. The
     link stays connected; afterwards the device restores its advertising, scan settings, public address and
     Bluetooth MAC. While the stack is shared the device refuses any second central.
   - Every other BLE feature still pauses the link, now when it starts the stack (not when the menu opens), and the
     link comes back when the user leaves the menu.
2. The device's Bluetooth MAC is restored before the link starts: iBeacon / BLE Spam changed it until reboot, and
   the bonded iPhone then didn't find the T-Embed under its usual address.
3. **ANCS removed** (user request): no more notification forwarding. `hello` `caps` no longer contains `"ancs"`;
   the `svc` list no longer has "Notifications". AMS (now playing) and CTS (clock sync) stay. The iPhone menu has
   no Notifications entry. Apps must not rely on `"ancs"` (v0.3/v0.4 apps only display it).

### 2026-12-05 · both · full remote control: WebUI removed, custom portal HTML, custom lists, STOP (v0.6.0)

The iPhone app becomes Bruce's only interface. Everything here is backward compatible: older apps keep working,
and a v0.6 app degrades gracefully on older firmware (feature-gated on the new `ctrl` cap in `hello`).

1. **WebUI removed.** Bruce's web file-manager / config server is gone (the app is the interface). Nothing on the
   wire changes, but §12's ">1 MB files: Wi-Fi / Bruce WebUI" fallback no longer exists — BLE's 1 MB cap is firm.
   The System Monitor `svc` list no longer has a "WebUI" row. Evil Portal's own captive server is unaffected.

2. **`ctrl` capability.** `hello` reply `caps` gains `"ctrl"` so the app knows this firmware has the v0.6
   remote-control additions (custom portal template, beacon SSID list, BLE-spam custom names, `stop`). Older
   firmware omits it; the app then hides/greys those controls.

3. **Universal STOP.** `sh` line `stop` (EmbedLink alias) ends whatever feature is on screen and returns to its
   menu — the same as `menunav esc` but it keeps pressing Back (up to ~9 s) until a menu is live, and answers
   `ok` / `stop: <why>`. The link stays up throughout for Wi-Fi features and the stack-sharing BLE features
   (Scan / iBeacon / BLE Spam); for other BLE features the link had already dropped when the feature started, so
   `stop` is sent as the device reconnects. The app shows a STOP button on every running-feature panel and sends
   this.

4. **Evil Portal custom HTML + template pick.**
   - The app imports an HTML file from the phone and uploads it with the existing `fs.put` to
     `/littlefs/portals/<name>.html` (the app manages this folder: list with `fs.ls`, delete with `fs.rm`).
   - `cfg.set key:"portal.template" val:"<name>.html"` selects the active template (or `""` for Bruce's built-in
     default). The firmware persists the choice (small file `/embedlink_portal.txt`) and, when Evil Portal starts
     with no template chosen in its own menu, auto-loads `/littlefs/portals/<name>.html` if it exists.
   - `cfg.get` returns `portal.template` in `cfg`. Launching Evil Portal itself is the existing
     `menurun WiFi|Evil Portal`; STOP as in item 3. Older firmware answers `err bad_args` to the cfg key; the app
     then explains the template must be picked on the device.

5. **Beacon SPAM custom SSID list.** The app manages a plain-text list (one SSID per line) and uploads it with
   `fs.put` to `/littlefs/embedlink_ssids.txt`. When Beacon SPAM › Custom SSIDs runs and that file exists, the
   firmware uses it directly and skips the on-device SD/LittleFS + file picker. Removing the file (`fs.rm`)
   restores Bruce's normal picker. No new message types; it is just a well-known file the firmware looks for.

6. **BLE Spam custom name lists.** Bruce stores persistent custom names in NVS (namespaces `bs_sp` = Swift Pair,
   `bs_bn` = BLE Beacon). The app reads and writes them:
   - P→D `{"t":"blespam.names","id":N,"ns":"bs_sp"|"bs_bn"}` → D→P `{"t":"ok","id":N,"names":["…",…]}`.
   - P→D `{"t":"blespam.names.set","id":N,"ns":"…","names":["…",…]}` → `ok` (replaces the saved list, max 32
     names, each ≤ 29 bytes; over-long entries are truncated). The names then appear in Bruce's own BLE Spam menu
     and are used by the app when it launches a spam variant. Older firmware answers `err unknown_type`.

7. **`cfg.get` additions.** `cfg` now also carries `portal.template` and `beacon.listPresent` (bool, whether
   `/littlefs/embedlink_ssids.txt` exists). Unknown to older firmware, simply absent there.

### 2026-12-06 · both · restricted (STOP-only) link + Pixie-Dust tab (v0.7.0, backward compatible)

1. **Restricted link instead of a dropped link during Evil Portal.** Before, when Wi-Fi made internal RAM tight
   while the phone-launched Evil Portal ran, the firmware tore the BLE stack down (the phone saw a disconnect).
   Now, if a phone-launched portal is active (`activePortalSsid()` set), the firmware keeps the link **up but
   limited to STOP** between a 9 KB "low" floor and a 4 KB hard-critical floor. Only below the hard floor does it
   still tear the stack down (to avoid an out-of-memory crash).
   - While limited, `dispatch` accepts only `portal.stop`, `reboot`, `hello`, `cfg.get`, and `sh` with the line
     `stop`; every other message gets `err busy "link limited to STOP — stop the Evil Portal to resume"`.
   - New device→phone event `{"t":"link.limited","on":true|false,"ssid":"<ap>"}` announces entering/leaving the
     limited state. `portal.state` also now carries `"restricted":bool`. Older apps ignore both; the app shows a
     "link limited — stop to resume" note and keeps its Stop button working. The limit clears automatically when
     the portal stops (Wi-Fi goes down) and the link returns to full control.

2. **Evil Portal screen gains the custom-HTML picker.** The Home → Evil Portal screen now exposes the template
   management from item 4 of the 2026-12-05 v0.6.0 section (import `.html`, pick/delete, "Bruce built-in"), and
   passes the chosen template name in `portal.start`. No new message types.

3. **"Pixie" main-menu tab (WPS Pixie-Dust).** A new top-level Bruce menu entry, grouped with the Wi-Fi tab, runs
   a from-scratch WPS external-registrar + the pixiewps solver on the device's own radio (ported from the
   standalone pixielab firmware). It needs no new protocol: the app reaches it through the existing live-menu
   navigation (`menu`/`menusel`/`menurun`), and it appears in the mirrored menu tree as `Pixie › WPS Pixie-Dust`.

### 2026-12-06 · both · Evil Portal fully releases the link (v0.7.1)

Supersedes the v0.7.0 restricted (STOP-only) link for Evil Portal. When a phone-launched portal starts, the
device now sends `portal.state {on:true, ssid, ip:"", released:true}`, replies `ok` to `portal.start`, and then
**tears the whole BLE link down** to give the AP all of the RAM (the custom template loads and the AP starts
fast). While released the phone is disconnected and cannot send `portal.stop` — the portal is stopped on the
device, and the phone reconnects automatically; on (re)connect the device sends `portal.state {on:false}` so the
app clears the banner. The `released` field is additive and defaults false; `restricted` is still sent (always
false now). Pixie tab moved to between Wire Tools and iPhone in the mirrored menu tree.

### 2026-12-12 · both · USB cable transport (v0.10, backward compatible)

An iPhone can't open a USB serial port from an app, but every app may use **CoreMIDI**, and an iPhone with Apple's
**Lightning to USB Camera Adapter** (or a USB-C iPhone with a USB-C cable/adapter) hosts class-compliant USB MIDI
devices. So the cable link is USB MIDI. Nothing above the byte stream changes: same JSON Lines, same messages.

- **Device:** Phone Link › **USB cable link** (or **USB cable at boot: ON**, cfg file key `usbBoot`) switches the
  ESP32-S3's USB port from the serial console to TinyUSB with one MIDI interface named `EmbedLink`
  (`bMaxPower` 100 mA). It stays that way until reboot (the serial console and Bruce's USB features such as
  BadUSB need a reboot after it; if one of those already took the port, the cable link needs a reboot first).
  While plugged in, the BQ25896 input limit is set to 100 mA so the iPhone doesn't refuse the accessory;
  the battery covers the rest.
- **Framing:** each SysEx message is `F0 7D 45 4C <packed> F7` (7D = non-commercial id, `45 4C` = "EL").
  Packing: every group of up to 7 raw bytes → one byte holding their top bits (bit i = byte i), then the 7 bytes
  with the top bit cleared. At most 245 raw bytes per frame; lines may span frames, the receiver concatenates
  payloads and splits on `\n` as in §2. Receivers ignore real-time bytes (`F8`–`FF`) anywhere and any other
  MIDI traffic.
- **Routing:** the device answers on the transport the phone's latest `hello` came from. Unplugging the cable
  returns to Bluetooth (the phone says `hello` again over BLE). The BLE link keeps running beside the cable,
  so HID volume keys, AMS/CTS and link RSSI still need Bluetooth.
- **App:** uses the cable whenever the `EmbedLink` MIDI endpoints exist, Bluetooth otherwise, switching on
  plug/unplug with a fresh `hello`. `hello` reply `caps` gains `"usb"`.
- The killswitch (`reboot` + `force`) over USB goes through the normal dispatcher (no host-task shortcut).

### 2026-12-12 · both · Phone Keyboard, Scroll Wheel, Screen tab, lock + look, agent progress (v0.11, backward compatible)

New `hello` caps: `kbd`, `scr`, `lock`, `look`. Older firmware answers `err unknown_type` / `bad_args`; the app then
shows "update the firmware".

1. **Phone Keyboard** (device: iPhone › Phone Keyboard, or `sh menurun iPhone|Phone Keyboard`). The USB port becomes a
   keyboard + mouse for the computer the T-Embed is plugged into (not possible after the USB cable link took the
   port: reboot first). Fire-and-forget P→D messages (an `id` gets `ok` / `err hid_off|busy`):
   - `{"t":"hid","s":"text"}` types text with the English (US) layout.
   - `{"t":"hid","k":["ctrl","alt","del"]}` presses keys together. Names: ctrl, shift, alt/option, win/cmd/super (GUI),
     enter, esc, tab, bksp, del, up/down/left/right, home, end, pgup, pgdn, prtsc, space, f1–f12, or one character.
   - `{"t":"hid","m":[dx,dy],"w":n}` moves the mouse / scrolls; `{"t":"hid","c":"l|r|m|ll"}` clicks (`ll` = double).
   - `{"t":"hid","os":"win|mac|linux"}` only changes the label on the device screen.
   - `{"t":"hid.run","id":N,"path":"/payloads/x.txt"}` runs a Ducky script (uploaded first with `fs.put`) through
     Bruce's own runner; `ok` when it finishes, plus D→P `{"t":"hid.done","path":…}`. `{"t":"hid.stop"}` pauses + cancels.
2. **Scroll Wheel** (iPhone › Scroll Wheel). Knob = mouse wheel, OK = double click (TikTok like). Over the cable the USB
   descriptor gains a HID mouse next to MIDI; over Bluetooth the link's HID service gains a mouse report (report ID 2,
   buttons/x/y/wheel). iOS needs AssistiveTouch for mice. `cfg.set wheel.via` = `auto|cable|ble`.
3. **Screen tab** (cable only in the app): `{"t":"scr","id":N}` → `ok {"w":320,"h":170,"b":"<base64>"}`: Bruce's tft
   draw log (the records the old WebUI navigator used: `AA size fn` + big-endian uint16 args; strings: x y size fg bg
   text). Logging starts with the first request. Buttons use the existing `sh menunav`.
4. **Look + lock**: `cfg.set look` = `stock|pixel` (pixel = night colors + Bruce's main menu in the new **List** layout);
   `cfg.set lock.code` = 4 digits (turns the safe code on); `cfg.set lock.on` false (forgotten code, from the bonded
   phone); `cfg.set lock.open` true unlocks the lock screen. `cfg.get` adds `look`, `lock.on`, `wheel.via`.
   Device: Back on the main menu shows the lock screen; with a code it opens like a safe, also at boot.
5. **Agent progress** (app only): the Agent page shows steps and a percentage while waking up, from the daemon's
   existing states plus typical times; local notifications when Claude is ready / needs sign-in / failed.

### 2026-12-13 · both · USB cable without an adapter (v0.12, backward compatible)

- Same JSON Lines stream, new transport. The T-Embed is the USB host (5 V OTG out) and the iPhone the device.
  The firmware selects the iPhone's USB configuration 3 (usbmux interface FF/FE/02), speaks usbmux v2 like
  libimobiledevice's usbmuxd, and opens a TCP-like connection to port **62790** on the phone's loopback.
- The app listens on `127.0.0.1:62790` only (`MuxTransport`) and feeds the bytes to the link as is: no SysEx
  framing. It counts as `LinkMedium.usb`; the device replies over whichever transport the last `hello` came from,
  as in v0.10.
- The firmware first knocks on lockdown (62078) to tell "usbmux works" from "app not listening"; it never pairs.

### 2026-12-13 · both · antenna mode over the cable, `scr.text` (v0.13, backward compatible)

- While the phone link runs over a USB cable (`usbLinked()` on the device, `LinkMedium.usb` in the app), the
  T-Embed runs Bruce headless: Bruce's drawing goes to the tft log only (`tft.setSleepMode`) and the screen shows a
  pixel "antenna" scene. When the cable link ends the screen is handed back (live menus redraw, a running feature
  has its logged screen replayed). Over Bluetooth nothing changes.
- Over the cable the link doesn't need Bluetooth, so features that pause the Bluetooth link (BLE apps, Wi-Fi under
  low RAM, Evil Portal) no longer cut the phone off; `portal.state` no longer says `released` then.
- New P→D `{"t":"scr.text","id":N,"crc":C}` → `ok` `{"crc":C2,"screen":"…","lines":["…",…]}` (or `{"same":true}`
  when unchanged): the text Bruce drew on screen, rows top to bottom (≤ 2.5 KB). The app shows it on the running
  feature's card. Caps gain `scrtext` and `antenna`.
- The app offers features by link (`FeatureAccess`): cable = all of Bruce except USB-device features (the cable
  holds the USB port); Bluetooth = what runs beside the link (IR, Sub-GHz, NFC/RFID, files, GPS/wardriving, wire
  tools, settings, BLE Scan, phone tiles); not connected = nothing. The Screen tab (v0.11 `scr`) is gone from the
  app; the firmware still answers `scr`.

### 2026-12-13 · both · text prompts on the phone, headless screen fix (v0.13.1, backward compatible)

- D→P event `{"t":"prompt","open":true,"pid":P,"title":"…","text":"…","max":N,"mask":bool,"kind":"text|hex|num"}`
  when Bruce's keyboard opens while the link runs over the cable (re-sent every 4 s while waiting), and
  `{"t":"prompt","open":false,"pid":P}` when it closes. `scr.text` replies also carry `"prompt":{…}` while one waits.
- P→D `{"t":"prompt.answer","id":N,"pid":P,"text":"…"}` or `{…,"cancel":true}` → `ok`, or `err no_prompt` when
  that prompt is gone. Cancel = ESC on Bruce's keyboard. Caps gain `prompt`.
- Fix: the tft log kept running headless (Bruce paused it inside every drawString and only re-armed it after
  drawing to the panel), and holds 192 entries on EmbedLink builds. The app shows the `scr` screen again, but only
  on the running feature card and Home › T-Embed screen over the cable.

### 2026-12-13 · both · pushed screen, USB port ownership (v0.13.3, backward compatible)

- P→D `{"t":"scr.sub","id":N,"on":true,"ms":50}` → `ok {"push":true}` (cable only, else `err cable_only`). While
  renewed within 5 s, the device sends `{"t":"scr.f","w":320,"h":170,"crc":C,"b":"<base64 tft log>"}` as one line
  whenever the screen changes (checked every `ms`, 30–1000). `{"on":false}` stops it. Caps gain `scrpush`.
- The app accepts device lines up to 128 KB (was 4 KB); the device only sends long lines (`scr.f`, ~33 KB) after
  the app subscribed over the cable. Phone→device lines stay ≤ 4 KB.
- USB port ownership: every `USB.begin()` on the device goes through a claim. If the port is the USB host for the
  cable link but nothing is plugged in, the host is stopped and the USB feature gets the port; with an iPhone
  plugged in the feature is refused with a message. Caps gain `usbclaim`.

### 2026-12-13 · both · screen deltas (v0.13.4, backward compatible)

- `scr.sub` gains `"delta":true` (allowed over Bluetooth too) and `"reset":true` (force a keyframe). The device then
  sends `{"t":"scr.d","w":320,"h":170,"k":0|1,"b":"<base64 ops>"}` when the screen changed. ops rebuild the tft-log
  record list from the previous frame's: literal records (start 0xAA, size byte) and copy runs `0xCC first count`
  (indexes into the previous list). `k:1` = keyframe without copies. A failed send forces a keyframe; an app that
  can't apply a frame re-subscribes with `reset`. The device sends at most every `ms` and at most half the time
  (slow links get fewer frames). Caps gain `scrdelta`. Without `delta` the cable-only `scr.f` stays.

### 2026-12-17 · both · firmware update over the link, Find LilyGO (v0.14, backward compatible)

New `hello` caps: `ota`, `findme`. Older firmware answers `err unknown_type`; the app then says "flash this
release over USB once" (the v0.13 partition table has a single app slot) and hides Find LilyGO.

1. **Partition table** `custom_16Mb_embedlink.csv`: `otadata` 0xE000, `ota_0` 0x10000 (5 MB), `ota_1` 0x510000
   (5 MB), LittleFS 0xA10000 (5.9 MB). The update goes into the slot that isn't running. Anything that writes the
   app at 0x10000 (web flasher, esptool app-only) also writes a blank otadata (`otadata-blank-0xE000.bin`) so ota_0
   boots.
2. **Messages** (P→D unless noted, one id for the whole transfer):
   - `{"t":"ota.info","id":N}` → `ok {slot, canUpdate, max, pending, ver}`.
   - `{"t":"ota.begin","id":N,"size":4718592,"sha256":"<64 hex>","ver":"0.14.0"}` → `ok {chunk:1024, window:24,
     ack:8, slot:"ota_1"}`, or `err no_slot` (one-slot layout), `too_big`, `busy`.
   - `{"t":"ota.chunk","id":N,"seq":k,"b64":"…"}`, `chunk` raw bytes each, in order. No reply per chunk.
   - D→P `{"t":"ota.ack","id":N,"seq":next,"got":bytes}` every `ack` chunks and after the last one.
     Out of order (a chunk was lost): D→P `{"t":"ota.ack","id":N,"seq":expected,"nack":true}` once; the phone
     resends from `seq` (go-back-N). The phone keeps at most `window` chunks unacknowledged and resends from
     the last ack after 4 s of silence. The device drops a transfer after 30 s without chunks.
   - `{"t":"ota.end","id":N}` → `ok {slot, reboot:true}` and the device restarts ~1 s later, or `err sha`
     (SHA-256 of what arrived ≠ `sha256`), `err image` (ESP-IDF rejected the image), `bad_args` (short).
   - `{"t":"ota.abort","id":N}` → `ok`.
   - Chunk lines are ~1.4 KB (base64 of 1024 bytes): within the 4096-byte line limit. The 1 MB file limit (§12)
     doesn't apply to OTA.
3. **Rollback:** the bootloader has app rollback on. The new firmware stays "pending" until the phone says
   `hello` to it or it has run for 3 minutes; a crash or reset before that boots the previous slot again.
4. **Find LilyGO:** `{"t":"findme","id":N,"on":true|false}` → `ok`. The device plays a siren at full speaker
   volume (not saved), flashes the LED ring red/white and shows "HERE I AM!" over the menu. The knob stops it;
   the device then sends D→P `{"t":"findme","on":false}`. Allowed while the link is restricted (Evil Portal).

### 2026-12-17 · both · RF Chat from the phone (v0.14, backward compatible, cap `rfchat`)

The T-Embed's RF › Chat (CC1101 text chat, module `modules/rf/rfchat`, radio protocol in `rfchat/README.md`) can be
used from the app. The radio only runs while the chat screen is open on the device (the CC1101 shares the SPI bus
with the display, so it lives on the UI thread).

| Dir | Message | Reply / meaning |
|---|---|---|
| P→D | `{"t":"rfchat.state","id"}` | `ok {open, name, freq, key:bool, peers:[{name,rssi}]}` (the key itself is never sent back) |
| P→D | `{"t":"rfchat.cfg","id","name"?,"key"?,"freq"?}` | `ok`; empty/missing fields are kept |
| P→D | `{"t":"rfchat.open","id"}` | opens RF › Chat › Open chat through the menus; `ok` or `err busy` |
| P→D | `{"t":"rfchat.send","id","text"}` | `ok {mid}` (queued) or `err closed` (chat screen not open) |
| D→P | `{"t":"rfchat","ev","mid"?,"from"?,"text"?,"rssi"?}` | `ev`: `rx` message received, `tx` own message queued (also when typed on the device), `ok` delivered (acked by the other device), `fail` not acked after ~30 s, `peer` someone online, `open` / `close` |

Older apps ignore the `rfchat` event; older firmware lacks the cap and the app hides RF Chat.

### 2026-12-17 · both · v0.15: themes, NFC card + analyzer, USB Drop (backward compatible, caps `theme`, `nfccard`, `nfcx`, `drop`)

- **Theme:** `cfg.set` key `theme`, value `"bg,card,text,accent,mute"` (hex without `#`, `""` = Night). Switches the
  device to the pixel look and recolours Bruce's UI. `cfg.get` returns `theme` and `card.mode`.
- **Boot screen:** no new message. Bruce already shows `/boot.jpg` (or `/boot.gif`) from LittleFS at startup; the
  app uploads a 320 × 170 baseline JPEG with `fs.put` to `/littlefs/boot.jpg` and removes it with `fs.rm`.
- **NFC card** (RFID › Upgraded NFC/RFID › NFC Card):
  - P→D `{"t":"nfc.card.get","id"}` → `ok {card:{kind:"url"|"text"|"vcard",url,text,name,phone,email,org,site}, mode, bytes, max, reads, armed}`
  - P→D `{"t":"nfc.card.set","id","card":{…},"mode"?:0|1}` → same reply, or `err too_big` (NDEF message over 500 bytes).
    `mode` 1 = background (served while the device is in Bruce's menus; pauses inside RFID / Others / JS).
  - D→P `{"t":"nfcx","ev":"card.read","n"}` when a phone read the card.
  - D→P `{"t":"nfcx","ev":"scan","std","type","uid","atqa"?,"sak"?,"ats"?,"extra"?,"freq","rate","advice"}` from the
    Card analyzer / Read card screens.
  - The phone's `nfc.read` / `nfc.write` jobs now wait for the reader if the background card holds it.
- **USB Drop** (iPhone › USB Drop): the T-Embed is a read-only USB flash drive whose files are
  `/littlefs/embedlink/drop/*`.
  - `fs.put` accepts files up to **4 MB** under `/littlefs/embedlink/drop/` (1 MB elsewhere, as before).
  - P→D `{"t":"drop.state","id"}` → `ok {on, mounted, files:[{name,size}], free, dir, error?}` (also creates the folder)
  - P→D `drop.refresh` (same reply; the drive re-reads the folder now), `drop.clear` → `ok`,
    `drop.open` → opens iPhone › USB Drop on the device through the menus (`ok` / `err busy`).
