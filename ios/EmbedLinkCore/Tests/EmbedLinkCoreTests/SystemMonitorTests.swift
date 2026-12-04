import Foundation
import XCTest

@testable import EmbedLinkCore

/// System monitor (task manager): `sys` parsing, the meminfo fallback for older firmware, and the polling loop.
final class SystemMonitorTests: XCTestCase {
    /// Exactly the shape firmware el_sys.cpp produces.
    let deviceLine = #"{"t":"ok","id":7,"up":3725,"screen":"IR Read","batt":81,"cpu":{"mhz":240,"load":[12.5,-1],"temp":41.2},"ram":{"int":[74512,358000],"intMin":40200,"intBlk":45056,"dma":45056,"ps":[8120000,8386000],"blePs":21480},"fs":{"littlefs":[120000,11141120],"sd":null},"link":{"state":"encrypted","rssi":-58,"mtu":247,"enc":true,"secs":120,"tx":9000,"rx":3000,"txMsgs":80,"rxMsgs":40,"txFail":0},"tasks":[{"n":"IDLE1","c":1,"p":0,"s":"R","st":1380,"cpu":87.5},{"n":"loopTask","c":1,"p":1,"s":"B","st":2380,"cpu":9.1},{"n":"sys_evt","c":-1,"p":20,"s":"B","st":760,"cpu":-1}],"svc":[{"n":"Phone link","on":true,"d":"encrypted"},{"n":"Wi-Fi","on":false}]}"#

    func testParsesDeviceSysReply() throws {
        let s = SystemSnapshot(sysReply: try Message.parse(line: deviceLine))
        XCTAssertFalse(s.legacy)
        XCTAssertEqual(s.uptime, 3725)
        XCTAssertEqual(s.screen, "IR Read")
        XCTAssertEqual(s.battery, 81)
        XCTAssertEqual(s.cpuMHz, 240)
        XCTAssertEqual(s.coreLoad.count, 2)
        XCTAssertEqual(s.coreLoad[0], 12.5)
        XCTAssertNil(s.coreLoad[1], "-1 means not known yet")
        XCTAssertEqual(s.cpuLoad, 12.5)
        XCTAssertEqual(s.temperature, 41.2)
        XCTAssertEqual(s.internalFree, 74512)
        XCTAssertEqual(s.internalTotal, 358000)
        XCTAssertEqual(s.internalLargestBlock, 45056)
        XCTAssertEqual(s.psramTotal, 8386000)
        XCTAssertEqual(s.blePsram, 21480)
        XCTAssertEqual(s.littlefsUsed, 120000)
        XCTAssertNil(s.sdTotal)
        XCTAssertEqual(s.link.state, "encrypted")
        XCTAssertEqual(s.link.rssi, -58)
        XCTAssertEqual(s.link.mtu, 247)
        XCTAssertEqual(s.tasks.count, 3)
        XCTAssertNil(s.tasks[2].core, "-1 = either core")
        XCTAssertNil(s.tasks[2].cpu)
        XCTAssertEqual(s.tasks[1].role, "Bruce UI + menus")
        XCTAssertEqual(s.tasks[0].role, "Idle (free CPU)")
        XCTAssertEqual(s.services.map(\.name), ["Phone link", "Wi-Fi"])
        XCTAssertEqual(s.services[0].detail, "encrypted")
        XCTAssertEqual(s.memoryPressure, .ok)
        XCTAssertEqual(s.internalUsedFraction!, 1 - 74512.0 / 358000, accuracy: 1e-9)
    }

    func testLinkLayerFields() throws {
        let line = #"{"t":"ok","id":5,"up":1,"link":{"state":"encrypted","mtu":247,"itvl":15,"lat":0,"to":4000,"phy":[2,2],"dl":[251,251]}}"#
        let s = SystemSnapshot(sysReply: try Message.parse(line: line))
        XCTAssertEqual(s.link.intervalMs, 15)
        XCTAssertEqual(s.link.supervisionMs, 4000)
        XCTAssertEqual(s.link.phyTx, 2)
        XCTAssertEqual(s.link.dataLengthRx, 251)
        XCTAssertEqual(s.link.radioSummary, "15 ms · 2M PHY · DLE 251 B")
        let slow = #"{"t":"ok","id":6,"link":{"state":"encrypted","itvl":11.25,"phy":[1,1],"dl":[27,27]}}"#
        XCTAssertEqual(SystemSnapshot(sysReply: try Message.parse(line: slow)).link.radioSummary, "11.25 ms · 1M PHY · no DLE")
        let old = #"{"t":"ok","id":7,"link":{"state":"encrypted","mtu":185}}"#
        XCTAssertNil(SystemSnapshot(sysReply: try Message.parse(line: old)).link.radioSummary, "v0.3.0-era dev firmware")
    }

