import Foundation
import XCTest

@testable import EmbedLinkCore

/// v0.6 full remote control: custom portal HTML, beacon SSID list, BLE-spam names, universal STOP.
final class RemoteControlTests: XCTestCase {
    @MainActor
    func makeModel() async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-rc-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-rc-\(UUID().uuidString)")!
        defaults.set(true, forKey: "el.simulator")
        let model = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults)
        model.timeScale = 0.01
        model.connect()
        await waitUntil(5) { model.isConnected }
        return (model, dir)
    }

    @MainActor
    func testCtrlCapAdvertised() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(m.hasRemoteControl)
    }

    @MainActor
    func testPortalTemplateImportSelectDelete() async throws {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        m.importPortalTemplate(name: "login", html: Data("<html>hi</html>".utf8))
        await waitUntil { m.portalTemplates.contains("login.html") }
        XCTAssertNotNil(m.mock?.files["/littlefs/portals/login.html"])

        m.setPortalTemplate("login.html")
        await waitUntil { m.mock?.cfg["portal.template"] == "login.html" }
        XCTAssertEqual(m.portalTemplate, "login.html")

        m.deletePortalTemplate("login.html")
        await waitUntil { m.mock?.files["/littlefs/portals/login.html"] == nil }
        await waitUntil { m.mock?.cfg["portal.template"] == "" }
    }

    @MainActor
    func testBeaconSSIDUploadAndClear() async throws {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        m.beaconSSIDs = "Free WiFi\n  \nHack Me\n"
        m.uploadBeaconSSIDs()
        await waitUntil { m.beaconListOnDevice }
        let data = m.mock?.files[AppModel.Device.beaconList]
        XCTAssertEqual(data.map { String(decoding: $0, as: UTF8.self) }, "Free WiFi\nHack Me\n")

        m.clearBeaconSSIDs()
        await waitUntil { !m.beaconListOnDevice }
        XCTAssertNil(m.mock?.files[AppModel.Device.beaconList])
    }

    @MainActor
    func testBlespamNamesRoundTrip() async throws {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        let got = await m.refreshBlespamNames(.swiftPair)
        XCTAssertEqual(got, ["My iPhone", "Office AirPods"])

        m.setBlespamNames(.swiftPair, ["A", String(repeating: "x", count: 40), ""])
        // Poll the device (the set is fire-and-forget) until the round trip reflects the new list.
        var after: [String] = []
        for _ in 0..<80 {
            after = await m.refreshBlespamNames(.swiftPair)
            if after.first == "A" { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(after.first, "A")
        XCTAssertEqual(after.count, 2) // empty entry dropped
        XCTAssertEqual(after.last?.count, 29) // truncated to 29 bytes
    }

    @MainActor
    func testDirectCommandsRunHeadless() async throws {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        // RF scan fires a Bruce CLI line directly (no menu); output lands in the console.
        m.rfScan(fromMHz: 433.0, toMHz: 434.0)
        await waitUntil(5) { m.directConsole.contains { $0.contains("433") } }
        XCTAssertEqual(m.directTitle, "RF scan 433.0–434.0 MHz")
        XCTAssertFalse(m.directRunning) // the mock scan returns quickly
        XCTAssertNil(m.bruceRun)        // direct run did not open a menu feature

        m.rfidRead(timeoutMs: 1000)
        await waitUntil(5) { m.directConsole.contains { $0.contains("UID") } }

        m.ledHex("#ff8800")
        await waitUntil(5) { m.directConsole.contains { $0.lowercased().contains("led") } }
    }

    @MainActor
    func testUniversalStop() async throws {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        _ = await m.runBruce(["RF", "Spectrum"]) // a feature that keeps the link
        await waitUntil { m.bruceRun != nil }
        let stopped = await m.stopFeature()
        XCTAssertTrue(stopped)
        XCTAssertNil(m.bruceRun)
    }
}
