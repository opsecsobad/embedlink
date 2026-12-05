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

    func testParseBruceWigle16() {
        // Bruce's real format: WigleWifi-1.6 with a Frequency column between Channel and RSSI.
        let csv = "WigleWifi-1.6,appRelease=v1.x,model=T-Embed,release=v1.x,device=ESP32,display=SPI,board=ESP32,brand=Bruce\n"
            + "MAC,SSID,AuthMode,FirstSeen,Channel,Frequency,RSSI,CurrentLatitude,CurrentLongitude,AltitudeMeters,AccuracyMeters,RCOIs,MfgrId,Type\n"
            + "AA:BB:CC:00:11:22,\"Home\",[WPA2_PSK],2026-12-04 18:00:00,6,2437,-52,40.712800,-74.006000,10,5,,,WIFI\n"
        let ns = WigleCSV.parse(csv)
        XCTAssertEqual(ns.count, 1)
        // The whole point: lat/lon come from the NAMED columns, not RSSI/Frequency.
        XCTAssertEqual(ns[0].lat ?? 0, 40.7128, accuracy: 1e-6)
        XCTAssertEqual(ns[0].lon ?? 0, -74.006, accuracy: 1e-6)
        XCTAssertEqual(ns[0].rssi, -52)
        XCTAssertEqual(ns[0].channel, 6)
        XCTAssertEqual(ns[0].bucket, "WPA2")
    }

    @MainActor
    func testImportFromDevicePopulatesMap() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(m.wardrive.networks.isEmpty)

        m.importWardriveFromDevice()
        await waitUntil(5) { !m.wardriveImporting && m.wardrive.networks.count >= 4 }
        XCTAssertTrue(m.wardriveLoaded)
        let home = m.wardrive.networks.first { $0.ssid == "HomeWiFi" }
        XCTAssertEqual(home?.bucket, "WPA2")
        // Coordinates must be the real lat/lon, not RSSI/Frequency (the 1.6 column shift bug).
        XCTAssertEqual(home?.lat ?? 0, 37.7749, accuracy: 1e-6)
        XCTAssertEqual(home?.lon ?? 0, -122.4194, accuracy: 1e-6)
        XCTAssertEqual(home?.rssi, -52)
        XCTAssertTrue(m.wardrive.networks.contains { $0.bucket == "WPA3" })
        XCTAssertTrue(m.wardrive.networks.allSatisfy { $0.lat != nil && (($0.lat ?? 0) > 37 && ($0.lat ?? 0) < 38) }) // all near SF, plottable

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
