import Foundation
import XCTest

@testable import EmbedLinkCore

final class BruceRemoteTests: XCTestCase {
    func testParseMenuCommand() {
        let out = #"{"live":true,"screen":"WiFi","m":{"width":320, "height":170,"menu":"sub_menu","menu_title":"WiFi", "options":[{"n":0,"label":"Connect to Wifi"},{"n":1,"label":"Wifi Atks"},{"n":2,"label":"Main Menu"}], "active":1}}"#
        let m = BruceMenu.parse("COMMAND: menu\r\n" + out + "\r\n#")
        XCTAssertEqual(m?.kind, .sub)
        XCTAssertEqual(m?.title, "WiFi")
        XCTAssertEqual(m?.options, ["Connect to Wifi", "Wifi Atks", "Main Menu"])
        XCTAssertEqual(m?.active, 1)
        XCTAssertEqual(m?.live, true)
        XCTAssertEqual(m?.index(of: "wifi atks"), 1)
        XCTAssertEqual(m?.index(of: "Connect"), 0)
    }

    func testParsePlainOptionsJSONAndBrokenQuotes() {
        let plain = #"{"width":320, "height":170,"menu":"main_menu","menu_title":"Main Menu", "options":[{"n":0,"label":"WiFi"}], "active":0}"#
        XCTAssertEqual(BruceMenu.parse(plain)?.kind, .main)
        // Bruce doesn't escape quotes inside labels.
        let broken = #"{"live":false,"screen":"x","m":{"menu":"regular_menu","menu_title":"Files", "options":[{"n":0,"label":"My "best" file.ir"},{"n":1,"label":"Back"}], "active":1}}"#
        let m = BruceMenu.parse(broken)
        XCTAssertEqual(m?.options, [#"My "best" file.ir"#, "Back"])
        XCTAssertEqual(m?.live, false)
        XCTAssertEqual(m?.active, 1)
        XCTAssertEqual(m?.title, "Files")
    }

    func testCatalogMatchesBruceMainMenu() {
        let names = BruceApp.catalog.map(\.name)
        XCTAssertEqual(names.first, "WiFi")
        XCTAssertEqual(names.last, "Config")
        XCTAssertFalse(names.contains("iPhone"))
        let root = BruceTreeNode.root!
        for n in names { XCTAssertNotNil(root.child(named: n), n) }
        XCTAssertEqual(BruceApp.catalog.first?.subtitle, "Connect to Wifi · Start WiFi AP · Wifi Atks")
    }

    @MainActor
    func makeModel() async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-bruce-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-bruce-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        m.connect()
        await waitUntil(5) { m.isConnected }
        return (m, dir)
    }

    @MainActor
    func testOpenAppSelectRunAndBack() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ok = await m.openBruceApp("RF")
        XCTAssertTrue(ok)
        XCTAssertEqual(m.bruceMenu?.title, "RF")
        XCTAssertEqual(m.bruceMenu?.live, true)
        XCTAssertEqual(m.activity.first?.text, "T-Embed › RF")

        // A leaf runs a feature: the menu is no longer live.
        let scan = m.bruceMenu!.index(of: "Scan/copy")!
        m.selectBruceOption(scan)
        await waitUntil { m.bruceMenu?.live == false && !m.bruceBusy }
        XCTAssertEqual(m.mock?.bruceRunning, "Scan/copy")
        XCTAssertEqual(m.bruceMenu?.screen, "Scan/copy")

        // Back (esc) stops it.
        m.bruceNav(.esc)
        await waitUntil { m.bruceMenu?.live == true }
        XCTAssertNil(m.mock?.bruceRunning)

        // Opening another app from deep inside goes back through the main menu.
        let ok2 = await m.openBruceApp("Config")
        XCTAssertTrue(ok2)
        XCTAssertEqual(m.bruceMenu?.title, "Config")
        m.disconnect()
    }

    @MainActor
    func testPathAndAppStore() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let n = await m.runBrucePath(["WiFi", "Wifi Atks"])
        XCTAssertEqual(n, 2)
        XCTAssertEqual(m.bruceMenu?.title, "Wifi Atks")
        m.openAppStore()
        await waitUntil { m.mock?.bruceRunning == "App Store" && !m.bruceBusy }
        let missing = await m.openBruceApp("Not A Menu")
        XCTAssertFalse(missing)
        XCTAssertEqual(m.toast?.text, "Not A Menu isn't in this firmware's main menu")
        m.disconnect()
    }

    @MainActor
    func testBLEAppPausesLinkWithoutWaiting() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ok = await m.openBruceApp("BLE")
        XCTAssertTrue(ok)
        XCTAssertNil(m.bruceMenu)
        XCTAssertEqual(m.toast?.text, "🔵 BLE is open on the T-Embed — the link reconnects when you leave it")
        m.disconnect()
    }

    @MainActor
    func testDimModeSendsCfgAndResetsOnDisconnect() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.setScreenOff(true)
        XCTAssertTrue(m.screenOff)
        await waitUntil { m.mock?.cfg["screen.off"] == .bool(true) }
        m.setScreenOff(false)
        await waitUntil { m.mock?.cfg["screen.off"] == .bool(false) }
        m.setScreenOff(true)
        m.disconnect()
        XCTAssertFalse(m.screenOff)
    }
}

final class ImportTests: XCTestCase {
    @MainActor
    func testPlusButtonFilterAndUpload() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-imp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = UserDefaults(suiteName: "el-imp-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        m.connect()
        await waitUntil(5) { m.isConnected }
        XCTAssertEqual(m.storageDefault, .both)

        // NFC screen: accepts .nfc and .rfid, rejects an IR file.
        let ir = Data("Filetype: IR signals file\n".utf8)
        let nfc = Data("Device type: NTAG215\nUID: 04 11 22\n".utf8)
        let added = m.importFiles([("Tag.rfid", nfc), ("Card.nfc", nfc), ("TV.ir", ir)], accept: [.nfc])
        XCTAssertEqual(added.map(\.name), ["Tag.rfid", "Card.nfc"])
        XCTAssertEqual(m.toast?.text, "⚠️ Skipped TV.ir — expected .nfc/.rfid")
        XCTAssertNil(m.files.first { $0.name == "TV.ir" })
        // Default save = Both → uploaded to the T-Embed too.
        await waitUntil { m.files.filter { $0.kind == .nfc && $0.location == .both }.count == 2 }
        XCTAssertNotNil(m.mock?.files["/littlefs/nfc/Tag.rfid"])

        // Settings "+": anything known.
        let all = m.importFiles([("payload.txt", Data("STRING hi".utf8)), ("x.pdf", Data())])
        XCTAssertEqual(all.first?.kind, .badusb)
        m.disconnect()
    }
}
