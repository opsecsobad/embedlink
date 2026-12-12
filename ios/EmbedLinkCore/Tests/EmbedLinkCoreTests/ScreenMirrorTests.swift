import XCTest
@testable import EmbedLinkCore

final class ScreenMirrorTests: XCTestCase {
    private func rec(_ fn: UInt8, _ args: [Int], text: String = "") -> [UInt8] {
        var b: [UInt8] = [0xAA, 0, fn]
        for a in args { let v = UInt16(truncatingIfNeeded: a); b += [UInt8(v >> 8), UInt8(v & 0xFF)] }
        b += Array(text.utf8)
        b[1] = UInt8(b.count)
        return b
    }

    func testFillAndRect() {
        let log = rec(99, [320, 170, 1]) + rec(0, [0x0000]) + rec(2, [10, 10, 5, 5, 0xF800])
        let f = ScreenMirror.render(log: log)
        XCTAssertEqual(f.width, 320)
        XCTAssertEqual(f.pixel(12, 12).0, 255)  // red
        XCTAssertEqual(f.pixel(9, 9).0, 0)
    }

    func testTextUsesFont() {
        XCTAssertEqual(ScreenMirror.font.count, 1280)
        let log = rec(0, [0]) + rec(16, [0, 0, 1, 0xFFFF, 0xFFFF], text: "I")
        let f = ScreenMirror.render(log: log)
        var lit = 0
        for y in 0..<8 { for x in 0..<6 where f.pixel(x, y).0 == 255 { lit += 1 } }
        XCTAssertGreaterThan(lit, 5)
    }

    func testCentreStringAndNegativeCoords() {
        let log = rec(0, [0]) + rec(14, [160, 80, 2, 0x07E0, 0x07E0], text: "OK") + rec(2, [-5, -5, 8, 8, 0x001F])
        let f = ScreenMirror.render(log: log)
        XCTAssertEqual(f.pixel(1, 1).2, 255)  // blue square clipped at the corner
        var green = 0
        for x in 140..<180 { for y in 80..<96 where f.pixel(x, y).1 == 255 { green += 1 } }
        XCTAssertGreaterThan(green, 10)
    }

    func testGarbageIsSkipped() {
        let f = ScreenMirror.render(log: [1, 2, 3, 0xAA, 2])
        XCTAssertEqual(f.height, 170)
    }

    func testKeyboardOSCycle() {
        XCTAssertEqual(KeyboardOS.windows.next, .mac)
        XCTAssertEqual(KeyboardOS.linux.next, .windows)
        XCTAssertEqual(KeyboardOS.mac.superKey, "cmd")
    }
}