    func testSortAndPressure() throws {
        var s = SystemSnapshot(sysReply: try Message.parse(line: deviceLine))
        XCTAssertEqual(s.sortedTasks(.cpu).map(\.name), ["IDLE1", "loopTask", "sys_evt"])
        XCTAssertEqual(s.sortedTasks(.stack).first?.name, "sys_evt")
        XCTAssertEqual(s.sortedTasks(.name).map(\.name), ["IDLE1", "loopTask", "sys_evt"])
        XCTAssertEqual(s.sortedTasks(.core).last?.name, "sys_evt")
        s.internalFree = 6000
        XCTAssertEqual(s.memoryPressure, .critical)
        s.internalFree = 30000
        XCTAssertEqual(s.memoryPressure, .high)
        s.internalLargestBlock = 260  // the wardriving starvation seen on v0.3.0
        XCTAssertEqual(s.memoryPressure, .critical)
    }

    func testLegacyMeminfo() {
        let text = "internal free 56320, largest DMA block 29696, min ever 3120, psram free 8380000\nstack headroom: loopTask=2100 embedlink=3300 nimble_host=2600\n"
        let info = DeviceInfo(littlefsUsed: 10, littlefsTotal: 100)
        let s = SystemSnapshot.legacy(meminfo: text, info: info, battery: 50, screen: "Main Menu", heap: 99)
        XCTAssertTrue(s.legacy)
        XCTAssertEqual(s.internalFree, 56320)
        XCTAssertEqual(s.dmaLargestBlock, 29696)
        XCTAssertEqual(s.internalMinFree, 3120)
        XCTAssertEqual(s.psramFree, 8380000)
        XCTAssertEqual(s.tasks.map(\.name), ["loopTask", "embedlink", "nimble_host"])
        XCTAssertEqual(s.tasks[0].stackFree, 2100)
        XCTAssertEqual(s.littlefsFraction, 0.1)
        // nothing parsable: the status heap still shows
        XCTAssertEqual(SystemSnapshot.legacy(meminfo: "Command not found", info: nil, battery: nil, screen: nil, heap: 99).internalFree, 99)
    }

    func testFormatting() {
        XCTAssertEqual(SysFormat.bytes(512), "512 B")
        XCTAssertEqual(SysFormat.bytes(1536), "1.5 KB")
        XCTAssertEqual(SysFormat.bytes(8_388_608), "8.0 MB")
        XCTAssertEqual(SysFormat.bytes(nil), "–")
        XCTAssertEqual(SysFormat.uptime(59), "59s")
        XCTAssertEqual(SysFormat.uptime(3725), "1h 02m")
        XCTAssertEqual(SysFormat.uptime(90061), "1d 01h")
        XCTAssertEqual(SysFormat.percent(4.25), "4.2%")
        XCTAssertEqual(SysFormat.percent(55.4), "55%")
    }

    @MainActor
    func makeModel() async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-test-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-test-\(UUID().uuidString)")!
        defaults.set(true, forKey: "el.simulator")
        let model = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults)
        model.timeScale = 0.01
        model.connect()
        await waitUntil(5) { model.isConnected }
        return (model, dir)
    }

    @MainActor
    func testPollingAgainstSimulatedDevice() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.startSystemMonitor()
        XCTAssertTrue(m.systemMonitorRunning)
        await waitUntil(5) { m.sysHistory.count >= 3 }
        m.stopSystemMonitor()
        XCTAssertFalse(m.systemMonitorRunning)
        let s = m.sysSnapshot
        XCTAssertNotNil(s)
        XCTAssertFalse(m.sysLegacy)
        XCTAssertFalse(s?.tasks.isEmpty ?? true)
        XCTAssertNotNil(s?.cpuLoad)
        XCTAssertEqual(s?.services.first?.name, "Phone link")
        XCTAssertNil(m.sysError)
        XCTAssertFalse(m.linkLog.contains { $0.text.contains("\"sys\"") || $0.text.contains("\"tasks\"") },
                       "1 Hz polling must not flood the link log")
    }

    @MainActor
    func testFallsBackOnOldFirmware() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.mock?.legacyFirmware = true
        m.startSystemMonitor()
        await waitUntil(5) { m.sysSnapshot?.legacy == true }
        m.stopSystemMonitor()
        XCTAssertTrue(m.sysLegacy)
        XCTAssertNotNil(m.sysSnapshot?.internalFree)
        XCTAssertEqual(m.sysSnapshot?.tasks.first?.name, "loopTask")
    }

    @MainActor
    func testTopInTerminal() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.runTerminal("top")
        await waitUntil(5) { m.termLines.contains { $0.text.contains("TASK") } }
        XCTAssertTrue(m.termLines.contains { $0.text.contains("loopTask") })
    }

    @MainActor
    func testNotConnected() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-test-\(UUID().uuidString)")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: UserDefaults(suiteName: "el-\(UUID())")!)
        await m.pollSystem()
        XCTAssertEqual(m.sysError, "T-Embed not connected")
        XCTAssertNil(m.sysSnapshot)
    }
}
