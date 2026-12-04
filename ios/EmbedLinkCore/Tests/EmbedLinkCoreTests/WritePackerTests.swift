import Foundation
import XCTest
@testable import EmbedLinkCore

final class WritePackerTests: XCTestCase {
    private func drain(_ p: inout WritePacker) -> [Data] {
        var out: [Data] = []
        while let d = p.popFirst() { out.append(d) }
        return out
    }

    private func line(_ n: Int, _ fill: UInt8 = 0x61) -> Data {
        Data(repeating: fill, count: n - 1) + Data([0x0A])
    }

    func testChunkLinesArePackedBackToBack() {
        var p = WritePacker()
        var all = Data()
        for i in 0..<100 {
            let l = line(290, UInt8(0x41 + i % 26))
            all += l
            p.append(l, max: 244)
        }
        let packets = drain(&p)
        XCTAssertEqual(packets.reduce(Data(), +), all)          // bytes and order unchanged
        XCTAssertTrue(packets.allSatisfy { $0.count <= 244 })
        XCTAssertEqual(packets.count, (290 * 100 + 243) / 244)  // 119 packets instead of 200
        XCTAssertTrue(p.isEmpty)
    }

    func testShortLineIsNeverSplit() {
        var p = WritePacker()
        p.append(line(200), max: 244)
        let kill = Data(#"{"t":"reboot","force":true}"#.utf8) + Data([0x0A])  // 28 B, fits the 44 B left
        p.append(kill, max: 244)
        p.append(line(100), max: 244)                            // 16 B left: starts a new packet
        let packets = drain(&p)
        XCTAssertEqual(packets.map(\.count), [228, 100])
        XCTAssertTrue(packets[0].suffix(kill.count) == kill)
    }

    func testLongLineTopsUpThenSplits() {
        var p = WritePacker()
        p.append(line(100), max: 244)
        p.append(line(600), max: 244)
        XCTAssertEqual(drain(&p).map(\.count), [244, 244, 212])
    }

    func testNothingIsJoinedOnceSent() {
        var p = WritePacker()
        p.append(line(50), max: 244)
        XCTAssertEqual(p.popFirst()?.count, 50)                  // written: the radio was ready
        p.append(line(50), max: 244)
        XCTAssertEqual(p.popFirst()?.count, 50)                  // a new packet, not appended to the sent one
        XCTAssertNil(p.popFirst())
    }

    func testLongQueueCompactsAndKeepsOrder() {
        var p = WritePacker()
        var all = Data()
        for i in 0..<3000 {
            let l = line(244, UInt8(i % 250))
            all += l
            p.append(l, max: 244)
        }
        var out = Data()
        for _ in 0..<1500 { out += p.popFirst()! }
        for i in 0..<10 { let l = line(244, UInt8(i)); all += l; p.append(l, max: 244) }
        while let d = p.popFirst() { out += d }
        XCTAssertEqual(out, all)
        XCTAssertEqual(p.count, 0)
    }

    func testSlicedInputAndTinyMax() {
        var p = WritePacker()
        let big = Data("xxhello\n".utf8)
        p.append(big[2...], max: 2)                              // a Data slice with a non-zero startIndex
        XCTAssertEqual(drain(&p), [Data("he".utf8), Data("ll".utf8), Data("o\n".utf8)])
    }
}
