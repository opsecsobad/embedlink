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

## In progress
- First CI run of the app target (fix compile errors from `gh run view --log-failed`).

## Exact next step (resume here)
1. `gh run list --workflow ios.yml`; if failed: `gh run view <id> --log-failed | grep error:`, fix, commit, push.
2. When green: `gh run download --name EmbedLink-ipa --dir ios/dist`.
3. PROTOCOL.md "Proposed changes" (append only): crc32 text = 8 lowercase hex (zlib CRC-32); device-originated request
   ids ≥ 1,000,000; `cfg.set knob.mode` = volume|camera; optional D→P `cfg` echo; `cap` may carry the request `id`;
   phone's own alarm-sound setting wins over `alarm.sound`.

## Blockers
- None.

## Verified vs unverified
- Verified (Linux): everything in `EmbedLinkCore` (51 tests incl. end-to-end AppModel ⇄ DeviceLink ⇄ MockPeripheral).
- Unverified until CI is green: the SwiftUI/UIKit app target (cannot compile on Linux). Never run on a real iPhone yet.
