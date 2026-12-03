# iOS progress

## Done
- `EmbedLinkCore` Swift package (platform-independent, Swift 6 language mode): JSON value/parser, JSON Lines framer,
  CRC-32, PROTOCOL.md message builders + event parsing, `DeviceLink` (ids, replies, streams, timeouts, fs.put/get,
  phone-as-server for `iphone:` + `ir.get`), Flipper `.ir/.sub/.nfc` parsers, remote layouts, small IR DB,
  `FileStore`, WiGLE CSV + wardrive XP/achievements, finder heat math, FFT + spectrum analyzer,
  `MockPeripheral` (full simulated T-Embed), `@Observable AppModel` with all app logic.
- 51 XCTests, all passing on Linux (Swift 6.2.3).

## In progress
- SwiftUI app target (`EmbedLink/`), BLE transport, audio/location/CallKit services.

## Next
- XcodeGen `project.yml`, GitHub Actions workflow, BUILD.md.

## Blockers
- None. (Docker socket needs root/docker group, so the core is tested with a user-local swift.org toolchain instead.)

## Verified vs unverified
- Verified (Linux): everything in `EmbedLinkCore` via `scripts/test-core-linux.sh`.
- Unverified: nothing iOS-specific written yet.
