import Foundation

/// Queue of write-without-response packets for the RX characteristic.
///
/// Lines go out back to back: the device's line framer (every firmware, v0.3.0 included) buffers bytes and
/// splits on `\n`, so it doesn't care where a packet ends. While packets are still waiting (the radio is busy,
/// e.g. during an upload), a new line tops up the last waiting packet instead of starting its own. An upload's
/// ~290-byte `fs.chunk` line then costs ~1.2 packets instead of 2.
///
/// A line that fits in one packet is never split: it goes whole into the last packet if there is room, or
/// starts a new one. Short messages (the killswitch above all, which the firmware matches per write on its
/// Bluetooth task) therefore always arrive inside a single write, as before.
public struct WritePacker: Sendable {
    private var packets: [Data] = []
    private var head = 0

    public init() {}

    public var isEmpty: Bool { head == packets.count }
    public var count: Int { packets.count - head }

    public mutating func removeAll() {
        packets.removeAll()
        head = 0
    }

    /// Queue one line (or any bytes) for packets of at most `max` bytes.
    public mutating func append(_ data: Data, max: Int) {
        let max = Swift.max(1, max)
        var rest = data[...]
        if !isEmpty {
            let room = max - packets[packets.count - 1].count
            if room > 0 && (rest.count <= room || rest.count > max) {
                packets[packets.count - 1].append(contentsOf: rest.prefix(room))
                rest = rest.dropFirst(room)
            }
        }
        while !rest.isEmpty {
            packets.append(Data(rest.prefix(max)))
            rest = rest.dropFirst(max)
        }
    }

    /// The next packet to write, oldest first.
    public mutating func popFirst() -> Data? {
        guard head < packets.count else { return nil }
        let d = packets[head]
        packets[head] = Data()
        head += 1
        if head == packets.count {
            packets.removeAll(keepingCapacity: true)
            head = 0
        } else if head >= 512 && head * 2 >= packets.count {
            packets.removeFirst(head) // amortized O(1) per packet, even for a long upload
            head = 0
        }
        return d
    }
}
