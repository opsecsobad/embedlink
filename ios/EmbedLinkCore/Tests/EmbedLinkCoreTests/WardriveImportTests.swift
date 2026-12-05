import Foundation
import XCTest
@testable import EmbedLinkCore

final class WardriveImportTests: XCTestCase {
    @MainActor
    func makeModel() async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-wd-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-wd-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        m.connect()
        await waitUntil(5) { m.isConnected }
        return (m, dir)
    }

    func testParseWigleCSV() {
        let csv = WigleCSV.header()
            + "AA:BB:CC:00:11:22,My Home,[WPA2-PSK-CCMP][ESS],2026-12-04 18:00:00,6,-52,37.7749,-122.4194,10,5,WIFI\n"
            + "AA:BB:CC:00:11:33,\"Cafe, Downtown\",[ESS],2026-12-04 18:01:00,1,-70,37.7752,-122.4189,10,5,WIFI\n"
            + "AA:BB:CC:00:11:44,Legacy,[WEP][ESS],2026-12-04 18:02:00,11,-80,37.7755,-122.4185,10,5,WIFI\n"
        let ns = WigleCSV.parse(csv)
        XCTAssertEqual(ns.count, 3)
        XCTAssertEqual(ns[0].ssid, "My Home")
        XCTAssertEqual(ns[0].bucket, "WPA2")
        XCTAssertEqual(ns[0].lat ?? 0, 37.7749, accuracy: 1e-6)
        XCTAssertEqual(ns[1].ssid, "Cafe, Downtown") // quoted comma survives
        XCTAssertEqual(ns[1].bucket, "OPEN")
        XCTAssertEqual(ns[2].bucket, "WEP")
    }

    @MainActor
    func testImportFromDevicePopulatesMap() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(m.wardrive.networks.isEmpty)

        m.importWardriveFromDevice()
        await waitUntil(5) { !m.wardriveImporting && m.wardrive.networks.count >= 4 }
        XCTAssertTrue(m.wardriveLoaded)
        XCTAssertTrue(m.wardrive.networks.contains { $0.ssid == "HomeWiFi" && $0.bucket == "WPA2" })
        XCTAssertTrue(m.wardrive.networks.contains { $0.bucket == "WPA3" })
        XCTAssertTrue(m.wardrive.networks.allSatisfy { $0.lat != nil }) // all plottable

        // Bounds cover the seeded points, for fitting the camera.
        let b = m.wardrive.bounds
        XCTAssertNotNil(b)
        XCTAssertLessThan(b!.minLat, b!.maxLat)

        // Re-import is idempotent (dedup by BSSID, no duplicate pins).
        let before = m.wardrive.networks.count
        m.importWardriveFromDevice()
        await waitUntil(5) { !m.wardriveImporting }
        XCTAssertEqual(m.wardrive.networks.count, before)
    }
}
