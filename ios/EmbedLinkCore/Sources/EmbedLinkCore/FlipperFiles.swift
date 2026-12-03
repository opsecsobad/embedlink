import Foundation

// MARK: - IR

/// One button from a Flipper `.ir` file.
public struct IRSignal: Equatable, Sendable, Identifiable {
    public enum Payload: Equatable, Sendable {
        /// Decoded protocol (NEC, NECext, Samsung32, RC5, RC6, SIRC, …), address and command as integers
        /// (Flipper stores them as 4 little-endian bytes).
        case parsed(protocol: String, address: UInt32, command: UInt32)
        /// Raw timings in µs.
        case raw(frequency: Int, dutyCycle: Double, data: [Int])
    }

    public var name: String
    public var payload: Payload
    public var id: String { name }

    public init(name: String, payload: Payload) {
        self.name = name
        self.payload = payload
    }

    public var protocolName: String {
        if case .parsed(let p, _, _) = payload { return p }
        return "RAW"
    }

    public var isRaw: Bool { if case .raw = payload { return true } else { return false } }

    /// "NEC a=0x04 c=0x08" / "RAW 38kHz n=211"
    public var summary: String {
        switch payload {
        case .parsed(let p, let a, let c): return "\(p) a=\(Self.hex(a)) c=\(Self.hex(c))"
        case .raw(let f, _, let d): return "RAW \(f / 1000)kHz n=\(d.count)"
        }
    }

    /// `0x04`, `0x87EE` — at least two hex digits, uppercase (PROTOCOL.md §5 example).
    public static func hex(_ v: UInt32) -> String {
        let s = String(v, radix: 16, uppercase: true)
        return "0x" + (s.count < 2 ? "0" + s : s)
    }

    /// Flipper "04 00 00 00" → 0x04 (little-endian bytes).
    public static func parseLEBytes(_ s: String) -> UInt32? {
        let parts = s.split(whereSeparator: { $0 == " " || $0 == "\t" })
        if parts.isEmpty { return nil }
        if parts.count == 1, let one = parts.first {
            // tolerate "0x04" / "04"
            var t = String(one)
            if t.lowercased().hasPrefix("0x") { t.removeFirst(2) }
            return UInt32(t, radix: 16)
        }
        var v: UInt32 = 0
        for (i, p) in parts.prefix(4).enumerated() {
            guard let b = UInt8(p, radix: 16) else { return nil }
            v |= UInt32(b) << (8 * UInt32(i))
        }
        return v
    }

    public static func leBytes(_ v: UInt32) -> String {
        (0..<4).map { i -> String in
            let b = UInt8((v >> (8 * UInt32(i))) & 0xFF)
            let s = String(b, radix: 16, uppercase: true)
            return s.count < 2 ? "0" + s : s
        }.joined(separator: " ")
    }
}

/// A parsed Flipper `.ir` file.
public struct IRFile: Equatable, Sendable {
    public var signals: [IRSignal]
    public var warnings: [String]

    public init(signals: [IRSignal], warnings: [String] = []) {
        self.signals = signals
        self.warnings = warnings
    }

    public static func parse(_ text: String) -> IRFile {
        var signals: [IRSignal] = []
        var warnings: [String] = []
        var cur: [String: String] = [:]

        func flush() {
            guard let name = cur["name"] else { cur = [:]; return }
            let type = (cur["type"] ?? "").lowercased()
            if type == "raw" {
                let data = (cur["data"] ?? "").split(separator: " ").compactMap { Int($0) }
                let freq = Int(cur["frequency"] ?? "") ?? 38000
                let duty = Double(cur["duty_cycle"] ?? "") ?? 0.33
                if data.isEmpty { warnings.append("\(name): empty raw data") } else {
                    signals.append(IRSignal(name: name, payload: .raw(frequency: freq, dutyCycle: duty, data: data)))
                }
            } else if let p = cur["protocol"], let a = IRSignal.parseLEBytes(cur["address"] ?? ""),
                let c = IRSignal.parseLEBytes(cur["command"] ?? "")
            {
                signals.append(IRSignal(name: name, payload: .parsed(protocol: p, address: a, command: c)))
            } else {
                warnings.append("\(name): incomplete signal")
            }
            cur = [:]
        }

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#") { flush(); continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if key == "filetype" || key == "version" { continue }
            if key == "name", cur["name"] != nil { flush() }
            if key == "data", let prev = cur["data"] {
                cur["data"] = prev + " " + val  // some tools wrap long raw data
            } else {
                cur[key] = val
            }
        }
        flush()
        return IRFile(signals: signals, warnings: warnings)
    }

    public func serialized() -> String {
        var s = "Filetype: IR signals file\nVersion: 1\n"
        for sig in signals {
            s += "#\nname: \(sig.name)\n"
            switch sig.payload {
            case .parsed(let p, let a, let c):
                s += "type: parsed\nprotocol: \(p)\naddress: \(IRSignal.leBytes(a))\ncommand: \(IRSignal.leBytes(c))\n"
            case .raw(let f, let d, let data):
                s += "type: raw\nfrequency: \(f)\nduty_cycle: \(String(format: "%.6f", d))\ndata: \(data.map(String.init).joined(separator: " "))\n"
            }
        }
        return s
    }

    public func signal(named name: String) -> IRSignal? {
        signals.first { $0.name == name } ?? signals.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Protocol shown in the list ("NEC", "RAW", "mixed").
    public var protocolSummary: String {
        let ps = Set(signals.map(\.protocolName))
        if ps.count == 1, let p = ps.first { return p }
        return ps.isEmpty ? "—" : "mixed"
    }
}

