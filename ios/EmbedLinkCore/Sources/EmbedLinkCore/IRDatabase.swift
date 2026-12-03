import Foundation

/// Small bundled IR database for the Remotes search ("Search IR database (Sony, Govee, AC…)").
///
/// LICENSE NOTE: these codes are NOT copied from Flipper-IRDB (GPL-3.0). They are a handful of
/// widely published protocol/address/command values (NEC, Samsung32, SIRC, RC5) plus synthetic
/// demo RAW frames. They are facts about consumer remotes, kept deliberately tiny; verify before
/// relying on them. Users can learn or import their own `.ir` files for everything else.
public struct IRDatabaseEntry: Equatable, Sendable, Identifiable {
    public var brand: String
    public var model: String
    public var kind: RemoteKind
    public var file: IRFile

    public var id: String { brand + " " + model }
    public var title: String { brand + " " + model }
    public var fileName: String { "\(brand)_\(model)".replacingOccurrences(of: " ", with: "_") + ".ir" }
}

public enum IRDatabase {
    static func parsed(_ proto: String, _ addr: UInt32, _ buttons: [(String, UInt32)]) -> IRFile {
        IRFile(signals: buttons.map { IRSignal(name: $0.0, payload: .parsed(protocol: proto, address: addr, command: $0.1)) })
    }

    /// Synthetic pulse-distance RAW frame (used for the AC demo remote).
    public static func rawFrame(bytes: [UInt8], header: (Int, Int) = (3500, 1750), mark: Int = 435, zero: Int = 435, one: Int = 1300) -> [Int] {
        var d = [header.0, header.1]
        for b in bytes {
            for bit in 0..<8 {
                d.append(mark)
                d.append((b >> UInt8(bit)) & 1 == 1 ? one : zero)
            }
        }
        d.append(mark)
        return d
    }

    static func acDemo() -> IRFile {
        let names = ["Power", "Temp+", "Temp-", "Mode", "Fan", "Swing"]
        return IRFile(signals: names.enumerated().map { i, n in
            IRSignal(name: n, payload: .raw(frequency: 38000, dutyCycle: 0.33, data: rawFrame(bytes: [0x11, 0xDA, 0x27, 0x00, UInt8(0x10 + i), 0x3C, 0x00, UInt8(0xA0 ^ i)])))
        })
    }

    static let lgTV: [(String, UInt32)] = [
        ("Power", 0x08), ("Input", 0x0B), ("Mute", 0x09), ("Up", 0x40), ("Down", 0x41), ("Left", 0x07), ("Right", 0x06),
        ("OK", 0x44), ("Back", 0x28), ("Home", 0x7C), ("Vol+", 0x02), ("Vol-", 0x03), ("Ch+", 0x00), ("Ch-", 0x01), ("Netflix", 0x56),
    ]
    static let samsungTV: [(String, UInt32)] = [
        ("Power", 0x02), ("Input", 0x01), ("Mute", 0x0F), ("Up", 0x60), ("Down", 0x61), ("Left", 0x65), ("Right", 0x62),
        ("OK", 0x68), ("Back", 0x58), ("Home", 0x79), ("Vol+", 0x07), ("Vol-", 0x0B), ("Ch+", 0x12), ("Ch-", 0x10),
    ]
    static let sonyTV: [(String, UInt32)] = [
        ("Power", 0x15), ("Input", 0x25), ("Mute", 0x14), ("Up", 0x74), ("Down", 0x75), ("Left", 0x34), ("Right", 0x33),
        ("OK", 0x65), ("Home", 0x60), ("Vol+", 0x12), ("Vol-", 0x13), ("Ch+", 0x10), ("Ch-", 0x11),
    ]
    static let philipsTV: [(String, UInt32)] = [
        ("Power", 0x0C), ("Mute", 0x0D), ("Vol+", 0x10), ("Vol-", 0x11), ("Ch+", 0x20), ("Ch-", 0x21),
    ]
    /// 44-key RGB strip controller (the emulator's LED_Strip.ir).
    static let strip44: [(String, UInt32)] = [
        ("On", 0x40), ("Off", 0x41), ("Red", 0x58), ("Green", 0x59), ("Blue", 0x45), ("White", 0x44), ("Orange", 0x54),
        ("Cyan", 0x55), ("Purple", 0x49), ("Pink", 0x4D), ("Bright+", 0x5C), ("Bright-", 0x5D), ("Flash", 0x4F), ("Fade", 0x47),
    ]
    /// Common 24-key RGB strip controller.
    static let strip24: [(String, UInt32)] = [
        ("Bright+", 0x00), ("Bright-", 0x01), ("Off", 0x02), ("On", 0x03), ("Red", 0x04), ("Green", 0x05), ("Blue", 0x06),
        ("White", 0x07), ("Orange", 0x0C), ("Cyan", 0x0D), ("Purple", 0x0E), ("Yellow", 0x14), ("Pink", 0x16),
        ("Flash", 0x0B), ("Strobe", 0x0F), ("Fade", 0x13), ("Smooth", 0x17),
    ]
    static let projector: [(String, UInt32)] = [
        ("Power", 0x90), ("Source", 0xD0), ("Mute", 0x92), ("Vol+", 0x96), ("Vol-", 0x97), ("Menu", 0x93),
    ]

