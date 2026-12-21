# iOS progress

_Last update: stopped on SAVE_AND_STOP. All work is committed. Resume at "Exact next step" below._

## Done
- `EmbedLinkCore` Swift package (`ios/EmbedLinkCore`, platform-independent, Swift 6 language mode):
  JSON value/parser/serializer (`JSON.swift`), JSON Lines framer + CRC-32 (`Framing.swift`),
  PROTOCOL.md builders + event parsing (`Protocol.swift`), `DeviceLink` (ids, replies, streams, idle timeouts,
  fs.put/get, phone-as-server for `iphone:` paths + `ir.get`), Flipper `.ir/.sub/.nfc` parsers (`FlipperFiles.swift`),
  remote layouts/button roles (`Remotes.swift`), tiny IR DB (not from Flipper-IRDB; `IRDatabase.swift`),
  `FileStore` (Documents/<kind>/ + index.json), WiGLE CSV + wardrive XP/achievements, finder heat math,
  pure-Swift FFT + `SpectrumAnalyzer`, `MockPeripheral` (full simulated T-Embed incl. shell, captures, scan/track,
  wardrive, device→phone requests), `PlatformServices` protocol + `NullServices`, `@Observable AppModel`
  (`AppModel.swift` + `AppModel+Features.swift`) holding ALL app logic.
- 51 XCTests pass on Linux (Swift 6.2.3): `scripts/test-core-linux.sh`.
  Toolchain: official swift.org tarball (GPG signature verified) in `~/.cache/embedlink-swift` (user-local; `env.sh` there;
  compat symlinks for libncurses.so.6 and libxml2.so.2). Docker was not usable (socket needs docker group).

## Done (2026-12-04, session 2)
- Core additions: auto-connect (`el.auto`, `autoConnectIfNeeded`), `FileStore.rescan()` (Files-app drops),
  `importFile(name:data:)`, `ToneSynth` (WAV silence/siren/horn). 54 tests pass on Linux.
- App target `ios/EmbedLink/`: all emulator screens (Home + 6 feature pages, Settings with files/badges/import/
  WiGLE token/link log/simulator panel, Remotes + TV/AC/LED/generic layouts, Finder radar + tracking gauge,
  Wardrive MapKit + stats/XP + WiGLE upload + share CSV, Terminal), save sheet, alarm overlay, fallback call screen.
- `BLETransport` (CoreBluetooth, restoration, bonding via encrypted TX subscribe, write-without-response flow
  control, RSSI 2 s, auto-reconnect), `AudioService` (keep-alive/alarm/mic), `LocationService`, `CallService`
  (CallKit, no PushKit), `WigleUploader`, `AppServices`.
- `project.yml` (XcodeGen, app target Swift 5 mode), generated app icon, `.github/workflows/ios.yml`, `BUILD.md`.
- Pushed to the private repo; CI builds the unsigned `.ipa`.

## Done (2026-12-05, firmware v0.5.0 candidate on dev)
- Notifications (ANCS) removed with the firmware: no Notifications item in the Bruce iPhone menu tree, mock hello
  without `ancs`, System Monitor labels `embedlinkAncs` as "Now playing + clock sync".
- `radioshare` cap (firmware v0.5): `BruceApp.pausesLink(path, radioShare:)` decides whether a Bruce feature drops
  the link. With it, Wi-Fi features and BLE Scan / iBeacon / BLE Spam keep the link (normal `menurun` reply and
  live menu); other BLE features still use the fire-and-forget "link paused" path. Older firmware: unchanged.
  Test `testWhichPathsPauseTheLink`. Core tests on Linux: 85 passed.
- Unverified on the iPhone: the new toasts/menu flow with v0.5 firmware.

## Done (2026-12-12, v0.10 USB cable link, dev)
- `USBLink.swift` (core): `SysExCodec` (PROTOCOL.md USB cable transport) + `DualTransport` (BLE + cable, cable
  wins when plugged in, re-handshake on switch). Tests: `USBLinkTests` (4, pass on Linux).
- `MIDITransport.swift` (app): CoreMIDI, finds the "EmbedLink" endpoints, legacy packet-list API (deprecation
  warnings expected). `AppModel.linkMedium`, Home shows "Connected · USB cable".
- **Unverified:** not compiled with Xcode yet (CI), not tested with the device.

## Done (2026-12-17, v0.14.0)
- Update page (`UpdateView`, `AppModel+Updates`, `Updates.swift`, `SHA256.swift`): newest GitHub release, firmware
  over the link (`DeviceLink.sendFirmware`, go-back-N), wait for the device to come back on the new version, then
  SideStore install link for the app.
