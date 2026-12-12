import Foundation
import XCTest
@testable import EmbedLinkCore

final class USBLinkTests: XCTestCase {
    func testRoundTripAllByteValuesAcrossFrames() {
        var raw = Data()
        for i in 0..<1000 { raw.append(UInt8(truncatingIfNeeded: i * 37)) }
        let frames = SysExCodec.encode(raw)
        XCTAssertEqual(frames.count, (1000 + 244) / 245)
        for f in frames {
            XCTAssertEqual(Array(f.prefix(4)), SysExCodec.header)
            XCTAssertEqual(f.last, 0xF7)
            XCTAssertTrue(f.dropFirst().dropLast().allSatisfy { $0 < 0x80 }, "SysEx data must be 7-bit")
            XCTAssertLessThanOrEqual(f.count, 285)
        }
        var d = SysExCodec.Decoder()
        XCTAssertEqual(d.feed(frames.flatMap { $0 }), raw)
    }

    func testKnownVector() {
        // "A" (0x41) and 0xC3 0xA9 ("é"): msb byte has bits 1 and 2 set.
        let f = SysExCodec.encode(Data([0x41, 0xC3, 0xA9]))
        XCTAssertEqual(f, [[0xF0, 0x7D, 0x45, 0x4C, 0x06, 0x41, 0x43, 0x29, 0xF7]])
    }

    func testDecoderHandlesSplitPacketsRealtimeAndForeignSysEx() {
        let line = Data("{\"t\":\"hello\",\"id\":1}\n".utf8)
        let bytes = SysExCodec.encode(line, maxRaw: 9).flatMap { $0 }
        var stream: [UInt8] = [0xF0, 0x43, 0x10, 0x01, 0xF7, 0x90, 0x40, 0x7F]  // Yamaha SysEx + note on
        for (i, b) in bytes.enumerated() {
            stream.append(b)
            if i % 5 == 0 { stream.append(0xF8) }  // MIDI clock in the middle
        }
        var d = SysExCodec.Decoder()
        var out = Data()
        for chunk in stride(from: 0, to: stream.count, by: 3) {
            out += d.feed(stream[chunk..<min(chunk + 3, stream.count)])
        }
        XCTAssertEqual(out, line)
    }

    @MainActor
    func testDualTransportPrefersCableAndRehandshakesOnSwitch() {
        let ble = FakeTransport(), usb = FakeTransport()
        let dual = DualTransport(ble: ble, usb: usb)
        var states: [TransportState] = []
        var got = Data()
        dual.onState = { states.append($0) }
        dual.onReceive = { got += $0 }
        dual.start()
        XCTAssertTrue(ble.started && usb.started)

        ble.state = .ready
        XCTAssertEqual(dual.medium, .bluetooth)
        XCTAssertEqual(states.last, .ready)
        dual.write(Data([1]))
        XCTAssertEqual(ble.written, [Data([1])])

        states.removeAll()
        usb.state = .ready  // cable plugged in
        XCTAssertEqual(dual.medium, .usb)
        XCTAssertEqual(states, [.connecting, .ready])
        dual.write(Data([2]))
        XCTAssertEqual(usb.written, [Data([2])])

        ble.receive(Data([9]))  // stale traffic from the idle medium is ignored
        usb.receive(Data([7]))
        XCTAssertEqual(got, Data([7]))

        states.removeAll()
        usb.state = .idle  // unplugged: back to Bluetooth
        XCTAssertEqual(dual.medium, .bluetooth)
        XCTAssertEqual(states, [.connecting, .ready])

        ble.state = .scanning
        XCTAssertNil(dual.medium)
        XCTAssertEqual(dual.state, .scanning)
    }

    @MainActor
    func testFirstReadyTransportUsesWhicheverCableIsReady() {
        let midi = FakeTransport(), mux = FakeTransport()
        let t = FirstReadyTransport([midi, mux])
        var got: [Data] = []
        var states: [TransportState] = []
        t.onReceive = { got.append($0) }
        t.onState = { states.append($0) }
        t.start()
        XCTAssertTrue(midi.started && mux.started)
        XCTAssertEqual(t.state, .idle)
        mux.state = .connecting
        XCTAssertEqual(t.state, .connecting)
        mux.state = .ready
        XCTAssertEqual(t.state, .ready)
        t.write(Data("a".utf8))
        XCTAssertEqual(mux.written, [Data("a".utf8)])
        XCTAssertTrue(midi.written.isEmpty)
        midi.receive(Data("x".utf8))  // not the active part: ignored
        mux.receive(Data("y".utf8))
        XCTAssertEqual(got, [Data("y".utf8)])
        midi.state = .ready  // the active part stays
        t.write(Data("b".utf8))
        XCTAssertEqual(mux.written.count, 2)
        mux.state = .idle  // unplugged: hands over to MIDI with a re-handshake
        XCTAssertEqual(t.state, .ready)
        XCTAssertEqual(Array(states.suffix(2)), [.connecting, .ready])
        t.write(Data("c".utf8))
        XCTAssertEqual(midi.written, [Data("c".utf8)])
        midi.state = .idle
        XCTAssertEqual(t.state, .idle)
    }
}

@MainActor
private final class FakeTransport: LinkTransport {
    var onReceive: ((Data) -> Void)?
    var onState: ((TransportState) -> Void)?
    var state: TransportState = .idle { didSet { if state != oldValue { onState?(state) } } }
    var linkRSSI: Int? { nil }
    var started = false
    var written: [Data] = []
    func start() { started = true }
    func stop() { started = false; state = .idle }
    func write(_ data: Data) { written.append(data) }
    func receive(_ d: Data) { onReceive?(d) }
}