    public static let entries: [IRDatabaseEntry] = [
        IRDatabaseEntry(brand: "LG", model: "TV", kind: .tv, file: parsed("NEC", 0x04, lgTV)),
        IRDatabaseEntry(brand: "Samsung", model: "TV", kind: .tv, file: parsed("Samsung32", 0x07, samsungTV)),
        IRDatabaseEntry(brand: "Sony", model: "Bravia TV", kind: .tv, file: parsed("SIRC", 0x01, sonyTV)),
        IRDatabaseEntry(brand: "Philips", model: "TV", kind: .tv, file: parsed("RC5", 0x00, philipsTV)),
        IRDatabaseEntry(brand: "Epson", model: "Projector", kind: .generic, file: parsed("NECext", 0x5583, projector)),
        IRDatabaseEntry(brand: "Generic", model: "LED Strip 44-key", kind: .led, file: parsed("NEC", 0x00, strip44)),
        IRDatabaseEntry(brand: "Govee", model: "LED Strip 24-key", kind: .led, file: parsed("NEC", 0x00, strip24)),
        IRDatabaseEntry(brand: "Demo", model: "AC (RAW)", kind: .ac, file: acDemo()),
    ]

    /// Emulator search: case-insensitive "brand model" contains, max 6 results, empty query → none.
    public static func search(_ query: String, limit: Int = 6) -> [IRDatabaseEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let words = q.split(separator: " ")
        return Array(entries.filter { e in
            let hay = (e.title + " " + e.kind.rawValue + (e.kind == .ac ? " aircon" : "")).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }.prefix(limit))
    }

    /// Sample files seeded on first launch (mirrors the emulator's starting state).
    public static func sampleFiles() -> [(name: String, text: String, location: StorageLocation)] {
        let s433 = SubGhzFile.keyFile(frequencyHz: 433_920_000, protocolName: "Princeton", bits: 24, key: 0x5A_3C_71)
        let door = SubGhzFile.keyFile(frequencyHz: 433_920_000, protocolName: "EV1527", bits: 24, key: 0xB1_42_0F)
        let badge = NFCFile.file(deviceType: "Mifare Classic", uid: "A4:3F:9C:12", atqa: "00 04", sak: "08")
        return [
            ("LG_TV.ir", parsed("NEC", 0x04, lgTV).serialized(), .both),
            ("Samsung_TV.ir", parsed("Samsung32", 0x07, samsungTV).serialized(), .phone),
            ("Daikin_AC.ir", acDemo().serialized(), .phone),
            ("LED_Strip.ir", parsed("NEC", 0x00, strip44).serialized(), .device),
            ("Garage_433.sub", s433, .both),
            ("Doorbell.sub", door, .phone),
            ("Gym_Badge.nfc", badge, .phone),
        ]
    }
}
