import Foundation
import XCTest
@testable import EmbedLinkCore

final class PortalTests: XCTestCase {
    @MainActor
    func makeModel() async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-ep-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-ep-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        m.connect()
        await waitUntil(5) { m.isConnected }
        return (m, dir)
    }

    func testParseCsvLine() {
        let f = PortalCred.parse("email: victim@example.com, password: hunter2")
        XCTAssertEqual(f.count, 2)
        XCTAssertEqual(f[0].0, "email"); XCTAssertEqual(f[0].1, "victim@example.com")
        XCTAssertEqual(f[1].0, "password"); XCTAssertEqual(f[1].1, "hunter2")
    }

    @MainActor
    func testStartPortalStreamsCredsLive() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(m.deviceInfo?.has("portal"), true)

        m.startEvilPortal(ssid: "Free Airport WiFi")
        // portalOn/portalSSID are set optimistically by startEvilPortal; portalIP only arrives with the
        // asynchronous portal.state event, so wait for it too (this race flaked on macOS CI, passed on Linux).
        await waitUntil(5) { m.portalOn && m.portalSSID == "Free Airport WiFi" && m.portalIP == "172.0.0.1" }
        XCTAssertEqual(m.portalIP, "172.0.0.1")

        // Two victims submit the form → two live portal.cred events.
        await waitUntil(5) { m.portalCreds.count >= 2 }
        XCTAssertEqual(m.portalCreds.first?.fields.first?.0, "email")
        XCTAssertEqual(m.portalCreds.first?.fields.first?.1, "victim@example.com")
        XCTAssertTrue(m.portalCreds.contains { $0.summary.contains("password=p@ssw0rd!") })
    }

    @MainActor
    func testPullCredsFromFile() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.startEvilPortal(ssid: "Guest")
        await waitUntil(5) { m.portalCreds.count >= 2 }
        // The device also wrote the CSV; pulling it reparses every line.
        let ok = await m.pullPortalCreds()
        XCTAssertTrue(ok)
        XCTAssertEqual(m.portalCreds.count, 2)
        XCTAssertEqual(m.portalCreds.first?.ssid, "Guest")
    }

    @MainActor
    func testStopPortal() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.startEvilPortal(ssid: "X")
        await waitUntil(5) { m.portalOn }
        m.stopEvilPortal()
        await waitUntil(5) { !m.portalOn }
        XCTAssertFalse(m.portalOn)
    }
}