- Find T-Embed row (`findme`), RF Chat (`RFChatView`, `AppModel+RFChat`, mock friend "Sam" in `MockPeripheral`).
- Agent Terminal + Log sheet (LKHost terminal VC with `embedlink-console`); overlay manifest 102.
- Core tests: 145 pass on Linux. **Unverified:** app build (CI), everything on the iPhone.

## Done (2026-12-17, v0.15.0)
- `AppModel+V15` (core): device themes (presets + wire format), NFC share card (NDEF size = firmware), nfcx events,
  USB Drop (4 MB uploads, names), plugin store (GitHub contents API, sources in UserDefaults, install/run/remove).
- `ExtrasViews.swift`: Look (themes + boot screen crop to 320×170 JPEG), NFC Card, USB Drop, Plugin store.
- Core tests: 151 pass on Linux. **Unverified:** app build (CI) and all of it on the iPhone.

## In progress
- Nothing half-written.

## Build status
- CI run 47244541730 (2026-12-04): **green**. Core tests on macOS + app build → artifact `EmbedLink-ipa` (895 KB zip).
  Checked locally: `ios/dist/EmbedLink.ipa` → `Payload/EmbedLink.app`, arm64 Mach-O, bundle `com.embedlink.app`, min iOS 17.0,
  background modes bluetooth-central/audio/location, AppIcon present.
- Get it: `gh run download <id> --name EmbedLink-ipa --dir ios/dist`; install via SideStore (see BUILD.md).

## Next steps
1. Install on the iPhone via SideStore; try the Simulated T-Embed first, then pair with the flashed device.
2. Hardware checks: pairing prompt on TX subscribe, reconnect after walking away, Find Phone while locked
   (keep-alive on), CallKit fake call, mic permission → visualizer, location "Always" for locked wardriving.
3. Polish after real use: Notifications list (ANCS is device-side only), device status-bar indicator.

## Blockers
- None.

## Verified vs unverified
- Verified (Linux): everything in `EmbedLinkCore` (51 tests incl. end-to-end AppModel ⇄ DeviceLink ⇄ MockPeripheral).
- Compiles (CI, Xcode 16, iphoneos). Unverified: never run on a real iPhone yet; BLE transport untested against hardware.

## 2026-12-04 · v0.2.1
- Done: "+" import buttons (`UI/AddFiles.swift`, `AppModel.importFiles(_:accept:)`) on Remotes, Sub-GHz, NFC (+ Saved cards),
  Settings and the Bruce IR/RF/RFID/JS/Others/BLE/Files screens; uploads to the device when default save is Device/Both.
- Done: Bruce remote uses `menu`, `menusel`, `menunav` (thread-safe on firmware ad32b597). BLE tile shows "link paused".
- Verified: 64 Core tests on Linux; CI build 47264799666; firmware side tested over BLE from Linux (not yet from the phone).
- Next: confirm on the iPhone — Bruce tiles, remote pad, dim mode, + import from iCloud Drive.

## 2026-12-04 · session 4 (not released yet; CI green at 1a36ca3, later commits untested on CI)
- Bruce tiles: menus shown instantly from `BruceTreeNode` (BruceMenuTree.swift); a feature = one `menurun`
  (`AppModel.runBruce`, BruceRun.swift). IR Read / RF Scan-copy / RFID Read tag / BLE Scan run natively
  (`BruceNative`) so results come back to the phone. BLE and WiFi paths pause the link (fire-and-forget + paused card).
- Killswitch: Home device card → Reboot (confirm) → `{"t":"reboot","force":true}` (`rebootDevice`).
- Find Phone: `VolumeBooster` (hidden MPVolumeView) sets 100 % and restores; custom alarm sounds
  (Documents/sounds, `importSound`, chips on Find Phone page, long-press delete).
- 69 Core tests pass on Linux.
- Next: push → CI → `gh release create v0.3.0` with the ipa + rebuilt firmware bin; test on the iPhone.

## 2026-12-04 · session 5 · v0.3.0
- App version 0.3.0 (build 3) in `project.yml`. No app code changes: the Wardrive tab's Start already sends
  `gps.source=iphone` + `wd.start`; firmware 0007 now answers `ok` and starts GPS › Wardriving (older firmware: `denied` toast).
