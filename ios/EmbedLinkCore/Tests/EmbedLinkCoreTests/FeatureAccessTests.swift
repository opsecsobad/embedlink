import XCTest
@testable import EmbedLinkCore

final class FeatureAccessTests: XCTestCase {
    func testBluetoothOffersOnlyFeaturesBesideTheLink() {
        XCTAssertTrue(FeatureAccess.allows(["IR", "IR Read"], on: .bluetooth))
        XCTAssertTrue(FeatureAccess.allows(["RF", "Scan/copy"], on: .bluetooth))
        XCTAssertTrue(FeatureAccess.allows(["RFID", "Read tag"], on: .bluetooth))
        XCTAssertTrue(FeatureAccess.allows(["GPS", "Wardriving", "Scan WiFi Networks"], on: .bluetooth))
        XCTAssertTrue(FeatureAccess.allows(["Files"], on: .bluetooth))
        XCTAssertTrue(FeatureAccess.allows(["BLE", "BLE Scan"], on: .bluetooth))
        XCTAssertFalse(FeatureAccess.allows(["WiFi", "Wifi Atks", "Beacon SPAM"], on: .bluetooth))
        XCTAssertFalse(FeatureAccess.allows(["WiFi", "Evil Portal"], on: .bluetooth))
        XCTAssertFalse(FeatureAccess.allows(["BLE", "BLE Spam", "Random / All"], on: .bluetooth))
        XCTAssertFalse(FeatureAccess.allows(["GPS", "Wardriving", "Scan BLE Devices"], on: .bluetooth))
        XCTAssertFalse(FeatureAccess.allows(["RFID", "PN532 BLE"], on: .bluetooth))
        XCTAssertFalse(FeatureAccess.allows(["Pixie", "WPS Pixie-Dust"], on: .bluetooth))
        // branches that lead to an allowed feature stay visible
        XCTAssertTrue(FeatureAccess.allows(["WiFi"], on: .bluetooth))
        XCTAssertTrue(FeatureAccess.allows(["GPS", "Wardriving"], on: .bluetooth))
        XCTAssertFalse(FeatureAccess.allows(["Pixie"], on: .bluetooth))
    }

    func testCableOffersEverythingButUSBDeviceFeatures() {
        XCTAssertTrue(FeatureAccess.allows(["WiFi", "Wifi Atks", "Beacon SPAM"], on: .cable))
        XCTAssertTrue(FeatureAccess.allows(["BLE", "BLE Spam", "Random / All"], on: .cable))
        XCTAssertTrue(FeatureAccess.allows(["Pixie", "WPS Pixie-Dust"], on: .cable))
        XCTAssertTrue(FeatureAccess.allows(["IR", "IR Read"], on: .cable))
        XCTAssertFalse(FeatureAccess.allows(["Others", "BadUSB & HID", "BadUSB"], on: .cable))
        XCTAssertFalse(FeatureAccess.allows(.keyboard, on: .cable))
        XCTAssertTrue(FeatureAccess.allows(.evilPortal, on: .cable))
        XCTAssertFalse(FeatureAccess.allows(.evilPortal, on: .bluetooth))
    }

    func testDisconnectedOffersNothing() {
        XCTAssertFalse(FeatureAccess.allows(["IR", "IR Read"], on: .none))
        for t in FeatureAccess.Tile.allCases { XCTAssertEqual(FeatureAccess.allows(t, on: .none), t == .settings) }
    }

    func testEveryLeafHasAnAnswerAndCableAddsMany() {
        XCTAssertGreaterThan(FeatureAccess.cableOnlyCount(in: BruceTreeNode.root), 40)
        // every leaf allowed over Bluetooth is also allowed over the cable, except USB device features
        func walk(_ n: BruceTreeNode, _ p: [String]) {
            for k in n.items {
                let path = p + [k.name]
                if k.isLeaf, FeatureAccess.allows(path, on: .bluetooth), !path.starts(with: ["Others", "BadUSB & HID"]) {
                    XCTAssertTrue(FeatureAccess.allows(path, on: .cable), path.joined(separator: " › "))
                }
                walk(k, path)
            }
        }
        if let r = BruceTreeNode.root { walk(r, []) }
    }
}

