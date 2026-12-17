import Foundation

/// Constants and message builders for PROTOCOL.md v0.1.
public enum EmbedLinkProtocol {
    public static let version = 1
    public static let appName = "EmbedLink"
    /// The app's marketing version (Info.plist), sent in `hello` and the WiGLE CSV header; "0.4.0" without a bundle.
    public static let appVersion: String =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "0.4.0"

    /// Nordic UART Service UUIDs (§1).
    public static let serviceUUID = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
    public static let rxUUID = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"  // phone → device (write)
    public static let txUUID = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"  // device → phone (notify)
    public static let advertisedName = "Bruce"

    public static let maxLineBytes = 4096  // §12
    /// v0.13.3: what the app accepts from the device. Pushed screens over the cable are one ~33 KB line.
    public static let maxIncomingLineBytes = 128 * 1024
    public static let maxFileBytes = 1_048_576  // §12
    public static let maxDropBytes = 4_194_304  // v0.15: USB Drop files (firmware allows 4 MB under /littlefs/embedlink/drop/)
    public static let chunkRawBytes = 180  // §2
    public static let preferredMTU = 247

    /// Path prefix the device uses for phone storage (§8).
    public static let phoneRoot = "iphone:"
    public static let psramPath = "psram:"
    public static let littlefsRoot = "/littlefs"

    public static let errorCodes = ["unknown_type", "bad_args", "busy", "no_hw", "no_file", "crc", "too_big", "denied", "timeout"]
}

// MARK: - Shared enums

/// Where a file lives (§8 storage choice). Raw values match `storage.default`
/// (`device`/`phone`/`both`) plus `sd` for files only on the device's SD card.
public enum StorageLocation: String, CaseIterable, Codable, Sendable {
    case device, phone, both, sd

    public var hasPhoneCopy: Bool { self == .phone || self == .both }
    public var hasDeviceCopy: Bool { self == .device || self == .both || self == .sd }

    /// Emulator `WHERE_NAME`.
    public var displayName: String {
        switch self {
        case .device: return "LittleFS"
        case .phone: return "iPhone"
        case .both: return "LittleFS + iPhone"
        case .sd: return "SD Card"
        }
    }

    /// Badge text.
    public var badge: String {
        switch self {
        case .device: return "DEVICE"
        case .phone: return "IPHONE"
        case .both: return "BOTH"
        case .sd: return "SD"
        }
    }

    /// Next location when the user taps a file badge (emulator `cycleWhere`).
    public var next: StorageLocation {
        switch self {
        case .device: return .phone
        case .phone: return .both
        case .both: return .device
        case .sd: return .sd
        }
    }

    /// Short label for the "Default save" row.
    public var defaultLabel: String {
        switch self {
        case .device: return "Device (LittleFS)"
        case .phone: return "iPhone"
        case .both: return "Both"
        case .sd: return "SD Card"
        }
    }
}

/// File categories; the raw value is also the folder name on both sides
/// (`/littlefs/ir/…`, `iphone:/ir/…`, `Documents/ir/…`).
public enum FileKind: String, CaseIterable, Codable, Sendable {
    case ir, sub, nfc, js, badusb, wd, other

    public init(fileName: String) {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "ir": self = .ir
        case "sub": self = .sub
        case "nfc", "rfid": self = .nfc
        case "js": self = .js
        case "txt": self = .badusb
        case "csv": self = .wd
        default: self = .other
        }
    }

    public var folder: String { rawValue }
    public var label: String {
        switch self {
        case .ir: return "IR"
        case .sub: return "SUB"
        case .nfc: return "NFC"
        case .js: return "JS"
        case .badusb: return "TXT"
        case .wd: return "WD"
        case .other: return "FILE"
        }
    }

    public var devicePath: String { "\(EmbedLinkProtocol.littlefsRoot)/\(folder)" }

    /// File extensions for this kind (import filters, messages).
    public var extensions: [String] {
        switch self {
        case .ir: return ["ir"]
        case .sub: return ["sub"]
        case .nfc: return ["nfc", "rfid"]
        case .js: return ["js"]
        case .badusb: return ["txt"]
        case .wd: return ["csv"]
        case .other: return []
        }
    }

    public var extensionsText: String { extensions.map { "." + $0 }.joined(separator: "/") }
}

