import CoreMIDI
import Foundation
import EmbedLinkCore

/// The T-Embed over a USB cable (PROTOCOL.md "USB cable transport").
///
/// iOS has no USB serial for apps, but every app may use CoreMIDI, and an iPhone with a Lightning (or USB-C) to
/// USB camera adapter hosts class-compliant USB MIDI devices. After Phone Link › "USB cable link" on the device,
/// the T-Embed enumerates as a MIDI device named "EmbedLink"; the JSON Lines stream travels in SysEx frames
/// (`SysExCodec`). The transport is `.ready` as soon as both endpoints exist; `DualTransport` then moves the
/// link onto the cable and `AppModel` says hello over it.
@MainActor
final class MIDITransport: LinkTransport {
    var onReceive: ((Data) -> Void)?
    var onState: ((TransportState) -> Void)?
    private(set) var state: TransportState = .idle {
        didSet { if state != oldValue { onState?(state) } }
    }
    var linkRSSI: Int? { nil }
    private(set) var lastDropReason: String?

    private static let deviceName = "EmbedLink"

    private final class Box: @unchecked Sendable { weak var t: MIDITransport? }
    private let box = Box()
    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var source: MIDIEndpointRef = 0
    private var dest: MIDIEndpointRef = 0
    private var decoder = SysExCodec.Decoder()
    private var wanted = false
    private var ready = false  // CoreMIDI client + ports created

    init() { box.t = self }

    // MARK: LinkTransport

    func start() {
        wanted = true
        setUpIfNeeded()
        rescan()
    }

    func stop() {
        wanted = false
        detach(reason: nil)
    }

    func write(_ data: Data) {
        guard state == .ready, dest != 0 else { return }
        for frame in SysExCodec.encode(data) { send(frame) }
    }

    // MARK: CoreMIDI

    private func setUpIfNeeded() {
        guard !ready else { return }
        let box = self.box
        var st = MIDIClientCreateWithBlock(Self.deviceName as CFString, &client) { note in
            let id = note.pointee.messageID
            guard id == .msgSetupChanged || id == .msgObjectAdded || id == .msgObjectRemoved else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { box.t?.rescan() } }
        }
        guard st == noErr else { return fail("MIDI client error \(st)") }
        st = MIDIInputPortCreateWithBlock(client, "EmbedLink In" as CFString, &inPort) { list, _ in
            let bytes = MIDITransport.bytes(of: list)
            guard !bytes.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { box.t?.received(bytes) } }
        }
        guard st == noErr else { return fail("MIDI input port error \(st)") }
        st = MIDIOutputPortCreate(client, "EmbedLink Out" as CFString, &outPort)
        guard st == noErr else { return fail("MIDI output port error \(st)") }
        ready = true
    }

    private func fail(_ why: String) {
        lastDropReason = why
        NSLog("[MIDITransport] %@", why)
    }

    /// Looks for the T-Embed's endpoints after any MIDI setup change (plug / unplug).
    private func rescan() {
        guard wanted, ready else { return }
        let src = Self.find(count: MIDIGetNumberOfSources(), get: MIDIGetSource)
        let dst = Self.find(count: MIDIGetNumberOfDestinations(), get: MIDIGetDestination)
        if src == source && dst == dest && (src != 0) == (state == .ready) { return }
        if source != 0 { MIDIPortDisconnectSource(inPort, source) }
        source = 0
        dest = 0
        decoder.reset()
        guard src != 0, dst != 0 else {
            if state == .ready { lastDropReason = "USB cable unplugged" }
            state = .idle
            return
        }
        guard MIDIPortConnectSource(inPort, src, nil) == noErr else { return fail("could not open the T-Embed's MIDI port") }
        source = src
        dest = dst
        lastDropReason = nil
        NSLog("[MIDITransport] T-Embed found on USB")
        state = .ready
    }

    private func detach(reason: String?) {
        if source != 0, ready { MIDIPortDisconnectSource(inPort, source) }
        source = 0
        dest = 0
        decoder.reset()
        if let reason { lastDropReason = reason }
        state = .idle
    }

    private func received(_ bytes: [UInt8]) {
        guard state == .ready else { return }
        let d = decoder.feed(bytes)
        if !d.isEmpty { onReceive?(d) }
    }

    private func send(_ frame: [UInt8]) {
        let size = frame.count + 128
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        let pkt = MIDIPacketListInit(list)
        _ = frame.withUnsafeBufferPointer { MIDIPacketListAdd(list, size, pkt, 0, frame.count, $0.baseAddress!) }
        let st = MIDISend(outPort, dest, list)
        if st != noErr { NSLog("[MIDITransport] send error %d", st) }
    }

    // MARK: helpers (called from CoreMIDI's thread too)

    private nonisolated static func find(count: Int, get: (Int) -> MIDIEndpointRef) -> MIDIEndpointRef {
        for i in 0..<count {
            let e = get(i)
            if name(of: e).contains(deviceName) { return e }
        }
        return 0
    }

    private nonisolated static func name(of obj: MIDIObjectRef) -> String {
        var s = ""
        for key in [kMIDIPropertyDisplayName, kMIDIPropertyName] {
            var cf: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(obj, key, &cf) == noErr, let v = cf?.takeRetainedValue() {
                s += (v as String) + " "
            }
        }
        return s
    }

    /// Raw bytes of every packet. SysEx packets can be longer than `MIDIPacket.data`'s 256-byte tuple, so the
    /// bytes are read through a raw pointer using the packet's own length.
    private nonisolated static func bytes(of list: UnsafePointer<MIDIPacketList>) -> [UInt8] {
        var out: [UInt8] = []
        let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data) ?? 10
        var p = UnsafeRawPointer(list).advanced(by: MemoryLayout<UInt32>.size)  // first packet after numPackets
        for _ in 0..<Int(list.pointee.numPackets) {
            let packet = p.assumingMemoryBound(to: MIDIPacket.self)
            let len = Int(packet.pointee.length)
            let data = p.advanced(by: dataOffset).assumingMemoryBound(to: UInt8.self)
            out.append(contentsOf: UnsafeBufferPointer(start: data, count: len))
            p = UnsafeRawPointer(MIDIPacketNext(UnsafeMutablePointer(mutating: packet)))
        }
        return out
    }
}