final class DevicePromptTests: XCTestCase {
    func testPromptParsesAndCleans() {
        let p = DevicePrompt(["pid": .int(3), "title": .string("Password"), "text": .string(""), "max": .int(8),
                              "mask": .bool(true), "kind": .string("text")])!
        XCTAssertEqual(p.id, 3)
        XCTAssertTrue(p.mask)
        XCTAssertEqual(p.clean("abcdefghijk"), "abcdefgh")
        let h = DevicePrompt(["pid": .int(4), "kind": .string("hex")])!
        XCTAssertEqual(h.clean("de ad-zz"), "DE AD")
        let n = DevicePrompt(["pid": .int(5), "kind": .string("num")])!
        XCTAssertEqual(n.clean("433.92 MHz"), "433.92")
        XCTAssertNil(DevicePrompt(["title": .string("no id")]))
    }

    @MainActor
    func testPromptEventOpensAndCloses() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-prompt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: UserDefaults(suiteName: "prompt-\(UUID())")!, seedSamples: false)
        m.handlePromptEvent(["pid": .int(7), "title": .string("SSID"), "open": .bool(true)])
        XCTAssertEqual(m.devicePrompt?.title, "SSID")
        m.handlePromptEvent(["pid": .int(7), "open": .bool(false)])
        XCTAssertNil(m.devicePrompt)
    }
}

final class ScreenPushTests: XCTestCase {
    private func rec(_ fn: UInt8, _ vals: [Int], _ text: String = "") -> [UInt8] {
        var b: [UInt8] = [0xAA, 0, fn]
        for v in vals { b += [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
        b += Array(text.utf8)
        b[1] = UInt8(b.count)
        return b
    }

    func testTextLinesFromDrawLog() {
        var log = rec(0, [0])                                      // fill screen
        log += rec(16, [10, 40, 1, 0xFFFF, 0], "SSID: Home")       // drawString
        log += rec(16, [200, 41, 1, 0xFFFF, 0], "ch 6")            // same row
        log += rec(17, [10, 20, 2, 0xFFFF, 0], "AP info")          // print, higher up
        log += rec(2, [0, 0, 10, 10, 0])                           // fillRect (ignored)
        XCTAssertEqual(ScreenMirror.textLines(log: log), ["AP info", "SSID: Home  ch 6"])
    }

    func testFramerTakesBigScreenLinesInPieces() {
        var f = LineFramer(maxLineBytes: EmbedLinkProtocol.maxIncomingLineBytes)
        let body = "{\"t\":\"scr.f\",\"b\":\"" + String(repeating: "A", count: 40_000) + "\"}"
        let bytes = Data((body + "\nshort\n").utf8)
        var out: [LineFramer.Output] = []
        var i = 0
        while i < bytes.count { let n = min(2048, bytes.count - i); out += f.feed(bytes.subdata(in: i..<(i + n))); i += n }
        XCTAssertEqual(out, [.line(body), .line("short")])
    }
}

final class ScreenDeltaTests: XCTestCase {
    private func rec(_ fn: UInt8, _ v: UInt8) -> [UInt8] { [0xAA, 5, fn, 0, v] }

    func testKeyframeThenCopiesAndLiterals() {
        var d = ScreenDelta()
        let a = rec(0, 1), b = rec(2, 2), c = rec(16, 3), x = rec(16, 9)
        XCTAssertEqual(d.apply(a + b + c, key: true), a + b + c)
        // keep a and b (copy run 0,2), replace c with x
        XCTAssertEqual(d.apply([0xCC, 0, 2] + x, key: false), a + b + x)
        // reorder: x first, then a
        XCTAssertEqual(d.apply([0xCC, 2, 1, 0xCC, 0, 1], key: false), x + a)
    }

    func testBadCopyAsksForKeyframe() {
        var d = ScreenDelta()
        _ = d.apply(rec(0, 1), key: true)
        XCTAssertNil(d.apply([0xCC, 0, 5], key: false))
        XCTAssertNil(d.apply([0x01, 0x02], key: false))
        XCTAssertNil(d.apply([0xCC, 0, 1], key: true))
    }
}
