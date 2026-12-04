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
        let ok = await m.openBruceApp("BLE")
        XCTAssertTrue(ok)
        XCTAssertEqual(m.bruceMenu?.title, "BLE")
        XCTAssertEqual(m.bruceMenu?.live, true)
        XCTAssertEqual(m.activity.first?.text, "T-Embed › BLE")

        // A leaf runs a feature: the menu is no longer live.
        let scan = m.bruceMenu!.index(of: "BLE Scan")!
        m.selectBruceOption(scan)
        await waitUntil { m.bruceMenu?.live == false && !m.bruceBusy }
        XCTAssertEqual(m.mock?.bruceRunning, "BLE Scan")
        XCTAssertEqual(m.bruceMenu?.screen, "BLE Scan")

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
