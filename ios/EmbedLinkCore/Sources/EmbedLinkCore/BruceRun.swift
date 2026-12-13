import Foundation

/// Bruce features the app does natively, with the result coming back to the phone.
public enum BruceNative: Sendable, Equatable {
    case learnIR, recordSub, readNFC, scanBLE

    public static func match(_ path: [String]) -> BruceNative? {
        switch path {
        case ["IR", "IR Read"]: return .learnIR
        case ["RF", "Scan/copy"]: return .recordSub
        case ["RFID", "Read tag"]: return .readNFC
        case ["BLE", "BLE Scan"]: return .scanBLE
        default: return nil
        }
    }

    public var note: String {
        switch self {
        case .learnIR: return "Point a remote at the T-Embed — the signal comes back to the phone"
        case .recordSub: return "Recording Sub-GHz — the capture comes back to the phone"
        case .readNFC: return "Hold a tag to the T-Embed — the data comes back to the phone"
        case .scanBLE: return "Scanning — results are in the Finder tab"
        }
    }
}

extension AppModel {
    /// "Just send the command": opens a Bruce feature with one `menurun` line. The device walks the menus
    /// itself (no round trips). Read features run natively so their result comes back to the phone.
    @discardableResult
    public func runBruce(_ path: [String]) async -> Bool {
        guard requireLink() != nil, !bruceBusy, !path.isEmpty else { return false }
        guard allows(path) else {
            showToast("🔌 \(path.last!) needs the USB cable (Bluetooth can't run it)")
            return false
        }
        clearFeatureText()
        if let native = BruceNative.match(path) {
            switch native {
            case .learnIR: learnIR()
            case .recordSub: recordSub()
            case .readNFC: readNFC()
            case .scanBLE: scanBluetooth()
            }
            showToast(native.note)
            return true
        }
        let line = "menurun " + path.joined(separator: "|")
        // Over the cable the link doesn't use Bluetooth, so nothing pauses it (v0.13 antenna mode).
        if let first = path.first, linkMedium != .usb, BruceApp.pausesLink(path, radioShare: deviceInfo?.has("radioshare") == true) {
            // This feature takes the radio (or, before v0.5, the RAM): the device drops the link right after it.
            Task { _ = await self.bruceShell(line, timeout: 3) }
            bruceRun = path
            bruceMenu = nil
            logActivity("T-Embed › \(path.joined(separator: " › ")) (link paused)")
            showToast("🔵 \(path.last!) is running on the T-Embed — the link reconnects when you leave \(first)")
            return true
        }
        bruceBusy = true
        defer { bruceBusy = false }
        guard let out = await bruceShell(line, timeout: 10) else {
            showToast("⚠️ The T-Embed didn't answer")
            return false
        }
        if out.contains("Command not found") || out.contains("not found at") {
            // Older firmware without `menurun`: walk the menus from the phone.
            bruceBusy = false
            let n = await runBrucePath(path)
            if n == path.count, let last = path.last, let m = bruceMenu, let i = m.index(of: last), m.title != last {
                selectBruceOption(i)
            }
            bruceRun = path
            return n > 0
        }
        if let r = out.range(of: "menurun: ") {
            let why = out[r.upperBound...].split(separator: "\n").first.map(String.init) ?? "failed"
            showToast("⚠️ \(why)")
            bruceRun = nil
            return false
        }
        bruceRun = path
        logActivity("T-Embed › \(path.joined(separator: " › "))")
        return true
    }

    /// Back out of the running feature (one Back press; repeat for deeper screens).
    public func stopBruce() {
        bruceNav(.esc)
        bruceRun = nil
        clearFeatureText()
    }

    /// Killswitch: reboots the T-Embed even when its UI is frozen (handled in the BLE callback).
    public func rebootDevice() {
        guard let link = requireLink() else { return }
        link.send(Message("reboot", id: link.makeID(), ["force": .bool(true)]))
        logActivity("Rebooted the T-Embed")
        showToast("🔄 Rebooting the T-Embed…")
    }
}