public enum AlarmSound: String, CaseIterable, Codable, Sendable {
    case siren, voice, horn
    public var label: String {
        switch self {
        case .siren: return "🚨 Siren"
        case .voice: return "😱 \"Put me down!\""
        case .horn: return "📯 Air horn"
        }
    }
}

public enum VizMode: String, CaseIterable, Codable, Sendable {
    case pulse, rainbow, spectrum
}

public enum KnobMode: String, CaseIterable, Codable, Sendable {
    case volume, camera
}

// MARK: - Outgoing (phone → device)

/// Builders for every phone→device message in PROTOCOL.md. `id` is filled by `DeviceLink`.
public enum Outgoing {
    public static func hello(id: Int) -> Message {
        Message("hello", id: id, ["app": .string(EmbedLinkProtocol.appName), "ver": .string(EmbedLinkProtocol.appVersion), "proto": .int(EmbedLinkProtocol.version)])
    }

    public static func timeSync(date: Date = Date(), timeZone: TimeZone = .current) -> Message {
        Message("time.sync", ["epoch": .int(Int(date.timeIntervalSince1970)), "tz": .string(timeZone.identifier)])
    }

    public static func cfgSet(id: Int, key: String, value: JSONValue) -> Message {
        Message("cfg.set", id: id, ["key": .string(key), "val": value])
    }

    public static func cfgGet(id: Int) -> Message { Message("cfg.get", id: id) }

    public static func shell(id: Int, line: String) -> Message { Message("sh", id: id, ["line": .string(line)]) }

    public static func irTx(id: Int, signal: IRSignal, repeats: Int = 1) -> Message {
        var m = Message("ir.tx", id: id)
        switch signal.payload {
        case .parsed(let proto, let addr, let cmd):
            m["proto"] = .string(proto)
            m["addr"] = .string(IRSignal.hex(addr))
            m["cmd"] = .string(IRSignal.hex(cmd))
            m["rep"] = .int(repeats)
        case .raw(let freq, let duty, let data):
            m["freq"] = .int(freq)
            m["duty"] = .double(duty)
            m["raw"] = .array(data.map { .int($0) })
        }
        return m
    }

    public static func irRx(id: Int, timeout: Int = 10) -> Message { Message("ir.rx", id: id, ["timeout": .int(timeout)]) }

    public static func subRx(id: Int, freqMHz: Double, preset: String = "AM650", raw: Bool = false) -> Message {
        Message("sub.rx", id: id, ["freq": .double(freqMHz), "preset": .string(preset), "raw": .bool(raw)])
    }

    public static func subTx(id: Int, path: String, repeats: Int = 3) -> Message {
        Message("sub.tx", id: id, ["path": .string(path), "rep": .int(repeats)])
    }

    public static func nfcRead(id: Int) -> Message { Message("nfc.read", id: id) }

    public static func nfcWriteURI(id: Int, uri: String) -> Message {
        Message("nfc.write", id: id, ["ndef": ["uri": .string(uri)]])
    }

    public static func fsLs(id: Int, path: String) -> Message { Message("fs.ls", id: id, ["path": .string(path)]) }
    public static func fsGet(id: Int, path: String) -> Message { Message("fs.get", id: id, ["path": .string(path)]) }
    public static func fsRm(id: Int, path: String) -> Message { Message("fs.rm", id: id, ["path": .string(path)]) }

    public static func fsPut(id: Int, path: String, size: Int, crc: String) -> Message {
        Message("fs.put", id: id, ["path": .string(path), "size": .int(size), "crc32": .string(crc)])
    }

