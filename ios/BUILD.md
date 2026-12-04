# Building and installing EmbedLink (no Mac needed)

## 1. Get the .ipa from GitHub Actions

The workflow `.github/workflows/ios.yml` runs on every push to `main` that touches `ios/`
(or by hand: **Actions › iOS app › Run workflow**). It:

1. runs the `EmbedLinkCore` tests (`swift test`),
2. generates the Xcode project from `ios/project.yml` with XcodeGen,
3. builds `EmbedLink.app` for `iphoneos` with code signing **off**,
4. zips it as `Payload/EmbedLink.app` → `EmbedLink.ipa` and uploads it as the artifact **EmbedLink-ipa**.

From this machine:

```sh
gh run list --workflow ios.yml --limit 3
gh run watch                      # follow the newest run
gh run view --log-failed          # if it failed
gh run download --name EmbedLink-ipa --dir ios/dist   # → ios/dist/EmbedLink.ipa (gitignored)
```

The repo is **private**. Keep it that way: the artifact is only visible to you.

## 2. Install with SideStore

1. Copy `EmbedLink.ipa` to the iPhone (AirDrop, iCloud Drive, or a Files share).
2. SideStore › **My Apps** › **+** › pick `EmbedLink.ipa`. SideStore signs it with your free Apple ID.
3. A free Apple ID signature lasts **7 days**: refresh in SideStore before then (the app keeps its data).
4. First launch: allow Bluetooth. Microphone (Visualizer) and Location (wardriving) are asked when first used.
   For wardriving with the screen locked, choose **Always** for location when iOS offers it.

## 3. Pair with the T-Embed

1. Flash the EmbedLink firmware (see `firmware/PROGRESS.md` / web flasher).
2. On the T-Embed: **iPhone › Phone Link**. In the app: **Home › Connect**.
3. iOS shows a pairing request the first time (the link is encrypted and bonded). Accept it.
4. Afterwards the app reconnects by itself (also after relaunch, as long as you didn't tap Disconnect).

No hardware yet? **Home › Storage & Settings › Simulated T-Embed** runs every screen against a built-in
simulated device (`MockPeripheral`), including Find Phone, captures, scanning and wardriving.

## Files

- Phone storage is `Documents/<ir|sub|nfc|js|badusb|wd>/` and is visible in the **Files** app
  (On My iPhone › EmbedLink). Files dropped there show up in the app on the next launch/foreground.
- **Settings › Import files…** or "Open in EmbedLink" from the share sheet also adds files.

## Local alternatives (evaluated, not used)

- **xtool** (SwiftPM-based iOS builds on Linux) needs the Xcode SDK extracted from `Xcode.xip`, which
  must be downloaded with your Apple ID. Possible later; GitHub Actions avoids handling that file.
- **Docker** can only run Linux Swift: good for `EmbedLinkCore` tests, not for UIKit/SwiftUI.
- Core tests locally: `ios/scripts/test-core-linux.sh`.
