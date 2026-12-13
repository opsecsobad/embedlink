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