    public static func fsChunk(id: Int, seq: Int, bytes: Data) -> Message {
        Message("fs.chunk", id: id, ["seq": .int(seq), "b64": .string(bytes.base64EncodedString())])
    }

    public static func fsEnd(id: Int, crc: String? = nil) -> Message {
        var m = Message("fs.end", id: id)
        if let crc { m["crc32"] = .string(crc) }
        return m
    }

    public static func btScan(id: Int, duration: Int = 4) -> Message { Message("bt.scan", id: id, ["dur": .int(duration)]) }
    public static func wifiScan(id: Int) -> Message { Message("wifi.scan", id: id) }
    public static func portalStart(id: Int, ssid: String, template: String? = nil) -> Message {
        var fields: [String: JSONValue] = ["ssid": .string(ssid)]
        if let template, !template.isEmpty { fields["template"] = .string(template) }
        return Message("portal.start", id: id, fields)
    }
    public static func portalStop(id: Int) -> Message { Message("portal.stop", id: id) }
    public static func btTrack(id: Int, mac: String) -> Message { Message("bt.track", id: id, ["mac": .string(mac)]) }
    public static func btTrackStop() -> Message { Message("bt.track.stop") }

    public static func gps(_ fix: GPSFix) -> Message {
        Message("gps", [
            "lat": .double(fix.lat), "lon": .double(fix.lon), "alt": .double(fix.alt.rounded()),
            "acc": .double((fix.acc * 10).rounded() / 10), "spd": .double((fix.speed * 10).rounded() / 10),
            "ts": .int(Int(fix.timestamp.timeIntervalSince1970)),
        ])
    }

    public static func wdStart(id: Int, mode: String = "WiFi") -> Message { Message("wd.start", id: id, ["mode": .string(mode)]) }
    public static func wdStop(id: Int) -> Message { Message("wd.stop", id: id) }

    public static func alarm(on: Bool) -> Message { Message("alarm", ["on": .bool(on)]) }

    public static func viz(on: Bool) -> Message { Message("viz", ["on": .bool(on)]) }

    /// `viz.f`: 8 LED levels (0-255) as base64 + beat flag (§11).
    public static func vizFrame(levels: [UInt8], beat: Bool) -> Message {
        var l = Array(levels.prefix(8))
        while l.count < 8 { l.append(0) }
        return Message("viz.f", ["b": .string(Data(l).base64EncodedString()), "beat": .bool(beat)])
    }

    // v0.6: BLE-spam custom name lists (NVS namespaces "bs_sp" Swift Pair, "bs_bn" BLE Beacon).
    public static func blespamNames(id: Int, ns: String) -> Message {
        Message("blespam.names", id: id, ["ns": .string(ns)])
    }
    public static func blespamNamesSet(id: Int, ns: String, names: [String]) -> Message {
        Message("blespam.names.set", id: id, ["ns": .string(ns), "names": .array(names.map { .string($0) })])
    }

    public static func ok(id: Int, _ extra: [String: JSONValue] = [:]) -> Message { Message("ok", id: id, extra) }

    public static func err(id: Int?, code: String, msg: String = "") -> Message {
        Message("err", id: id, ["code": .string(code), "msg": .string(msg)])
    }
}

// MARK: - GPS

public struct GPSFix: Equatable, Sendable, Codable {
    public var lat: Double
    public var lon: Double
    public var alt: Double
    public var acc: Double
    public var speed: Double
    public var timestamp: Date

    public init(lat: Double, lon: Double, alt: Double = 0, acc: Double = 5, speed: Double = 0, timestamp: Date = Date()) {
        self.lat = lat
        self.lon = lon
        self.alt = alt
        self.acc = acc
        self.speed = speed
        self.timestamp = timestamp
    }
}

// MARK: - Incoming (device → phone)