- CI: ios.yml also runs on `claude/**` pushes and attaches the `.ipa` to a published release.
- Next: install v0.3.0 via SideStore, test Wardrive Start/Stop, killswitch, Bruce tiles, Find Phone volume, custom sounds.

## 2026-12-04 · session 6 · System Monitor (branch `dev`, app 0.4.0 build 4)
- New Home row **System Monitor** (`Features/SystemMonitorView.swift`), a live task manager: per-core CPU with
  sparkline, internal/PSRAM RAM, NimBLE placement, LittleFS/SD, link counters, EmbedLink services, and a task list
  (sort by CPU / stack / name).
- Core: `SystemMonitor.swift` (`SystemSnapshot` parses the firmware `sys` reply), `AppModel+SystemMonitor.swift`
  (polls 1 s while the screen is open, keeps 120 samples). On firmware without `sys` (`unknown_type`, i.e. v0.3.0)
  it falls back to `sh meminfo` every 3 s and shows a "legacy firmware" footnote. Requests stay out of the link log.
- Mock: `sys`, `meminfo` and `top` (and `legacyFirmware` to test the fallback). Terminal chip `top`.
- 77 Core tests pass on Linux (8 new in `SystemMonitorTests`). SwiftUI is only compiled by CI (macOS): check the
  `dev` run.
- The firmware side was measured on the T-Embed over BLE: `sys` ~170 ms round trip, 1.7 KB.
- Next: install from the `dev` CI ipa, open System Monitor with the dev firmware and with v0.3.0 (fallback).

## 2026-12-04 · session 7 · link speed (branch `dev`)
- System Monitor link card: radio line ("15 ms · 2M PHY · DLE 251 B"), largest receive backlog (`sys` link fields
  `itvl`, `lat`, `to`, `phy`, `dl`, `rxq`; all optional, older firmware just doesn't show them).
- `hello` sends the app's real version (`CFBundleShortVersionString`, "0.4.0" without a bundle) instead of a fixed
  "0.1.0". The firmware logs it, and the WiGLE CSV header uses it.
- **Packed writes** (`WritePacker`, used by `BLETransport`): while packets wait for the radio, a new line tops up the
  last waiting packet. An upload's ~290-byte `fs.chunk` line costs ~1.2 packets instead of 2. A line that fits in
  one packet is never split (the firmware matches the killswitch per write). Every firmware's line framer buffers
  bytes and splits on `\n`, so this works with v0.3.0 too. Verified from the laptop: fully packed uploads to the dev
  firmware, CRC ok; not yet on the iPhone.
- 84 Core tests pass on Linux (6 new in `WritePackerTests`).

## 2026-12-05 · session 9 · v0.6 full remote control (branch `dev`, app 0.6.0 build 6)
User asked for every Bruce option to be runnable from the app, custom Evil Portal HTML + template pick,
custom BLE lists, and a link-alive STOP. Firmware adds the `ctrl` cap (v0.6).
- Core (`AppModel+RemoteControl.swift`, tested): portal template import/select/delete (`portal.template`
  cfg + fs.put to /littlefs/portals), beacon SSID list upload/clear (/littlefs/embedlink_ssids.txt),
  BLE-spam custom name get/set (`blespam.names`/`.set`), universal `stopFeature()` (`sh stop`).
  `Outgoing.blespamNames/Set`; `AppModel.hasRemoteControl` gates on the `ctrl` cap.
- Mock: `ctrl` cap, blespam NVS store, portal.template, beacon.listPresent, `stop`.
- UI (`RemoteControlViews.swift`): PortalControlPanel / BeaconSSIDPanel / BlespamNamesPanel shown inside
  BruceAppView for those features; running-feature Stop now uses the universal STOP.
- 90 Core tests pass on Linux (6 new in RemoteControlTests). SwiftUI compiled by CI (dev run).
- Version bumped to 0.6.0 (build 6) in project.yml.
- Unverified: the new panels on the iPhone against the v0.6 firmware (flashed, awaiting app install).

## 2026-12-05 · session 9b · direct (headless) commands — "like IR" (branch `dev`)
User clarified: don't navigate Bruce's menus; fire operations as direct commands the way IR does.
Key fact: Bruce's own CLI runs rf/rfid/nfc/led/tone/play/wifi/scan/sniffer headlessly, and the `sh`
bridge already reaches it from any screen — so these needed NO firmware change.
- `AppModel+Direct.swift`: `runDirect(line:title:)` + observable console/running + STOP; builders for
  RF scan/read/replay, RFID read/clone/erase, LED, tone/say, wifi scan/sniffer.
- `DirectModuleViews.swift`: RF / RFID / Wi-Fi / LED+sound panels wired into BruceAppView roots, above
  the menu tree (kept as "all options"). RF replay reuses the path-correct `sub.tx`.
- Mock simulates the new CLI; 91 Core tests pass; iOS CI green (build + tests).
- Boundary: operations with a Bruce CLI entry are now truly headless (RF scan/record, RFID read/clone/
  erase, Wi-Fi scan/sniffer, LED, sound, IR, Sub-GHz, NFC). Interactive attacks with NO CLI entry
  (deauth, beacon-spam run, karma, evil portal, NRF24, FM) still START via one `menurun` (one tap, the
  user never touches the knob) and run as on-device screens — a Bruce-architecture limit, not navigation.

## 2026-12-05 · session 9c · interactive targeted control (branch `dev`)
User: "when it scans for wifis it should return the wifis to my phone and I select what to do — for
every function." Bruce builds its selection lists (scan results, target menus) with loopOptions, which
the firmware already surfaces via `menu`/`menusel`; with the `radioshare` cap Wi-Fi keeps the link. So
no firmware change — launch the feature, poll `menu`, render each live list as a native phone picker.
- ScannedAP parsing + BruceMenu.scannedAPs/looksLikeScan; startInteractive(path) via one menurun.
- menuRows renders scan lists as rich AP rows (signal bars, lock, security·ch); WiFiDirectPanel has a
  "Scan & pick a target" button → WiFi › Wifi Atks → scan list → tap AP → Deauth/… → runs.
- Mock simulates the whole flow; default mock now advertises `radioshare` (shipping-firmware faithful);
  two legacy pause tests use make(legacy:)/makeModel(legacy:). 93 Core tests pass; iOS CI green.
- General: every loopOptions feature's lists already come back as tappable rows (BLE scan→device,
  RF, Wardriving targets, Enhanced Deauth target list). Wi-Fi got the premium AP rendering; others use
  the generic live rows. Add more "Scan & pick" entry points by pointing startInteractive at their path.
