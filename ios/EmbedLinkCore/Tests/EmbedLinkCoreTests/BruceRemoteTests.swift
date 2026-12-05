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
    func makeModel(legacy: Bool = false) async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-bruce-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-bruce-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        if legacy { let p = MockPeripheral(timeScale: 0.01); p.legacyFirmware = true; m.mock = p }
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
        let n = await m.runBrucePath(["Config", "Display & UI"])
        XCTAssertEqual(n, 2)
        XCTAssertEqual(m.bruceMenu?.title, "Display & UI")
        m.openAppStore()
        await waitUntil { m.mock?.bruceRunning == "App Store" && !m.bruceBusy }
        let missing = await m.openBruceApp("Not A Menu")
        XCTAssertFalse(missing)
        XCTAssertEqual(m.toast?.text, "Not A Menu isn't in this firmware's main menu")
        m.disconnect()
    }

    @MainActor
    func testBLEAppPausesLinkWithoutWaiting() async {
        let (m, dir) = await makeModel(legacy: true)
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

final class BruceRunTests: XCTestCase {
    @MainActor
    func make(legacy: Bool = false) async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-run-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-run-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        if legacy { let p = MockPeripheral(timeScale: 0.01); p.legacyFirmware = true; m.mock = p }
        m.connect()
        await waitUntil(5) { m.isConnected }
        return (m, dir)
    }

    func testTreeIsPreloaded() {
        let wifi = BruceTreeNode.node(at: ["WiFi"])
        XCTAssertNotNil(wifi?.child(named: "Wifi Atks"))
        XCTAssertFalse(wifi!.items.contains { $0.name == "Main Menu" })
        XCTAssertEqual(BruceNative.match(["IR", "IR Read"]), .learnIR)
        XCTAssertNil(BruceNative.match(["IR", "Custom IR"]))
    }

    @MainActor
    func testRunSendsOneCommand() async {
        let (m, dir) = await make()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = await m.runBruce(["RF", "Spectrum"])  // from the main menu
        XCTAssertEqual(m.mock?.bruceRunning, "Spectrum")
        XCTAssertEqual(m.bruceRun, ["RF", "Spectrum"])
        let before = m.linkLog.filter { $0.text.contains("menurun") }.count
        _ = await m.runBruce(["IR", "TV-B-Gone"])     // while a feature runs: device backs out itself
        XCTAssertEqual(m.mock?.bruceRunning, nil)
        XCTAssertEqual(m.linkLog.filter { $0.text.contains("menurun") }.count, before + 1)
        let bad = await m.runBruce(["RF", "Nope"])
        XCTAssertFalse(bad)
        XCTAssertEqual(m.toast?.text, "⚠️ 'Nope' isn't in RF")
        m.stopBruce()
        XCTAssertNil(m.bruceRun)
        m.disconnect()
    }

    @MainActor
    func testInteractiveWifiTargetedFlow() async {
        let (m, dir) = await make()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Real firmware (radioshare): launching Wi-Fi keeps the link, so the phone can drive it.
        XCTAssertEqual(m.deviceInfo?.has("radioshare"), true)

        // Launch the attack menu; the live list comes to the phone.
        m.startInteractive(["WiFi", "Wifi Atks"])
        await waitUntil(5) { m.bruceMenu?.title == "Wifi Atks" && m.bruceMenu?.live == true }

        // Pick "Target Atks" → Bruce scans and sends the networks back as a live list.
        m.selectBruceOption(m.bruceMenu!.index(of: "Target Atks")!)
        await waitUntil(5) { (m.bruceMenu?.scannedAPs.count ?? 0) >= 4 }
        let aps = m.bruceMenu!.scannedAPs
        XCTAssertTrue(m.bruceMenu!.looksLikeScan)
        XCTAssertTrue(aps.contains { $0.ssid == "HomeWiFi" && $0.locked && $0.rssi == -42 && $0.channel == 6 })
        XCTAssertTrue(aps.contains { $0.ssid == "FreePublic" && !$0.locked && $0.security == "Open" })

        // Select a network → its action menu (Deauth / Clear Attack).
        m.selectBruceOption(aps.first!.index)
        await waitUntil(5) { m.bruceMenu?.options.contains("Deauth") == true }
        XCTAssertFalse(m.bruceMenu!.looksLikeScan)

        // Fire the targeted attack.
        m.selectBruceOption(m.bruceMenu!.index(of: "Deauth")!)
        await waitUntil(5) { m.mock?.bruceRunning?.hasPrefix("Deauth") == true }
        m.disconnect()
    }

    @MainActor
    func testScannedAPParsing() {
        let m = BruceMenu(kind: .regular, title: "Select Network",
                          options: ["#HomeWiFi (-42|WPA2/PSK|ch.6)", "FreePublic (-80|Open|ch.11)", "Main Menu"])
        let aps = m.scannedAPs
        XCTAssertEqual(aps.count, 2)
        XCTAssertEqual(aps[0].ssid, "HomeWiFi"); XCTAssertTrue(aps[0].locked); XCTAssertEqual(aps[0].bars, 4)
        XCTAssertEqual(aps[1].ssid, "FreePublic"); XCTAssertFalse(aps[1].locked); XCTAssertEqual(aps[1].bars, 2)
        XCTAssertEqual(aps[1].index, 1) // the menusel index, skipping nothing before it
        // A plain menu is not a scan list.
        XCTAssertFalse(BruceMenu(kind: .sub, title: "RF", options: ["Scan/copy", "Spectrum"]).looksLikeScan)
    }

    @MainActor
    func testWiFiPausesLinkWithoutWaiting() async {
        let (m, dir) = await make(legacy: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ok = await m.runBruce(["WiFi", "Connect to Wifi"])
        XCTAssertTrue(ok)
        XCTAssertEqual(m.bruceRun, ["WiFi", "Connect to Wifi"])
        XCTAssertEqual(m.toast?.text, "🔵 Connect to Wifi is running on the T-Embed — the link reconnects when you leave WiFi")
        await waitUntil { m.mock?.bruceRunning == "Connect to Wifi" }
        m.disconnect()
    }

    func testWhichPathsPauseTheLink() {
        // Firmware before v0.5: opening WiFi or BLE drops the link.
        XCTAssertTrue(BruceApp.pausesLink(["WiFi", "Evil Portal"], radioShare: false))
        XCTAssertTrue(BruceApp.pausesLink(["BLE", "BLE Scan"], radioShare: false))
        XCTAssertFalse(BruceApp.pausesLink(["RF", "Spectrum"], radioShare: false))
        // v0.5 (`radioshare`): Wi-Fi and the stack-sharing BLE features keep it, other BLE features don't.
        XCTAssertFalse(BruceApp.pausesLink(["WiFi", "Evil Portal"], radioShare: true))
        XCTAssertFalse(BruceApp.pausesLink(["BLE"], radioShare: true))
        XCTAssertFalse(BruceApp.pausesLink(["BLE", "BLE Scan"], radioShare: true))
        XCTAssertFalse(BruceApp.pausesLink(["BLE", "BLE Spam"], radioShare: true))
        XCTAssertFalse(BruceApp.pausesLink(["BLE", "iBeacon"], radioShare: true))
        XCTAssertTrue(BruceApp.pausesLink(["BLE", "Bad BLE"], radioShare: true))
        XCTAssertTrue(BruceApp.pausesLink(["BLE", "Media Cmds"], radioShare: true))
    }

    @MainActor
    func testKillswitch() async {
        let (m, dir) = await make()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = await m.runBruce(["RF", "Spectrum"])
        m.rebootDevice()
        await waitUntil { m.mock?.reboots == 1 }
        XCTAssertNil(m.mock?.bruceRunning)
        m.disconnect()
    }
}

final class CustomSoundTests: XCTestCase {
    @MainActor
    func testImportSelectPlayDelete() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-snd-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = UserDefaults(suiteName: "el-snd-\(UUID())")!
        let svc = NullServices()
        let m = AppModel(services: svc, storeRoot: dir, defaults: defaults, seedSamples: false)
        XCTAssertFalse(m.importSound(name: "notes.txt", data: Data("x".utf8)))
        XCTAssertTrue(m.importSound(name: "Scream.mp3", data: Data(count: 100)))
        XCTAssertTrue(m.importSound(name: "Scream.mp3", data: Data(count: 100)))
        XCTAssertEqual(m.customSounds, ["Scream 2.mp3", "Scream.mp3"])
        XCTAssertEqual(m.customSound, "Scream 2.mp3")
        m.testAlarm()
        XCTAssertEqual(svc.alarmCustom?.lastPathComponent, "Scream 2.mp3")
        m.stopAlarm()
        // Survives a restart; deleting the selected one falls back to the built-in sound.
        let m2 = AppModel(services: svc, storeRoot: dir, defaults: defaults, seedSamples: false)
        XCTAssertEqual(m2.customSound, "Scream 2.mp3")
        m2.deleteSound("Scream 2.mp3")
        XCTAssertNil(m2.customSound)
        m2.setCustomSound("Scream.mp3")
        m2.setAlarmSound(.horn)
        XCTAssertNil(m2.customSound)
    }
}
