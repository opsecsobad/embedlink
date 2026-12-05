import Foundation

// v0.6 interactive / targeted control. Bruce's own features build their selection lists (scanned Wi-Fi
// networks, BLE devices, target menus) with loopOptions, which the firmware surfaces through `menu` and
// drives with `menusel` — the same path the remote menu already uses. So "scan, send the results to my
// phone, I pick the target and the action" needs no new firmware: launch the feature, then render each
// live list it produces as a native picker and tap a row. This file adds the structured parsing + a
// launcher; the live polling already runs while a feature is on screen.

/// One scanned Wi-Fi network, parsed from a Bruce atk-picker label like
/// `#HomeWiFi (-42|WPA2/PSK|ch.6)` ('#' = encrypted).
public struct ScannedAP: Equatable, Sendable, Identifiable {
    public var index: Int          // option index to pass to menusel
    public var ssid: String
    public var rssi: Int?
    public var security: String?
    public var channel: Int?
    public var locked: Bool
    public var id: Int { index }

    /// 0…4 signal bars from RSSI (−90…−40 dBm).
    public var bars: Int {
        guard let r = rssi else { return 0 }
        switch r {
        case ..<(-85): return 1
        case ..<(-75): return 2
        case ..<(-65): return 3
        default: return 4
        }
    }
}

extension BruceMenu {
    /// The options parsed as scanned networks, when this live list looks like a Wi-Fi scan result.
    public var scannedAPs: [ScannedAP] {
        let aps = options.enumerated().compactMap { ScannedAP(label: $1, index: $0) }
        // Treat it as a scan list only if most rows parsed as APs (ignore trailing "Main Menu" etc.).
        return aps.count >= max(1, options.count - 2) && aps.contains(where: { $0.rssi != nil }) ? aps : []
    }
    public var looksLikeScan: Bool { !scannedAPs.isEmpty }

    /// Options that are not navigation (Main Menu / Back) — the real, actionable rows.
    public var actionableOptions: [(index: Int, label: String)] {
        options.enumerated().compactMap { BruceMenu.isNavigation($0.element) ? nil : ($0.offset, $0.element) }
    }
}

extension ScannedAP {
    init?(label raw: String, index: Int) {
        let locked = raw.hasPrefix("#")
        var s = raw
        if locked { s.removeFirst() }
        s = s.trimmingCharacters(in: .whitespaces)
        if BruceMenu.isNavigation(s) { return nil }
        // Split off a trailing "(rssi|security|ch.N)" group if present.
        guard let open = s.lastIndex(of: "("), s.hasSuffix(")") else { return nil }
        let name = String(s[..<open]).trimmingCharacters(in: .whitespaces)
        let inner = String(s[s.index(after: open)..<s.index(before: s.endIndex)])
        let parts = inner.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 1, !name.isEmpty else { return nil }
        let rssi = Int(parts[0])
        guard rssi != nil else { return nil } // first field must be an RSSI number to count as an AP
        self.index = index
        self.ssid = name
        self.rssi = rssi
        self.security = parts.count > 1 ? parts[1] : nil
        self.channel = parts.count > 2 ? Int(parts[2].replacingOccurrences(of: "ch.", with: "")) : nil
        self.locked = locked
    }
}

extension AppModel {
    /// Launch an interactive feature (e.g. ["WiFi","Wifi Atks"]) and leave the T-Embed on its first
    /// selection list. `runBruce` sends one `menurun`, sets `bruceRun`, and the Bruce view then polls
    /// `menu` so every list the feature builds (scan results, target menu) comes back to the phone live.
    public func startInteractive(_ path: [String]) {
        Task {
            if await runBruce(path) { await refreshBruceMenu() }
        }
    }
}
