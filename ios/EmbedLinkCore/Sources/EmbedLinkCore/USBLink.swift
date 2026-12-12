import Foundation

// MARK: - USB cable transport framing (PROTOCOL.md "USB cable transport")
//
// The T-Embed shows up on the iPhone (via a Lightning/USB-C to USB camera adapter) as a USB MIDI device named
// "EmbedLink". The normal JSON Lines byte stream travels inside SysEx messages:
//
//     F0 7D 45 4C <7-bit packed bytes> F7
//
// Packing: every group of up to 7 raw bytes becomes one byte with their top bits (bit i = byte i), followed by
// the 7 bytes with the top bit cleared. Lines may span frames; the receiver just concatenates the payloads.

public enum SysExCodec {
    public static let header: [UInt8] = [0xF0, 0x7D, 0x45, 0x4C]
    /// Raw bytes per frame (same as the firmware): 245 raw -> 280 packed + 5 framing bytes.
    public static let maxRawPerFrame = 245

    /// Splits `data` into complete SysEx frames.
    public static func encode(_ data: Data, maxRaw: Int = maxRawPerFrame) -> [[UInt8]] {
        let bytes = [UInt8](data)
        var frames: [[UInt8]] = []
        var start = 0
        while start < bytes.count {
            let end = min(start + maxRaw, bytes.count)
            var f = header
            f.reserveCapacity(header.count + (end - start) * 8 / 7 + 2)
            var g = start
            while g < end {
                let k = min(7, end - g)
                var msb: UInt8 = 0
                for i in 0..<k { msb |= (bytes[g + i] >> 7) << UInt8(i) }
                f.append(msb)
                for i in 0..<k { f.append(bytes[g + i] & 0x7F) }
                g += k
            }
            f.append(0xF7)
            frames.append(f)
            start = end
        }
        return frames
    }

    /// Streaming decoder: feed raw MIDI bytes as they arrive (frames may be split across packets);
    /// returns the decoded payload bytes. Other MIDI traffic is ignored.
    public struct Decoder {
        private var hdr = 0  // header bytes matched (4 = inside a frame)
        private var pos = 0  // position in the 8-byte group
        private var msb: UInt8 = 0

        public init() {}

        public mutating func reset() { hdr = 0; pos = 0 }

        public mutating func feed<S: Sequence>(_ bytes: S) -> Data where S.Element == UInt8 {
            var out = Data()
            for b in bytes {
                if b >= 0xF8 { continue }  // real-time bytes can appear anywhere
                if b == 0xF0 { hdr = 1; pos = 0; continue }
                if hdr < 4 {
                    if hdr > 0 && b == SysExCodec.header[hdr] { hdr += 1 } else { hdr = 0 }
                    continue
                }
                if b & 0x80 != 0 { hdr = 0; continue }  // F7 ends the frame, other status bytes abort it
                if pos == 0 { msb = b } else { out.append(b | (((msb >> UInt8(pos - 1)) & 1) << 7)) }
                pos = (pos + 1) & 7
            }
            return out
        }
    }
}

// MARK: - DualTransport

/// Which physical link carries the protocol right now.
/// Several cable transports as one: the first that is ready carries the link (v0.12: camera-adapter MIDI and
/// the no-adapter usbmux link both count as "USB cable").
@MainActor
public final class FirstReadyTransport: LinkTransport {
    public let parts: [LinkTransport]
    public var onReceive: ((Data) -> Void)?
    public var onState: ((TransportState) -> Void)?
    public private(set) var state: TransportState = .idle
    private var activeIndex: Int?

    public init(_ parts: [LinkTransport]) {
        self.parts = parts
        for (i, p) in parts.enumerated() {
            p.onReceive = { [weak self] d in if self?.activeIndex == i { self?.onReceive?(d) } }
            p.onState = { [weak self] _ in self?.reevaluate() }
        }
    }

    public var linkRSSI: Int? { nil }
    public var lastDropReason: String? {
        if let i = activeIndex { return parts[i].lastDropReason }
        return parts.lazy.compactMap(\.lastDropReason).first
    }

    public func start() { parts.forEach { $0.start() }; reevaluate() }
    public func stop() { parts.forEach { $0.stop() }; reevaluate() }
    public func write(_ data: Data) { if let i = activeIndex { parts[i].write(data) } }

    private func reevaluate() {
        if let i = activeIndex, parts[i].state.isReady { return set(.ready) }
        activeIndex = parts.firstIndex { $0.state.isReady }
        if activeIndex != nil {
            if state == .ready { set(.connecting) }  // switched part: the device needs a new hello
            return set(.ready)
        }
        set(parts.contains { $0.state == .connecting } ? .connecting : .idle)
    }

    private func set(_ s: TransportState) {
        guard s != state else { return }
        state = s
        onState?(s)
    }
}

public enum LinkMedium: String, Sendable { case bluetooth = "Bluetooth", usb = "USB cable" }

/// Bluetooth plus the USB cable, presented as one `LinkTransport`. Both run all the time; the cable wins
/// whenever it is ready (plugged in and the MIDI endpoint found), Bluetooth carries the link otherwise.
/// A switch shows up as a short `.connecting` so `AppModel` handshakes again on the new medium (the device
/// replies over whichever transport the last `hello` came from).
@MainActor
public final class DualTransport: LinkTransport {
    public let ble: LinkTransport
    public let usb: LinkTransport
    public var onReceive: ((Data) -> Void)?
    public var onState: ((TransportState) -> Void)?
    public var onMediumChange: ((LinkMedium?) -> Void)?
    public private(set) var state: TransportState = .idle
    public private(set) var medium: LinkMedium?

    public init(ble: LinkTransport, usb: LinkTransport) {
        self.ble = ble
        self.usb = usb
        ble.onReceive = { [weak self] d in if self?.medium == .bluetooth { self?.onReceive?(d) } }
        usb.onReceive = { [weak self] d in if self?.medium == .usb { self?.onReceive?(d) } }
        ble.onState = { [weak self] _ in self?.reevaluate() }
        usb.onState = { [weak self] _ in self?.reevaluate() }
    }

    private var active: LinkTransport? {
        switch medium {
        case .usb: usb
        case .bluetooth: ble
        case nil: nil
        }
    }

    public var linkRSSI: Int? { medium == .bluetooth ? ble.linkRSSI : nil }
    public var lastDropReason: String? { active?.lastDropReason ?? ble.lastDropReason }

    public func start() {
        ble.start()
        usb.start()
        reevaluate()
    }

    public func stop() {
        ble.stop()
        usb.stop()
        reevaluate()
    }

    public func write(_ data: Data) { active?.write(data) }

    private func reevaluate() {
        let want: LinkMedium? = usb.state.isReady ? .usb : ble.state.isReady ? .bluetooth : nil
        let next: TransportState = want != nil ? .ready : usb.state == .connecting ? .connecting : ble.state
        if want != medium {
            let switching = medium != nil && want != nil
            medium = want
            onMediumChange?(want)
            if switching { set(.connecting) }  // the old medium's replies are gone: handshake again
        }
        set(next)
    }

    private func set(_ s: TransportState) {
        guard s != state else { return }
        state = s
        onState?(s)
    }
}
