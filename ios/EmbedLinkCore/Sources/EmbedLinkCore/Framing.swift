import Foundation

/// One protocol message: a JSON object with a `"t"` type and optional `"id"`.
public struct Message: Equatable, Sendable, CustomStringConvertible {
    public var fields: [String: JSONValue]

    public init(_ type: String, id: Int? = nil, _ extra: [String: JSONValue] = [:]) {
        var f = extra
        f["t"] = .string(type)
        if let id { f["id"] = .int(id) }
        fields = f
    }

    public init(fields: [String: JSONValue]) { self.fields = fields }

    public var type: String { fields["t"]?.stringValue ?? "" }
    public var id: Int? { fields["id"]?.intValue }

    public subscript(key: String) -> JSONValue? {
        get { fields[key] }
        set { fields[key] = newValue }
    }

    public func string(_ k: String) -> String? { fields[k]?.stringValue }
    public func int(_ k: String) -> Int? { fields[k]?.intValue }
    public func double(_ k: String) -> Double? { fields[k]?.doubleValue }
    public func bool(_ k: String) -> Bool? { fields[k]?.boolValue }

    /// Compact JSON, no trailing newline.
    public var json: String { JSONValue.object(fields).serialized() }

    /// Wire bytes: JSON + `\n`.
    public var line: Data { Data((json + "\n").utf8) }

    public var description: String { json }

    public static func parse(line: String) throws -> Message {
        guard case .object(let o) = try JSONValue.parse(line) else {
            throw JSONParseError(offset: 0, reason: "message is not a JSON object")
        }
        guard o["t"]?.stringValue != nil else {
            throw JSONParseError(offset: 0, reason: "message has no \"t\"")
        }
        return Message(fields: o)
    }
}

/// Reassembles JSON Lines from arbitrary BLE notification fragments.
///
/// PROTOCOL.md §2: one JSON object per line, split across writes/notifications;
/// the receiver buffers until `\n`. Lines longer than `maxLineBytes` (§12: 4096)
/// are discarded up to the next newline and reported as `.overflow`.
public struct LineFramer: Sendable {
    public enum Output: Equatable, Sendable {
        case line(String)
        case overflow(Int)  // number of bytes dropped
    }

    public let maxLineBytes: Int
    private var buffer: [UInt8] = []
    private var dropping = false
    private var dropped = 0

    public init(maxLineBytes: Int = EmbedLinkProtocol.maxLineBytes) {
        self.maxLineBytes = maxLineBytes
    }

    public var pendingByteCount: Int { buffer.count }

    public mutating func reset() {
        buffer.removeAll()
        dropping = false
        dropped = 0
    }

    public mutating func feed(_ data: Data) -> [Output] {
        var out: [Output] = []
        // Scans for newlines and copies whole runs (v0.13.3: screen lines are ~33 KB, byte-by-byte was the cost).
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let p = raw.bindMemory(to: UInt8.self)
            let n = p.count
            var start = 0
            while start <= n {
                var nl = start
                while nl < n, p[nl] != 0x0A { nl += 1 }
                if nl > start {
                    if dropping {
                        dropped += nl - start
                    } else {
                        buffer.append(contentsOf: UnsafeBufferPointer(rebasing: p[start..<nl]))
                        if buffer.count > maxLineBytes {
                            dropping = true
                            dropped = buffer.count
                            buffer.removeAll(keepingCapacity: true)
                        }
                    }
                }
                if nl == n { break }
                if dropping {
                    out.append(.overflow(dropped))
                    dropping = false
                    dropped = 0
                } else {
                    if buffer.last == 0x0D { buffer.removeLast() }  // tolerate CRLF
                    if !buffer.isEmpty { out.append(.line(String(decoding: buffer, as: UTF8.self))) }
                }
                buffer.removeAll(keepingCapacity: true)
                start = nl + 1
            }
        }
        return out
    }

    /// Splits one encoded line into write-sized chunks (ATT payload = MTU − 3).
    public static func chunks(_ data: Data, maxWrite: Int) -> [Data] {
        let n = max(1, maxWrite)
        guard data.count > n else { return [data] }
        var out: [Data] = []
        var i = data.startIndex
        while i < data.endIndex {
            let j = data.index(i, offsetBy: n, limitedBy: data.endIndex) ?? data.endIndex
            out.append(data.subdata(in: i..<j))
            i = j
        }
        return out
    }
}

/// CRC-32 (IEEE 802.3 / zlib, reflected, poly 0xEDB88320). Text form: 8 lowercase hex digits.
public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func checksum(_ data: Data, seed: UInt32 = 0) -> UInt32 {
        var c = ~seed
        for b in data { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return ~c
    }

    public static func hex(_ data: Data) -> String { hex(checksum(data)) }

    public static func hex(_ v: UInt32) -> String {
        let s = String(v, radix: 16)
        return String(repeating: "0", count: 8 - s.count) + s
    }

    /// Parses "0x1A2B3C4D" / "1a2b3c4d" / decimal numbers sent as JSON ints.
    public static func parse(_ v: JSONValue?) -> UInt32? {
        guard let v else { return nil }
        if let i = v.intValue, i >= 0, i <= Int(UInt32.max) { return UInt32(i) }
        guard var s = v.stringValue?.lowercased() else { return nil }
        if s.hasPrefix("0x") { s.removeFirst(2) }
        return UInt32(s, radix: 16)
    }
}
