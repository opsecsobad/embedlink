import Foundation

/// Which layout the Remotes screen draws for an `.ir` file (emulator `pgRemote`).
public enum RemoteKind: String, Sendable, Codable {
    case tv, ac, led, generic

    /// Icon tint in the remotes list (emulator colors).
    public var tintHex: String {
        switch self {
        case .tv: return "#0a84ff"
        case .ac: return "#64d2ff"
        case .led: return "#bf5af2"
        case .generic: return "#636366"
        }
    }
}

/// Semantic button roles so Flipper names ("Vol_up", "VOL+", "Ch_next"…) land on the right key.
public enum ButtonRole: String, CaseIterable, Sendable {
    case power, input, mute, up, down, left, right, ok, back, home, volUp, volDown, chUp, chDown, tempUp, tempDown, on, off

    public static func of(_ rawName: String) -> ButtonRole? {
        let n = rawName.lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        switch n {
        case "power", "pwr", "power_on_off", "on_off", "power_toggle": return .power
        case "input", "source", "src", "av", "tv_av", "input_source": return .input
        case "mute", "vol_mute": return .mute
        case "up", "arrow_up", "nav_up", "cursor_up": return .up
        case "down", "arrow_down", "nav_down", "cursor_down": return .down
        case "left", "arrow_left", "nav_left", "cursor_left": return .left
        case "right", "arrow_right", "nav_right", "cursor_right": return .right
        case "ok", "enter", "select", "center": return .ok
        case "back", "return", "exit": return .back
        case "home", "menu", "smart_hub": return .home
        case "vol+", "vol_up", "volume_up", "vol_plus", "volup", "vol_+": return .volUp
        case "vol_", "vol_dn", "vol_down", "volume_down", "vol_minus", "voldown", "vol__": return .volDown
        case "ch+", "ch_next", "ch_up", "channel_up", "ch_plus", "chup", "ch_+": return .chUp
        case "ch_", "ch_prev", "ch_down", "ch_dn", "channel_down", "ch_minus", "chdown", "ch__": return .chDown
        case "temp+", "temp_up", "temp_plus", "temp_+", "temp_hi": return .tempUp
        case "temp_", "temp_down", "temp_dn", "temp_minus", "temp__", "temp_lo": return .tempDown
        case "on", "light_on": return .on
        case "off", "light_off": return .off
        default:
            if n == "vol-" { return .volDown }
            if n == "ch-" { return .chDown }
            if n == "temp-" { return .tempDown }
            return nil
        }
    }
}

/// Named LED-strip colors → hex for the color dots.
public enum LEDColors {
    public static let map: [String: String] = [
        "red": "#ff3b30", "green": "#34c759", "blue": "#0a84ff", "white": "#ffffff", "orange": "#ff9500",
        "cyan": "#5ac8fa", "purple": "#af52de", "pink": "#ff2d55", "yellow": "#ffd60a", "magenta": "#ff2dd4",
        "violet": "#8e5cf7", "teal": "#30b0c7", "warm": "#ffcc80", "warm_white": "#ffe0b2", "lime": "#a4e400",
        "light_blue": "#64d2ff", "dark_blue": "#3634a3", "aqua": "#00c7be",
    ]

    public static func hex(for name: String) -> String? {
        let n = name.lowercased().replacingOccurrences(of: " ", with: "_")
        if let h = map[n] { return h }
        // "Red2", "Color_Red"
        for (k, v) in map where n.contains(k) && !n.contains("bright") { return v }
        return nil
    }
}

/// Layout model computed from an IR file; the SwiftUI view just renders it.
public struct RemoteLayout: Equatable, Sendable {
    public var kind: RemoteKind
    public var signals: [IRSignal]

    public init(file: IRFile, fileName: String) {
        signals = file.signals
        kind = Self.classify(signals: file.signals, fileName: fileName)
    }

    public static func classify(signals: [IRSignal], fileName: String) -> RemoteKind {
        let roles = Set(signals.compactMap { ButtonRole.of($0.name) })
        let lowerFile = fileName.lowercased()
        if roles.contains(.tempUp) || roles.contains(.tempDown) || ["_ac", "ac_", "aircon", "daikin", "climate", "heatpump"].contains(where: lowerFile.contains)
            || lowerFile.hasSuffix("ac.ir")
        {
            return .ac
        }
        let colorCount = signals.filter { LEDColors.hex(for: $0.name) != nil }.count
        if colorCount >= 2 { return .led }
        if roles.contains(.power) && (roles.contains(.volUp) || roles.contains(.up) || roles.contains(.chUp)) { return .tv }
        return .generic
    }

    public func signal(_ role: ButtonRole) -> IRSignal? {
        signals.first { ButtonRole.of($0.name) == role }
    }

    /// Roles drawn as dedicated TV controls.
    public static let tvRoles: Set<ButtonRole> = [.power, .input, .mute, .up, .down, .left, .right, .ok, .back, .home, .volUp, .volDown, .chUp, .chDown]

    /// TV buttons not covered by the D-pad/rockers (drawn as chips).
    public var tvExtras: [IRSignal] {
        signals.filter { sig in
            guard let r = ButtonRole.of(sig.name) else { return true }
            return !Self.tvRoles.contains(r)
        }
    }

    public var ledColorSignals: [(IRSignal, String)] {
        signals.compactMap { s in LEDColors.hex(for: s.name).map { (s, $0) } }
    }

    public var ledOtherSignals: [IRSignal] {
        signals.filter { s in
            LEDColors.hex(for: s.name) == nil && ButtonRole.of(s.name) != .on && ButtonRole.of(s.name) != .off
        }
    }

    /// "LG_TV.ir" → "LG TV"
    public static func displayName(fileName: String) -> String {
        var s = fileName
        if let dot = s.lastIndex(of: ".") { s = String(s[..<dot]) }
        return s.replacingOccurrences(of: "_", with: " ")
    }
}

/// AC temperature shown on the AC layout (16…30 °C), tracked locally.
public struct ACState: Equatable, Sendable {
    public var temp: Int = 22
    public init(temp: Int = 22) { self.temp = temp }
    public mutating func apply(_ role: ButtonRole?) {
        if role == .tempUp { temp = Swift.min(30, temp + 1) }
        if role == .tempDown { temp = Swift.max(16, temp - 1) }
    }
}
