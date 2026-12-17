# ios/: EmbedLink iPhone app (SwiftUI, sideloaded via SideStore)

Read `../CLAUDE.md` and `../PROTOCOL.md` first. **`../emulator.html` is the design spec.** Match its screens, copy, flows and look (dark iOS style, orange `#ff7a1a` accent, the five tabs). Search it for `pgHome`, `pgRemotes`, `pgFinder`, `pgDrive`, `pgTerm`, `pgSettings`, etc.

## Layout

```
ios/
  project.yml            XcodeGen spec (the source of truth; no hand-edited .xcodeproj in git)
  EmbedLink/             app sources
    App/                 EmbedLinkApp.swift, AppState
    BLE/                 CoreBluetooth central, JSON Lines framing, protocol models (Codable)
    Features/            Home, Remotes, Finder, Wardrive, Terminal, Settings, FindPhone, SubGHz, NFC, Visualizer, Knob, FakeCall
    Storage/             file store (ir/, sub/, nfc/, wd/ in Documents), Flipper .ir/.sub parsers
    Audio/               silent keep-alive loop, alarm player, mic analyzer (FFT → 8 LED levels)
    Resources/           Assets, IR DB subset, sounds
    Features/Agent/      Agent tab (Claude Code in embedded LinuxKit Debian), AgentBridgeServer (127.0.0.1)
  Agent/                 everything the Agent tab needs besides Swift:
    LinuxKitBridge/      LKHost.{h,m}: boots LinuxKit headless (only header Swift sees)
    overlay/             RootfsPatch.bundle: lilygo CLI, embedlink-init (PID 1) + embedlink-agentd, Claude settings.
                         Applied to existing installs when manifest `version` grows: BUMP IT on every change.
    rootfs/              build.sh + agent-setup.sh: Debian (LinuxKit Debian edition) + Claude Code + agent layer
    scripts/             build-linuxkit.sh: LinuxKit static libs (macOS/Xcode only)
    tests/               test-agentd.sh: the daemon's state machine with a fake `claude` (runs on Linux)
    vendor.env           pinned LinuxKit fork + commit (GPL-3.0)
  EmbedLinkTests/        parser + protocol tests
  PROGRESS.md
```

## Tech

- Swift 6 / SwiftUI, **iOS 17+**, bundle id `com.embedlink.app` (placeholder; SideStore re-signs anyway).
- Info.plist: `UIBackgroundModes` = `bluetooth-central`, `audio`. Usage strings for Bluetooth, Microphone, Location (When In Use + Always for wardriving).
- CoreBluetooth central with state restoration (`CBCentralManagerOptionRestoreIdentifierKey`). Auto-reconnect. Request bonding (an encrypted characteristic read triggers pairing).
- **Keep-alive:** `AVAudioSession` `.playback` with `.mixWithOthers`, looping a silent buffer while connected. That lets the alarm start instantly in the background, never shows in Now Playing, and doesn't interrupt Spotify. Alarm: switch to a loud sound and ignore the silent switch.
- CallKit for Fake Call (CXProvider incoming call). Do **not** use PushKit.
- CoreLocation for GPS (1 Hz while `gps.want`). MapKit for the wardrive map. WiGLE CSV export plus share sheet. WiGLE upload stays behind a settings field for the user's own API token (empty by default).
- Visualizer: AVAudioEngine input tap → FFT (Accelerate) → 8 bands → `viz.f` at 20 Hz.
- Remotes: parse Flipper `.ir` (parsed and raw). Layouts for TV (D-pad, vol/ch rockers), AC (temp display), LED strip (color dots), generic grid. Send only the single signal. Small bundled IR DB subset with search (Flipper-IRDB is GPL-3.0; if you bundle data, note the license in Resources and keep it small).
- Storage choice: default Device / iPhone / Both, per-capture save sheet, per-file badge to move, "Sync favorites to device", all per PROTOCOL.md §8.
- Terminal: monospaced view, quick-command chips, history, `sh` messages.
- A **mock transport** (`MockPeripheral`) that simulates the device like the emulator does, so the UI is fully usable without hardware and in SwiftUI previews.

## Building the .ipa (there's no Mac here)