- NOT YET promoted/released — new scope on top of the already-released v0.6.0. Verify on the iPhone,
  then promote dev→main + cut a release when ready.

## 2026-12-05 · session 9d · device file manager + handshake → phone (branch `dev`)
User: pull a captured handshake to the phone, and make the file explorer a real manager
(view/edit/download/upload) like the old WebUI. Backend (fs.ls/get/put/rm) already existed; this is UI + wrappers.
- AppModel+Files.swift: browser state + fsBrowse/Enter/Up, fsUpload, fsDownload (→ temp URL for share),
  fsDelete, fsReadText/fsSaveText, pullLatestHandshake() (newest .pcap from BrucePCAP/handshakes|ProbeData).
- DeviceFilesView: breadcrumb + up, folder/file rows (icons/sizes), upload+refresh toolbar, file sheet
  (text editor w/ Save, or binary info) + Download/Delete, "Pull latest handshake". Linked from Home.
  WiFiDirectPanel also has "Pull latest handshake". RemoteFileInfo now Identifiable.
- Mock seeds BrucePCAP/handshakes/*.pcap; 96 Core tests pass; iOS CI green.
- No firmware change. Handshakes save on-device to /littlefs/BrucePCAP/handshakes/HS_<mac>_<ssid>.pcap
  (karma_attack.cpp); the manager/pull reach them over BLE (≤1 MB fs cap).
- NOT YET promoted/released — ready on dev on top of v0.6.1. Promote+release as v0.6.2 on the user's word.

## 2026-12-05 · session 9e · wardrive map shows past/local drives (branch `dev`)
User wardrove on the T-Embed standalone and saw no networks on the map. Cause: a local drive saves a
WiGLE CSV to /littlefs/BruceWardriving/<ts>_wardriving.csv and never streams to the phone; the map only
plotted live wd.net events (that path works: wd.net → addNetwork → map).
- WigleCSV.parse (quoted fields, AuthMode → bucket), Wardrive.merge (dedup by BSSID, idempotent, no XP
  double-count), Wardrive.bounds. AppModel+WardriveImport: importWardriveCSV / importWardriveFromDevice
  (pulls every BruceWardriving CSV over fs.get) / clearWardriveMap.
- WardriveView: "Load from device" + "Import CSV" (iPhone WiGLE file) + "Clear map"; map auto-fits.
- Mock seeds BruceWardriving/*.csv; 98 Core tests pass; iOS CI green. No firmware change.
- NOT YET promoted/released — ready on dev on top of v0.6.2. Promote+release as v0.6.3 on the user's word.

## 2026-12-06 · session 10 · v0.7.0 app cleanup + Evil Portal HTML + restricted-link UI (branch `dev`)
User: add a custom Evil Portal HTML from the phone; keep the link alive (STOP-only) instead of disconnecting;
cleaner Wi-Fi page; remove Activity/logs from Home and make it cleaner; app version at the bottom; firmware
version in System Monitor.
- Home (HomeView): removed the Activity section; added a version footer (app version + firmware line when
  connected) and a persistent Evil Portal banner (Open / Stop) shown whenever `portalOn`, so a running portal
  is always reachable/stoppable even after navigating away.
- Evil Portal (EvilPortalView): now has the "Captive page" picker + **Import HTML…** (wires the existing
  AppModel+RemoteControl template backend — refresh/import/set/delete) and passes the chosen template to
  `startEvilPortal`. Shows a yellow "link limited to STOP" note when `linkLimited`.
- Restricted link: Core handles the new `link.limited` event (Protocol/DeviceLink/AppModel), sets `linkLimited`,
  resets it on disconnect/portal-off. Mirrors firmware v0.7.
- System Monitor: firmware version (deviceInfo.firmware) shown in the overview card.
- Wi-Fi panel (DirectModuleViews): regrouped into Scan & sniff / Attacks / Capture; new BigButtonLabel.
- Pixie tab added to the BruceMenuTree mirror (and emulator.html) as `Pixie › WPS Pixie-Dust`, reachable via
  the generic live-menu navigation (no app-specific screen yet).
- Version bumped to 0.7.0 (build 13). 104 Core tests pass on Linux. App builds via CI.
- NOT YET promoted/released — on dev. Promote dev→main + release v0.7.0 on the user's word (after hardware
  verification of the Pixie audit and the restricted link with the iPhone).

## 2026-12-06 · session 11 · v0.7.1 — Evil Portal full-teardown UX + Pixie moved (branch dev)
- portal.state `released` flag parsed (Protocol); AppModel.portalReleased tracks it (set on released:true, cleared
  on portal-off / disconnect). Home banner + EvilPortalView now say "BLE released for RAM — stop on the device;
  reconnects when it stops" and hide the phone Stop button while released (the link is down). Mirrors firmware v0.7.1.
- BruceMenuTree.swift + emulator.html: Pixie moved to between Wire Tools and iPhone.
- Version 0.7.1 (build 14). 104 Core tests pass on Linux.
- On dev; promote dev→main + release v0.7.1 on the user's word after phone verification.

## 2026-12-10 · Agent tab (Claude Code × LinuxKit) · in progress on `dev`
- Done: **Agent** tab (6th tab; custom `ElTabBar` because UITabBar hides tab 6 behind "More"). Start boots the
  embedded LinuxKit Debian (`LKHost`), then shows LinuxKit's xterm.js terminal full screen running
  `/usr/local/bin/embedlink-agent` → Claude Code (preinstalled in the rootfs; the user logs in with their Claude
  account on first start). Landing page: animated mascot, status pills, prompt ideas (tap = copy), CLAUDE.md
  editor (Documents/Agent/CLAUDE.md, reset to default), "what the agent did" log.
- `lilygo` CLI in Debian → loopback bridge (`AgentBridgeServer`, NWListener 127.0.0.1, random port, bearer token in
  Documents/.agent/bridge.env) → `AppModel.agentRun`: status, connect, sh, menu, tree, run, stop, nav, wardrive
  start/stop/status, gps, wifi scan, bt scan, ir/sub/nfc (captures auto-saved), led, tone, say, files, fs
  ls/get/put/rm, sys, toast, log. `toggleWardrive` refactored onto `startWardrive(mode:)`/`stopWardrive()`.
- Sandbox: Debian sees only its rootfs and the app's Documents at /mnt/iPhone (~/workspace/lilygo-files).
  Claude Code settings allow `lilygo` without prompts, deny reading the bridge token; auto-updates/telemetry off.
- Verified (Linux): 112 Core tests incl. 8 `AgentBridgeTests`; `lilygo` exit-code mapping against a stub server.
- CI green (run 48650609544, dev, macos-15 + Xcode 26.3): LinuxKit libs build, rootfs builds (Claude Code
  2.1.341, 238 MB gz), app links, `EmbedLink.ipa` = 246 MB (artifact `EmbedLink-ipa`). macos-26 runners never got
  assigned (GitHub capacity), so the build job runs on macos-15.
- Unverified on the iPhone (verify on hardware): Start/boot time, first rootfs import, memory with EmbedLink + emulator
  in one process (boot time, memory with EmbedLink + emulator in one process, OAuth login flow, keyboard layout).

## 2026-12-11 · Agent: headless Remote Control + pixel page · on `dev`
- The terminal is gone. Wake up boots Debian with `embedlink-init` as PID 1, which starts `embedlink-agentd`: it signs
  in (`claude auth login`, the app shows the link and passes the pasted code through a FIFO) and runs
  `claude remote-control --name "T-Embed agent"`. You talk to it from the Claude app; EmbedLink stays alive in the
  background through the silent-audio keep-alive (`setAgentAwake`). Put to sleep / Wake up again without rebooting.
- New Agent page: pixel habitat (original ember creature with a starburst, a tiny T-Embed whose LED ring shows the
  BLE link), speech-bubble status, chunky pixel buttons, sign-in steps, "On the T-Embed" log. Pixelify Sans (OFL).
- Verified (Linux): 114 Core tests; `Agent/tests/test-agentd.sh` (fake claude: bad/good code, running, stop, restart).
- Verify on hardware: busybox init with our wrapper; `script`/pty and FIFO under LinuxKit; Remote Control's real
  output (the session URL regex; without it the page still says "pick T-Embed agent in the Claude app"); background
  CPU limits while Claude works with the screen off; sign-in code round trip.

## v0.11 (2026-12-12): pixel look everywhere + new pages

- Theme: `Color.el*` now map to the Pix palette, `PixelFrame` replaces rounded rects, Pixelify Sans everywhere
  (semantic fonts replaced), UIKit nav bars / segmented controls styled in `EmbedLinkApp.pixelAppearance()`.
  Home is a list (`PixListRowLabel`).
- `Features/PixelFeatures.swift`: Keyboard and mouse (OS toggle win/mac/linux in blue/gray/orange, live vs compose in
  green/red, US layout, super keys, shortcut chips, trackpad + scroll strip), Payloads (import, run, stop), Scroll wheel,
  Lock and look, Screen tab (cable only, `ScreenMirror` rasterizer in Core, tested on Linux).
- Agent: `AgentProgress` (Core, tested) → steps + percentage on the Agent page; local notifications when Claude is
  ready / needs sign-in / failed.
- Core tests: 126 pass on Linux. Unverified on an iPhone: everything above.

## v0.12 (2026-12-13)

- `MuxTransport` (app target): NWListener on 127.0.0.1:62790 for the no-adapter cable (T-Embed connects through
  usbmux). `FirstReadyTransport` (core, tested) combines it with `MIDITransport` as the USB side of `DualTransport`.
- Screen tab polls `scr` in slices with CRC, over Bluetooth too.
- Releases: `.github/workflows/release.yml` publishes a pre-release from main whenever `MARKETING_VERSION` is new.
- **Open:** first iPhone test connected but dropped back to "Connecting…"; handle NWConnection `.waiting` and log
  MuxTransport state changes once the drop reason is known.

## v0.13 (2026-12-13)

- 0.13.0: `FeatureAccess` / `LinkKind` (none / bluetooth / cable) with tests; Home hides features when not
  connected; Screen tab removed; cable runs never pause the link.
- 0.13.1: live T-Embed screen (`DeviceScreenPanel`, rendered from the `scr` log) with knob buttons; Bruce text
  prompts as a sheet (`DevicePrompt`, `prompt.answer`).
- 0.13.2: cable Home = screen + buttons only.
- 0.13.3: Bluetooth Home lists the Bluetooth-safe features again; "T-Embed" rows on both links (Task manager, File
  manager, T-Embed settings = Bruce Config, Lock and look, Settings; Keyboard greyed on the cable). Pushed screen
  (`scr.sub` / `scr.f`), decoding + drawing off the main thread, text lines from the same log
  (`ScreenMirror.textLines`), screen panels ref-counted (`watchScreen`), faster `LineFramer`, 128 KB incoming lines,
  quiet polling requests. 135 core tests pass. **Untested on the iPhone.**

## v0.16 (2026-12-22)

- `BLETransport`: `CBError.peerRemovedPairingInformation`, or encryption refused three times in a row, now shows "Forget
  This Device" steps on Home (`.unavailable`, multi-line) and retries every 6 s, so it connects by itself afterwards.
  A single declined pairing prompt still just retries. **Untested on the iPhone.**
