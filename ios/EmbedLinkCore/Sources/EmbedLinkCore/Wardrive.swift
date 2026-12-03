import Foundation

/// One `wd.net` (§10).
public struct WardriveNetwork: Equatable, Sendable, Identifiable {
    public var bssid: String
    public var ssid: String
    public var security: String  // OPEN, WEP, WPA, WPA2, WPA3, …
    public var channel: Int
    public var rssi: Int
    public var lat: Double?
    public var lon: Double?
    public var seen: Date
    public var id: String { bssid }

    public init(bssid: String, ssid: String, security: String, channel: Int, rssi: Int, lat: Double?, lon: Double?, seen: Date = Date()) {
        self.bssid = bssid
        self.ssid = ssid
        self.security = security
        self.channel = channel
        self.rssi = rssi
        self.lat = lat
        self.lon = lon
        self.seen = seen
    }

    public init(message m: Message) {
        bssid = m.string("bssid") ?? ""
        ssid = m.string("ssid") ?? ""
        security = (m.string("sec") ?? "OPEN").uppercased()
        channel = m.int("ch") ?? 0
        rssi = m.int("rssi") ?? -100
        lat = m.double("lat")
        lon = m.double("lon")
        seen = Date()
    }

    /// Map/legend bucket.
    public var bucket: String {
        let s = security.uppercased()
        if s.contains("WPA3") { return "WPA3" }
        if s.contains("WEP") { return "WEP" }
        if s == "OPEN" || s == "NONE" || s.isEmpty { return "OPEN" }
        return "WPA2"
    }

    /// XP per emulator `wdStep`.
    public var xp: Int {
        switch bucket {
        case "WEP": return 50
        case "OPEN": return 6
        case "WPA3": return 10
        default: return 3
        }
    }

    /// WiGLE AuthMode column.
    public var wigleAuth: String {
        switch bucket {
        case "OPEN": return "[ESS]"
        case "WEP": return "[WEP][ESS]"
        case "WPA3": return "[WPA3-SAE-CCMP][ESS]"
        default: return security.uppercased() == "WPA" ? "[WPA-PSK-TKIP][ESS]" : "[WPA2-PSK-CCMP][ESS]"
        }
    }
}

public enum Achievement: String, CaseIterable, Sendable, Codable {
    case first, fifty = "50", oneFifty = "150", wep, open

    public var title: String {
        switch self {
        case .first: return "First Blood"
        case .fifty: return "Half Century"
        case .oneFifty: return "Road Warrior"
        case .wep: return "Fossil Hunter"
        case .open: return "Open Season"
        }
    }

    public var toast: String {
        switch self {
        case .first: return "First Blood — first network"
        case .fifty: return "Half Century — 50 networks"
        case .oneFifty: return "Road Warrior — 150 networks"
        case .wep: return "Fossil Hunter — found WEP in 2026"
        case .open: return "Open Season — 10 open networks"
        }
    }
}

/// Wardrive session state and gamification (XP, levels, achievements).
public struct WardriveSession: Equatable, Sendable {
    public var running = false
    public var mode = "WiFi"
    public var networks: [WardriveNetwork] = []
    public var trail: [GPSFix] = []
    /// XP and achievements persist across sessions.
    public var xp = 0
    public var achievements: [Achievement] = []
    public var deviceCount: Int?

    public init() {}

    public var openCount: Int { networks.filter { $0.bucket == "OPEN" }.count }
    public var wpa3Count: Int { networks.filter { $0.bucket == "WPA3" }.count }

    public static func level(xp: Int) -> Int { Int((Double(xp) / 25).squareRoot()) + 1 }
    public var level: Int { Self.level(xp: xp) }
    /// 0…1 progress to the next level.
    public var levelProgress: Double {
        let l = level
        let cur = 25 * (l - 1) * (l - 1), nxt = 25 * l * l
        return Double(xp - cur) / Double(max(1, nxt - cur))
    }

    public struct AddResult: Equatable, Sendable {
        public var isNew: Bool
        public var newAchievements: [Achievement]
        public var leveledUpTo: Int?
    }

    /// Adds/updates a network (dedup by BSSID; keeps the strongest RSSI position).
    @discardableResult
    public mutating func add(_ n: WardriveNetwork) -> AddResult {
        if let i = networks.firstIndex(where: { $0.bssid == n.bssid }) {
            if n.rssi > networks[i].rssi {
                var u = n
                u.seen = networks[i].seen
                networks[i] = u
            }
            return AddResult(isNew: false, newAchievements: [], leveledUpTo: nil)
        }
        let before = level
        networks.append(n)
        xp += n.xp
        var got: [Achievement] = []
        func give(_ a: Achievement, _ cond: Bool) {
            if cond && !achievements.contains(a) {
                achievements.append(a)
                got.append(a)
            }
        }
        give(.first, networks.count >= 1)
        give(.fifty, networks.count >= 50)
        give(.oneFifty, networks.count >= 150)
        give(.wep, networks.contains { $0.bucket == "WEP" })
        give(.open, openCount >= 10)
        return AddResult(isNew: true, newAchievements: got, leveledUpTo: level > before ? level : nil)
    }

    public mutating func addFix(_ f: GPSFix) {
        trail.append(f)
        if trail.count > 2000 { trail.removeFirst(trail.count - 2000) }
    }
}

/// WiGLE CSV (format 1.4), accepted by wigle.net uploads.
public enum WigleCSV {
    public static func header(appRelease: String = EmbedLinkProtocol.appVersion) -> String {
        "WigleWifi-1.4,appRelease=\(appRelease),model=T-Embed CC1101,release=Bruce+EmbedLink,device=EmbedLink,display=,board=ESP32-S3,brand=LilyGO\n"
            + "MAC,SSID,AuthMode,FirstSeen,Channel,RSSI,CurrentLatitude,CurrentLongitude,AltitudeMeters,AccuracyMeters,Type\n"
    }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    public static func escape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    public static func csv(_ networks: [WardriveNetwork], altitude: Double = 0, accuracy: Double = 5) -> String {
        var out = header()
        for n in networks {
            guard let lat = n.lat, let lon = n.lon else { continue }
            let row = [
                n.bssid.lowercased(), escape(n.ssid), n.wigleAuth, dateFormatter.string(from: n.seen), String(n.channel),
                String(n.rssi), String(format: "%.6f", lat), String(format: "%.6f", lon), String(format: "%.0f", altitude),
                String(format: "%.0f", accuracy), "WIFI",
            ]
            out += row.joined(separator: ",") + "\n"
        }
        return out
    }

    public static func fileName(date: Date = Date(), count: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "wardrive_\(f.string(from: date))_\(count).csv"
    }
}
