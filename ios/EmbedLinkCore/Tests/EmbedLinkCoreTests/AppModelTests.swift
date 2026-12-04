import Foundation
import XCTest

@testable import EmbedLinkCore

/// End-to-end: AppModel ⇄ DeviceLink ⇄ MockPeripheral, the same path the app uses in demo mode.
final class AppModelTests: XCTestCase {
    @MainActor
    func makeModel() async -> (AppModel, NullServices, URL, UserDefaults) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-test-\(UUID().uuidString)")
        let suite = "el-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "el.simulator")
        let services = NullServices()
        let model = AppModel(services: services, storeRoot: dir, defaults: defaults)
        model.timeScale = 0.01
        model.connect()
        await waitUntil(5) { model.isConnected }
        return (model, services, dir, defaults)
    }

    @MainActor
    func testConnectHandshakeAndReconcile() async throws {
        let (m, services, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(m.deviceInfo?.board, "T-Embed CC1101")
        XCTAssertTrue(services.keepAlive)
        XCTAssertEqual(m.activity.first?.text, "Connected to T-Embed")
        await waitUntil { m.files.first { $0.name == "LED_Strip.ir" }?.location == .device }
        XCTAssertEqual(m.files.first { $0.name == "LG_TV.ir" }?.location, .both)
        XCTAssertEqual(m.files.first { $0.name == "Samsung_TV.ir" }?.location, .phone)
        XCTAssertEqual(m.files.first { $0.name == "hello.js" }?.location, .device)
        XCTAssertEqual(m.mock?.cfg["storage.default"], "both")
        m.disconnect()
        XCTAssertFalse(services.keepAlive)
        XCTAssertEqual(m.linkStatus, .disconnected)
    }

    @MainActor
    func testRequireLinkToast() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-test-\(UUID().uuidString)")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: UserDefaults(suiteName: "el-\(UUID())")!)
        m.recordSub()
        XCTAssertEqual(m.toast?.text, "⚠️ T-Embed not connected")
        m.runTerminal("ls")
        XCTAssertEqual(m.termLines.last?.style, .err)
        m.runTerminal("help")
        XCTAssertTrue(m.termLines.last?.text.contains("wardrive") ?? false)
        m.runTerminal("clear")
        XCTAssertTrue(m.termLines.isEmpty)
    }

    @MainActor
    func testSubCaptureSaveSheetAndUpload() async throws {
        let (m, _, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.subFreq = "868.35"
        m.recordSub()
        XCTAssertTrue(m.subListening)
        await waitUntil { m.pendingSave != nil }
        XCTAssertFalse(m.subListening)
        XCTAssertEqual(m.pendingSave?.location, .both)
        m.commitSave(name: "MyGate", location: .both)
        await waitUntil { m.files.contains { $0.name == "MyGate.sub" } }
        let e = m.files.first { $0.name == "MyGate.sub" }!
        XCTAssertEqual(e.location, .both)
        XCTAssertTrue(e.meta.hasPrefix("868.35MHz"))
        XCTAssertNotNil(m.mock?.files["/littlefs/sub/MyGate.sub"])
        XCTAssertNotNil(m.store.data(for: e))
    }

    @MainActor
    func testSendPhoneOnlySubUsesPSRAM() async throws {
        let (m, _, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let door = m.files.first { $0.name == "Doorbell.sub" }!
        XCTAssertEqual(door.location, .phone)
        m.sendSub(door)
        await waitUntil { m.activity.first?.text == "Sub-GHz TX Doorbell.sub" }
        XCTAssertTrue(m.mock!.log.contains { $0.contains("\"path\":\"psram:\"") && $0.contains("sub.tx") })
    }

    @MainActor
    func testCycleLocationAndSync() async throws {
        let (m, _, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        await waitUntil { m.files.first { $0.name == "LED_Strip.ir" }?.location == .device }
        let strip = m.files.first { $0.name == "LED_Strip.ir" }!
        m.cycleLocation(strip)  // device → phone (download + rm)
        await waitUntil { m.files.first { $0.name == "LED_Strip.ir" }?.location == .phone }
        XCTAssertNil(m.mock?.files["/littlefs/ir/LED_Strip.ir"])
        m.cycleLocation(m.files.first { $0.name == "LED_Strip.ir" }!)  // phone → both (upload)
        await waitUntil { m.files.first { $0.name == "LED_Strip.ir" }?.location == .both }
        XCTAssertNotNil(m.mock?.files["/littlefs/ir/LED_Strip.ir"])
        m.syncFavorites()
        await waitUntil { m.toast?.text.hasPrefix("Synced") == true }
        XCTAssertNil(m.files.first { ($0.kind == .ir || $0.kind == .sub) && $0.location == .phone })
    }

    @MainActor
    func testRemotesSendAndLearnAndDB() async throws {
        let (m, services, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let lg = m.remoteFiles.first { $0.name == "LG_TV.ir" }!
        let file = await m.loadRemote(lg)
        XCTAssertEqual(file?.signals.count, 15)
        m.sendIR(remote: lg, signal: file!.signal(named: "Power")!)
        await waitUntil { m.activity.first?.text == "IR LG TV › Power" }
        // device-only file is fetched over BLE to draw its layout
        await waitUntil { m.files.first { $0.name == "LED_Strip.ir" }?.location == .device }
        let strip = await m.loadRemote(m.files.first { $0.name == "LED_Strip.ir" }!)
        XCTAssertEqual(strip.map { RemoteLayout(file: $0, fileName: "LED_Strip.ir").kind }, .led)
        // AC temperature
        let daikin = m.remoteFiles.first { $0.name == "Daikin_AC.ir" }!
        let ac = await m.loadRemote(daikin)
        m.sendIR(remote: daikin, signal: ac!.signal(named: "Temp+")!)
        XCTAssertEqual(m.acStates[daikin.id]?.temp, 23)
        // learn
        m.learnIR()
        await waitUntil { m.pendingSave != nil }
        XCTAssertTrue(m.pendingSave!.name.hasPrefix("Learned_"))
        m.commitSave(name: m.pendingSave!.name, location: .phone)
        await waitUntil { m.files.contains { $0.name.hasPrefix("Learned_") } }
        // IR DB
        m.irSearch = "sony"
        XCTAssertEqual(m.irSearchResults.count, 1)
        m.addFromDatabase(m.irSearchResults[0])
        await waitUntil { m.files.contains { $0.name == "Sony_Bravia_TV.ir" } }
        XCTAssertEqual(m.files.first { $0.name == "Sony_Bravia_TV.ir" }?.location, .both)
        XCTAssertEqual(m.irSearch, "")
        _ = services
    }

    @MainActor
    func testDeviceInitiatedFeatures() async throws {
        let (m, services, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mock = m.mock!
        // Find phone
        m.setAlarmSound(.horn)
        mock.simulateRingPhone(sound: .siren)
        await waitUntil { m.alarm != nil }
        XCTAssertEqual(services.alarmPlaying, .horn)  // phone's own setting wins
        XCTAssertEqual(m.alarm?.title, "FIND MY PHONE")
        m.stopAlarm()
        await waitUntil { mock.ringing == false }
        XCTAssertNil(services.alarmPlaying)
        // Fake call from device (CallKit unavailable → in-app screen)
        services.callKitAvailable = false
        mock.simulateFakeCall(name: "Boss", delay: 0)
        await waitUntil { m.fallbackCall == "Boss" }
        XCTAssertEqual(services.calls, ["Boss"])
        // Capture saved on the device straight to iPhone
        mock.simulateDeviceCapture(kind: .nfc, save: .phone)
        await waitUntil { m.files.contains { $0.kind == .nfc && $0.name.hasPrefix("Card_") } }
        XCTAssertNil(m.pendingSave)
        // Device picks an IR signal from phone storage
        var result: String?
        mock.simulateIRFromPhone(file: "Samsung_TV.ir", button: "Power") { result = $0 }
        await waitUntil { result != nil }
        XCTAssertEqual(result, "IR TX ▸ Power (Samsung32 0x07 0x02)")
        // Leash
        m.setLeash(true, meters: 8)
        await waitUntil { mock.cfg["leash"]?["on"] == .bool(true) }
        mock.phoneDistance = 12
        await waitUntil { m.alarm?.title == "PUT ME DOWN!" }
        XCTAssertEqual(services.alarmPlaying, .voice)
    }

    @MainActor
    func testFinder() async throws {
        let (m, _, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.scanBluetooth()
        XCTAssertTrue(m.finderScanning)
        await waitUntil { !m.finderScanning }
        XCTAssertEqual(m.foundDevices.count, 7)
        // Strongest first (the simulator adds ±3 dB jitter, so exact order of near devices may vary).
        XCTAssertEqual(m.foundDevices.map(\.rssi), m.foundDevices.map(\.rssi).sorted(by: >))
        XCTAssertTrue(["Apple Watch", "DualSense"].contains(m.foundDevices.first?.name ?? ""))
        let pods = m.foundDevices.first { $0.name == "AirPods Pro" }!
        m.track(pods)
        await waitUntil { (m.tracking?.history.count ?? 0) >= 1 }
        m.mock!.trackedDistance = 0.3
        await waitUntil { (m.tracking?.heat ?? 0) > 0.86 }
        m.stopTracking()
        XCTAssertEqual(m.activity.first?.text, "Found AirPods Pro 🎉")
    }

    @MainActor
    func testWardriveWithSimulatedGPS() async throws {
        let (m, services, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.toggleWardrive()
        await waitUntil { m.wardrive.running }
        XCTAssertTrue(services.locationOn)
        await waitUntil(8) { m.wardrive.networks.count >= 5 }
        XCTAssertGreaterThan(m.mock!.gpsFixes.count, 1)
        XCTAssertTrue(m.wardrive.achievements.contains(.first))
        m.toggleWardrive()
        await waitUntil { !m.wardrive.running }
        XCTAssertFalse(services.locationOn)
        let log = m.files.first { $0.kind == .wd }
        XCTAssertNotNil(log)
        XCTAssertTrue(String(decoding: m.store.data(for: log!)!, as: UTF8.self).hasPrefix("WigleWifi-1.4"))
        XCTAssertNotNil(m.latestWardriveCSV())
    }

    @MainActor
    func testVisualizerStreamsFrames() async throws {
        let (m, services, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.toggleViz()
        XCTAssertTrue(m.vizOn)
        XCTAssertTrue(services.micOn)
        for k in 0..<30 {
            services.micCallback?((0..<1024).map { Float(sin(Double($0 + k * 1024) * 0.05)) }, 44100)
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        await waitUntil { m.mock!.receivedVizFrames > 5 }
        m.toggleViz()
        XCTAssertFalse(services.micOn)
    }

    @MainActor
    func testTerminalAndPhoneListingFromDevice() async throws {
        let (m, _, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.runTerminal("neofetch")
        await waitUntil { m.termLines.contains { $0.text.contains("Host: LilyGO T-Embed CC1101 Plus") } }
        m.runTerminal("ls /iphone")
        await waitUntil { m.termLines.contains { $0.text.contains("Samsung_TV.ir") } }
        m.runTerminal("nonsense")
        // Output arrives first; the non-zero exit code then restyles it as an error.
        await waitUntil { m.termLines.last?.text.contains("command not found") == true && m.termLines.last?.style == .err }
        XCTAssertEqual(m.termLines.last?.style, .err)
        XCTAssertEqual(m.termHistory(step: -1), "nonsense")
        XCTAssertEqual(m.termHistory(step: -1), "ls /iphone")
        XCTAssertEqual(m.termHistory(step: 5), "")
    }

    @MainActor
    func testNFCReadWriteAndSettingsPersist() async throws {
        let (m, _, dir, defaults) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.readNFC()
        await waitUntil { m.lastCard != nil }
        XCTAssertNotNil(m.pendingSave)
        m.discardSave()
        m.nfcURL = "example.com/me"
        m.writeNFC()
        await waitUntil { m.toast?.text == "✅ NFC sticker written" }
        XCTAssertTrue(m.mock!.log.contains { $0.contains("https://example.com/me") })
        m.setStorageDefault(.phone)
        await waitUntil { m.mock?.cfg["storage.default"] == "phone" }
        m.callName = "Dad"
        XCTAssertEqual(defaults.string(forKey: "el.callName"), "Dad")
        XCTAssertEqual(defaults.string(forKey: "el.storage"), "phone")
    }

    @MainActor
    func testRebootReconnects() async throws {
        let (m, _, dir, _) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.mock!.simulateReboot()
        await waitUntil { !m.isConnected }
        await waitUntil(5) { m.isConnected }
        XCTAssertTrue(m.activity.contains { $0.text.hasPrefix("Link lost") })
    }
}
