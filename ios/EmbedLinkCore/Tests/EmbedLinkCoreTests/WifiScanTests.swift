import Foundation
import XCTest
@testable import EmbedLinkCore

final class WifiScanTests: XCTestCase {
    @MainActor
    func makeModel() async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-ws-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-ws-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        m.connect()
        await waitUntil(5) { m.isConnected }
        return (m, dir)
    }

    @MainActor
    func testWifiScanListsNetworks() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(m.deviceInfo?.has("wifiscan"), true)

        m.wifiScan()
        await waitUntil(5) { !m.wifiScanning && m.wifiScanResults.count >= 5 }
        // Sorted strongest first.
        XCTAssertEqual(m.wifiScanResults.first?.ssid, "HomeWiFi")
        XCTAssertEqual(m.wifiScanResults.first?.rssi, -48)
        XCTAssertTrue(m.wifiScanResults.first?.locked == true)
        XCTAssertTrue(m.wifiScanResults.contains { $0.ssid == "xfinitywifi" && !$0.locked })
        XCTAssertTrue(m.wifiScanResults.contains { $0.security == "WPA3" })
    }
}