/// Reply to the phone's `hello` (§3).
public struct DeviceInfo: Equatable, Sendable {
    public var firmware: String
    public var board: String
    public var proto: Int
    public var caps: [String]
    public var littlefsUsed: Int?
    public var littlefsTotal: Int?
    public var sdUsed: Int?
    public var sdTotal: Int?

    public init(firmware: String = "", board: String = "", proto: Int = 1, caps: [String] = [], littlefsUsed: Int? = nil, littlefsTotal: Int? = nil, sdUsed: Int? = nil, sdTotal: Int? = nil) {
        self.firmware = firmware
        self.board = board
        self.proto = proto
        self.caps = caps
        self.littlefsUsed = littlefsUsed
        self.littlefsTotal = littlefsTotal
        self.sdUsed = sdUsed
        self.sdTotal = sdTotal
    }

    public init(helloReply m: Message) {
        firmware = m.string("fw") ?? "Bruce"
        board = m.string("board") ?? "T-Embed"
        proto = m.int("proto") ?? 1
        caps = m["caps"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let fs = m["fs"]?.objectValue
        if let lf = fs?["littlefs"]?.arrayValue, lf.count == 2 {
            littlefsUsed = lf[0].intValue
            littlefsTotal = lf[1].intValue
        }
        if let sd = fs?["sd"]?.arrayValue, sd.count == 2 {
            sdUsed = sd[0].intValue
            sdTotal = sd[1].intValue
        }
    }

    public var hasSD: Bool { sdTotal != nil }
    public func has(_ cap: String) -> Bool { caps.contains(cap) }
}

public struct RemoteFileInfo: Equatable, Sendable, Identifiable {
    public var name: String
    public var size: Int
    public var isDir: Bool
    public var id: String { name }
    public init(name: String, size: Int, isDir: Bool) {
        self.name = name
        self.size = size
        self.isDir = isDir
    }

    public var json: JSONValue { ["name": .string(name), "size": .int(size), "dir": .bool(isDir)] }

    public static func list(from reply: Message) -> [RemoteFileInfo] {
        (reply["files"]?.arrayValue ?? []).compactMap { v in
            guard let n = v["name"]?.stringValue else { return nil }
            return RemoteFileInfo(name: n, size: v["size"]?.intValue ?? 0, isDir: v["dir"]?.boolValue ?? false)
        }
    }
}

/// A `cap` message (§5-§7).
public struct Capture: Equatable, Sendable {
    public enum SaveChoice: String, Sendable { case phone, both, none }

    public var kind: FileKind
    public var name: String
    public var fileText: String
    public var meta: String
    /// Set when the user already chose on the device. `nil` = phone-initiated, ask with the save sheet.
    public var save: SaveChoice?
    public var uid: String?
    public var tagType: String?
    public var atqa: String?
    public var sak: String?
    public var requestID: Int?