The machine is Linux with no Xcode. Route: **GitHub Actions `macos-latest`** in the project's GitHub repo (public since 2026-12-10). The workflow lives at the repo root, `../.github/workflows/ios.yml`, with `working-directory: ios`. `xcodegen generate` → `xcodebuild -scheme EmbedLink -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO` → zip `Payload/EmbedLink.app` into `EmbedLink.ipa` → upload as an artifact. SideStore signs it on the phone.
- The repo is the root project repo (`/home/larp/projects/lilygo`, branch `main`). Push to `origin main` when a milestone builds, then check the Actions run with `gh run list` / `gh run view --log-failed` and fix until it produces the `EmbedLink.ipa` artifact. Download it with `gh run download` into `ios/dist/` (gitignored). The repo is **public**: never commit secrets or personal data.
- Optional local alternative to evaluate and document (don't install system-wide without asking): **xtool** (SwiftPM-based iOS builds on Linux, needs Xcode.xip from the user's Apple account) or Docker. If a route works fully locally, use it.
- Since you can't compile UIKit/SwiftUI here: keep the code conservative and compile-clean, and put logic (framing, parsers, protocol models) in a plain Swift package target. **Build and test that part on Linux** with a Swift toolchain (for example the official `swift` Docker image; Docker is installed) so at least the core is verified.

## Agent tab (LinuxKit + Claude Code)

- LinuxKit (`opsecsobad/ios-linuxkit`, branch `debian-edition`, iSH-derived, GPL-3.0) is linked as static libs
  (`libish`, `libish_emu`, `libfakefs`, `libiSHApp`, `libarchive`), built by `Agent/scripts/build-linuxkit.sh` in CI.
  The kernel boots once per process (first Wake up). PID 1 is `embedlink-init`, which starts
  `embedlink-agentd` and execs busybox init. Since v0.14 the Agent page has a **Terminal** (LinuxKit's xterm view,
  `LKHost.terminalViewController`, launch command `/usr/local/bin/embedlink-console` = live agent logs, Ctrl-C = bash)
  and a **Log** sheet (`AgentController.logReport()`).
- `embedlink-agentd` runs Claude Code as **Remote Control** (`claude remote-control --name "T-Embed agent"`, in a
  pty via `script`); the user drives it from the Claude app while EmbedLink stays alive in the background
  (`AppModel.setAgentAwake` → silent-audio keep-alive). Sign-in: `claude auth login` with its stdin on a FIFO; the
  app shows the link and sends the pasted code. App ⇄ daemon files in `Documents/.agent`: `want` ("run|stop <id>"),
  `login-code`, `state.json` (`AgentDaemonStatus`), `claude.log`, `agentd.log`.
- The Agent page is pixel art (Pixelify Sans, SIL OFL, `Resources/Fonts`; habitat drawn on a 64 × 30 Canvas grid).
- `lilygo` (bash + curl in Debian) → `http://127.0.0.1:<port>/v1/run` with a bearer token from
  `Documents/.agent/bridge.env` (Documents = `/mnt/iPhone` in Debian) → `AppModel.agentRun` (EmbedLinkCore,
  tested on Linux in `AgentBridgeTests`). No new BLE messages: every command maps onto existing ones.
- CLAUDE.md for the agent: `Documents/Agent/CLAUDE.md` (default text in `AgentWorkspace.defaultClaudeMD`,
  editable in the app, symlinked into `~/workspace`).
- Debugging on the phone: LinuxKit logs with `NSLog` (`[LKHost]`, `[RootfsPatch]`); `idevicesyslog -p EmbedLink`.

## Rules

- Stay in `ios/`. Don't change `PROTOCOL.md` semantics; propose changes in its **Proposed changes** section.
- No secrets, no personal data, no analytics.
- `ios/` is no longer its own git repo. Commit in the root repo (`git -C /home/larp/projects/lilygo`), staging **only paths under `ios/` and `.github/`**, in small steps. Update `PROGRESS.md` after every milestone (done / in progress / next / blockers / what's verified vs. unverified).

## Done when

All screens from the emulator exist and work against `MockPeripheral`. The real BLE transport is implemented per PROTOCOL.md. The core package builds and its tests pass on Linux. The workflow and `BUILD.md` are ready so that one approved push produces an unsigned `EmbedLink.ipa`.
