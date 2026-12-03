import Foundation

/// Hot/cold math shared by the Finder tab and the simulator (emulator `heatOf`, `heatLbl`, `heatCol`).
public enum Heat {
    /// −92 dBm → 0, −42 dBm → 1.
    public static func of(rssi: Int) -> Double { min(1, max(0, Double(rssi + 92) / 50)) }

    public static func label(_ q: Double) -> String {
        if q > 0.86 { return "ON TOP OF IT" }
        if q > 0.7 { return "HOT" }
        if q > 0.55 { return "WARM" }
        if q > 0.4 { return "LUKEWARM" }
        if q > 0.25 { return "COLD" }
        return "FREEZING"
    }

    /// Hue in degrees (blue 220 → red 0).
    public static func hue(_ q: Double) -> Double { (220 - 220 * min(1, max(0, q))).rounded() }

    /// Rough log-distance estimate in metres.
    public static func distance(rssi: Int) -> Double { pow(10, Double(-45 - rssi) / 22) }

    /// Simulated RSSI at a distance (used by MockPeripheral), without noise.
    public static func rssi(atDistance d: Double, txPower: Double = -45, n: Double = 22) -> Int {
        Int((txPower - n * log10(max(d, 0.2))).rounded())
    }
}

/// A device found by `bt.scan`.
public struct FoundDevice: Equatable, Sendable, Identifiable {
    public var mac: String
    public var name: String
    public var rssi: Int
    public var id: String { mac }

    public init(mac: String, name: String, rssi: Int) {
        self.mac = mac
        self.name = name
        self.rssi = rssi
    }

    /// Emoji like the emulator's list.
    public var emoji: String {
        let n = name.lowercased()
        if n.contains("airpods") || n.contains("buds") || n.contains("headphone") || n.contains("wh-") { return "🎧" }
        if n.contains("watch") { return "⌚" }
        if n.contains("tile") || n.contains("airtag") || n.contains("tag") || n.contains("key") { return "🔑" }
        if n.contains("dualsense") || n.contains("controller") || n.contains("xbox") { return "🎮" }
        if n.contains("jbl") || n.contains("speaker") || n.contains("bose") || n.contains("flip") { return "🔊" }
        if n.contains("tv") || n.contains("webos") { return "📺" }
        if n.contains("iphone") || n.contains("pixel") || n.contains("galaxy") { return "📱" }
        return "❔"
    }
}

/// Live tracking state (smoothed heat + trend over the last 8 samples).
public struct TrackState: Equatable, Sendable {
    public var mac: String
    public var rssi: Int
    public var heat: Double
    public var history: [Double] = []

    public init(mac: String, rssi: Int) {
        self.mac = mac
        self.rssi = rssi
        heat = Heat.of(rssi: rssi)
    }

    public mutating func update(rssi r: Int) {
        rssi = r
        heat = heat * 0.5 + Heat.of(rssi: r) * 0.5
        history.append(heat)
        if history.count > 8 { history.removeFirst() }
    }

    public enum Trend: Equatable, Sendable { case warmer, colder, steady }

    public var trend: Trend {
        guard history.count > 4, let f = history.first, let l = history.last else { return .steady }
        let d = l - f
        if d > 0.04 { return .warmer }
        if d < -0.04 { return .colder }
        return .steady
    }

    public var trendText: String {
        switch trend {
        case .warmer: return "🔥 Getting warmer"
        case .colder: return "🧊 Getting colder"
        case .steady: return "… steady"
        }
    }

    public var distanceText: String { String(format: "≈ %.1f m away", Heat.distance(rssi: rssi)) }
}