    public init(message m: Message) {
        kind = FileKind(rawValue: m.string("kind") ?? "") ?? .other
        fileText = m.string("file") ?? ""
        uid = m.string("uid")
        tagType = m.string("type")
        atqa = m.string("atqa")
        sak = m.string("sak")
        save = m.string("save").flatMap(SaveChoice.init(rawValue:))
        requestID = m.id
        let ext: String
        switch kind {
        case .ir: ext = "ir"
        case .sub: ext = "sub"
        case .nfc: ext = "nfc"
        default: ext = "txt"
        }
        if let n = m.string("name"), !n.isEmpty {
            name = n
        } else if kind == .nfc, let uid {
            name = "Card_" + uid.replacingOccurrences(of: ":", with: "").prefix(4) + ".nfc"
        } else {
            name = "Capture." + ext
        }
        if let meta = m.string("meta"), !meta.isEmpty {
            self.meta = meta
        } else {
            switch kind {
            case .sub: self.meta = SubGhzFile.parse(fileText).summary
            case .nfc: self.meta = [tagType, uid].compactMap { $0 }.joined(separator: " · ")
            case .ir: self.meta = IRFile.parse(fileText).signals.first.map(\.summary) ?? ""
            default: self.meta = ""
            }
        }
    }
}

/// Every unsolicited device→phone message the app reacts to.
public enum DeviceEvent: Equatable, Sendable {
    case status(battery: Int?, heap: Int?, screen: String?)
    case capture(Capture)
    case adv(mac: String, name: String, rssi: Int)
    case rssi(mac: String, rssi: Int)
    case alarm(on: Bool, sound: AlarmSound?)
    case leash(rssi: Int)
    case fakeCall(name: String, delay: Int)
    case viz(on: Bool)
    case gpsWant(on: Bool)
    case wdNet(WardriveNetwork)
    case wdState(on: Bool, mode: String?, count: Int?)
    case portalCred(PortalCred)
    /// `released` (v0.7.1): the portal is starting and the T-Embed is dropping the BLE link to free all RAM for
    /// the AP. The phone keeps the portal banner and reconnects automatically once the portal is stopped on the device.
    case portalState(on: Bool, ssid: String, ip: String, file: String?, released: Bool)
    /// v0.7: the BLE link is up but limited to STOP (Wi-Fi low on RAM during a phone Evil Portal), or back to full.
    case linkLimited(on: Bool)
    case cfg(key: String, value: JSONValue)
    case other(Message)

    public static func from(_ m: Message) -> DeviceEvent {
        switch m.type {
        case "status":
            return .status(battery: m.int("batt"), heap: m.int("heap"), screen: m.string("screen"))
        case "cap":
            return .capture(Capture(message: m))
        case "adv":
            return .adv(mac: m.string("mac") ?? "", name: m.string("name") ?? "", rssi: m.int("rssi") ?? -100)
        case "rssi":
            return .rssi(mac: m.string("mac") ?? "", rssi: m.int("rssi") ?? -100)
        case "alarm":
            return .alarm(on: m.bool("on") ?? false, sound: m.string("sound").flatMap(AlarmSound.init(rawValue:)))
        case "leash":
            return .leash(rssi: m.int("rssi") ?? -100)
        case "fakecall":
            return .fakeCall(name: m.string("name") ?? "Mom", delay: m.int("delay") ?? 0)
        case "viz":
            return .viz(on: m.bool("on") ?? false)
        case "gps.want":
            return .gpsWant(on: m.bool("on") ?? false)
        case "wd.net":
            return .wdNet(WardriveNetwork(message: m))
        case "wd.state":
            return .wdState(on: m.bool("on") ?? false, mode: m.string("mode"), count: m.int("count"))
        case "portal.cred":
            return .portalCred(PortalCred(text: m.string("text") ?? "", ssid: m.string("ssid") ?? ""))
        case "portal.state":
            return .portalState(on: m.bool("on") ?? false, ssid: m.string("ssid") ?? "",
                                ip: m.string("ip") ?? "", file: m.string("file"),
                                released: m.bool("released") ?? false)
        case "link.limited":
            return .linkLimited(on: m.bool("on") ?? false)
        case "cfg":
            // Not in v0.1; tolerated (see Proposed changes: device→phone cfg echo).
            return .cfg(key: m.string("key") ?? "", value: m["val"] ?? .null)
        default:
            return .other(m)
        }
    }
}

/// Errors returned by the device (`err`) or by the link layer.
public enum LinkError: Error, Equatable, CustomStringConvertible {
    case remote(code: String, msg: String)
    case timeout
    case notConnected
    case crcMismatch
    case tooBig
    case cancelled
    case badReply(String)

    public var description: String {
        switch self {
        case .remote(let code, let msg): return msg.isEmpty ? code : "\(code): \(msg)"
        case .timeout: return "timeout"
        case .notConnected: return "T-Embed not connected"
        case .crcMismatch: return "crc mismatch"
        case .tooBig: return "file too big for BLE (max 1 MB)"
        case .cancelled: return "cancelled"
        case .badReply(let s): return "bad reply: \(s)"
        }
    }
}
