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

## In progress
- Nothing half-written. Was about to add small Core additions, then the SwiftUI app.

## Exact next step (resume here)
1. Core additions in `AppModel.swift` / `FileStore.swift` (then add tests, run `scripts/test-core-linux.sh`, commit):
   - persist auto-connect: key `el.auto` set true in `connect()` (line ~255) / false in `disconnect()` (line ~263);
     add `public func autoConnectIfNeeded()` that calls `connect()` if set.
   - `FileStore.rescan()`: adopt files dropped into Documents/<kind>/ (Files app) as `.phone` entries; call from
     `AppModel.init` and a public `refreshLocalFiles()`.
   - `AppModel.importFile(name:data:)` for a `.fileImporter` in Remotes/Settings.
   - `ToneSynth` (Core): build WAV `Data` (16-bit PCM) for silence (keep-alive), siren (900 Hz ±380, 1.3 Hz LFO,
     sawtooth), horn (440 Hz square, 3 Hz LFO) — used by AVAudioPlayer(data:) in the app.
2. App target `ios/EmbedLink/` (Swift 5 language mode for the app target to avoid Swift 6 runtime isolation
   crashes in AVAudioEngine/CoreLocation/CoreBluetooth callbacks; Core stays Swift 6):
   - `App/EmbedLinkApp.swift` (@MainActor @main; AppServices + AppModel; store root = Documents; `.environment(model)`,
     dark scheme, tint #ff7a1a; autoConnectIfNeeded on appear), `App/RootView.swift` (TabView Home/Remotes/Finder/
     Wardrive/Terminal; overlays: toast, alarm (flashing red), fallback call screen, save sheet `.sheet(item:)`).
   - `UI/Theme.swift` (Color(hex:), card/pill/badge/seg/chip/tile/FlowLayout components).
   - `Features/`: HomeView, SettingsView (+ Simulator panel driving `model.mock`, WiGLE token, link log, GPS source,
     simulator toggle), FindPhoneView, SubGhzView, NFCView, VisualizerView, KnobView (outputVolume via KVO),
     FakeCallView, RemotesView + RemoteDetailView (TV/AC/LED/generic layouts from `RemoteLayout`), FinderView
     (radar + tracking gauge), WardriveView (SwiftUI Map iOS 17, MapPolyline + Annotations, stats, level, share CSV
     via UIActivityViewController), TerminalView, SaveSheet. Copy/strings straight from emulator.html.
   - `BLE/BLETransport.swift`: @MainActor NSObject, CB delegates `nonisolated` + `MainActor.assumeIsolated`;
     restore id, retrieve known/connected peripherals, scan NUS, subscribe TX (triggers pairing), write queue with
     write-without-response flow control, readRSSI every 2 s, auto-reconnect on disconnect.
   - `Audio/AudioService.swift` (keep-alive .playback+.mixWithOthers silent loop; alarm without mixing + AVSpeech
     "Put me down!"; mic tap → Task{@MainActor} samples), `Services/LocationService.swift`, `CallService.swift`
     (CXProvider, no PushKit; on error → model.fallbackCall), `WigleUploader.swift`, `AppServices.swift`.
   - `Resources/Assets.xcassets` (AppIcon PNG generated with python zlib, AccentColor).
3. `project.yml` (XcodeGen; iOS 17; bundle id com.embedlink.app; local package EmbedLinkCore; Info.plist keys:
   UIBackgroundModes bluetooth-central, audio, location; NSBluetoothAlwaysUsageDescription, NSMicrophoneUsageDescription,
   NSLocationWhenInUseUsageDescription, NSLocationAlwaysAndWhenInUseUsageDescription; UIFileSharingEnabled,
   LSSupportsOpeningDocumentsInPlace), `.github/workflows/ios.yml` (macos-latest: brew install xcodegen →
   xcodegen generate → swift test in EmbedLinkCore → xcodebuild -sdk iphoneos CODE_SIGNING_ALLOWED=NO → Payload zip →
   upload EmbedLink.ipa), `BUILD.md` (repo/push steps, SideStore install, xtool option needing Xcode.xip).
4. PROTOCOL.md "Proposed changes" (append only): crc32 text = 8 lowercase hex (zlib CRC-32); device-originated request
   ids ≥ 1,000,000 to disambiguate fs.chunk/fs.end; `cfg.set knob.mode` = volume|camera; optional D→P `cfg` echo
   (`{"t":"cfg","key":…,"val":…}`); `cap` may carry the request `id`; phone's own alarm-sound setting wins over `alarm.sound`.

## Blockers
- None for the code. Building the .ipa needs the user to approve creating a GitHub repo + push (or provide Xcode.xip for xtool).

## Verified vs unverified
- Verified (Linux): everything in `EmbedLinkCore` (51 tests incl. end-to-end AppModel ⇄ DeviceLink ⇄ MockPeripheral).
- Unverified: no iOS/SwiftUI code written yet.