// MARK: - Sub-GHz

/// Parsed Flipper `.sub` file (key or RAW).
public struct SubGhzFile: Equatable, Sendable {
    public var frequency: Int?  // Hz
    public var preset: String?
    public var protocolName: String?
    public var bits: Int?
    public var key: String?
    public var rawSampleCount: Int

    public static func parse(_ text: String) -> SubGhzFile {
        var f = SubGhzFile(frequency: nil, preset: nil, protocolName: nil, bits: nil, key: nil, rawSampleCount: 0)
        for raw in text.split(whereSeparator: \.isNewline) {
            guard let colon = raw.firstIndex(of: ":") else { continue }
            let k = raw[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let v = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch k {
            case "frequency": f.frequency = Int(v)
            case "preset": f.preset = v
            case "protocol": f.protocolName = v
            case "bit": f.bits = Int(v)
            case "key": f.key = v
            case "raw_data": f.rawSampleCount += v.split(separator: " ").count
            default: break
            }
        }
        return f
    }

    public var frequencyMHz: Double? { frequency.map { Double($0) / 1_000_000 } }

    /// "433.92MHz · Princeton 24bit" (emulator meta style).
    public var summary: String {
        var parts: [String] = []
        if let mhz = frequencyMHz { parts.append(String(format: "%.2fMHz", mhz)) }
        if let p = protocolName {
            if p.uppercased() == "RAW" {
                parts.append(rawSampleCount > 0 ? "RAW \(rawSampleCount) samples" : "RAW")
            } else {
                parts.append(bits.map { "\(p) \($0)bit" } ?? p)
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Builds a key file like Flipper/Bruce write it.
    public static func keyFile(frequencyHz: Int, protocolName: String, bits: Int, key: UInt64, preset: String = "FuriHalSubGhzPresetOok650Async") -> String {
        let bytes = (0..<8).reversed().map { i -> String in
            let b = UInt8((key >> (8 * UInt64(i))) & 0xFF)
            let s = String(b, radix: 16, uppercase: true)
            return s.count < 2 ? "0" + s : s
        }.joined(separator: " ")
        return "Filetype: Flipper SubGhz Key File\nVersion: 1\nFrequency: \(frequencyHz)\nPreset: \(preset)\nProtocol: \(protocolName)\nBit: \(bits)\nKey: \(bytes)\nTE: 400\n"
    }

    public static func rawFile(frequencyHz: Int, samples: [Int], preset: String = "FuriHalSubGhzPresetOok650Async") -> String {
        var s = "Filetype: Flipper SubGhz RAW File\nVersion: 1\nFrequency: \(frequencyHz)\nPreset: \(preset)\nProtocol: RAW\n"
        var i = 0
        while i < samples.count {
            let row = samples[i..<min(i + 512, samples.count)]
            s += "RAW_Data: " + row.map(String.init).joined(separator: " ") + "\n"
            i += 512
        }
        return s
    }
}

// MARK: - NFC

public struct NFCFile: Equatable, Sendable {
    public var deviceType: String?
    public var uid: String?
    public var atqa: String?
    public var sak: String?

    public static func parse(_ text: String) -> NFCFile {
        var f = NFCFile()
        for raw in text.split(whereSeparator: \.isNewline) {
            guard let colon = raw.firstIndex(of: ":") else { continue }
            let k = raw[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let v = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch k {
            case "device type": f.deviceType = v
            case "uid": f.uid = v
            case "atqa": f.atqa = v
            case "sak": f.sak = v
            default: break
            }
        }
        return f
    }

    public var summary: String { [deviceType, uid].compactMap { $0 }.joined(separator: " · ") }

    public static func file(deviceType: String, uid: String, atqa: String, sak: String) -> String {
        let spacedUID = uid.replacingOccurrences(of: ":", with: " ")
        return "Filetype: Flipper NFC device\nVersion: 4\nDevice type: \(deviceType)\nUID: \(spacedUID)\nATQA: \(atqa)\nSAK: \(sak)\n"
    }
}
