import Foundation
import XCTest

@testable import EmbedLinkCore

/// Polls `cond` on the main actor until true or timeout.
@MainActor
func waitUntil(_ timeout: TimeInterval = 3, file: StaticString = #filePath, line: UInt = #line, _ cond: @MainActor () -> Bool) async {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if cond() { return }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    XCTFail("timed out waiting", file: file, line: line)
}

@MainActor
final class StubPhoneServer: PhoneFileServer {
    var files: [String: Data] = ["iphone:/ir/TV.ir": Data(IRDatabase.entries[0].file.serialized().utf8)]
    func list(path: String) -> [RemoteFileInfo]? {
        if path == "iphone:/" { return [RemoteFileInfo(name: "ir", size: 0, isDir: true)] }
        if path == "iphone:/ir" { return files.keys.map { RemoteFileInfo(name: String($0.split(separator: "/").last!), size: files[$0]!.count, isDir: false) } }
        return nil
    }
    func read(path: String) -> Data? { files[path] }
    func write(path: String, data: Data) -> Bool { files[path] = data; return true }
    func remove(path: String) -> Bool { files.removeValue(forKey: path) != nil }
    func irSignal(file: String, button: String) -> IRSignal? {
        guard let d = files["iphone:/ir/\(file)"] else { return nil }
        return IRFile.parse(String(decoding: d, as: UTF8.self)).signal(named: button)
    }
}

final class LinkIntegrationTests: XCTestCase {
    @MainActor
    func makeLink() async -> (DeviceLink, MockPeripheral, StubPhoneServer) {
        let mock = MockPeripheral(timeScale: 0.01)
        let link = DeviceLink(transport: mock)
        let server = StubPhoneServer()
        link.phoneFiles = server
        link.start()
        await waitUntil { link.isReady }
        return (link, mock, server)
    }

    @MainActor
    func testHelloAndConfig() async throws {
        let (link, mock, _) = await makeLink()
        let info = try await link.hello()
        XCTAssertEqual(info.board, "T-Embed CC1101")
        XCTAssertTrue(info.has("sh"))
        try await link.request(Outgoing.cfgSet(id: link.makeID(), key: "storage.default", value: "phone"))
        XCTAssertEqual(mock.cfg["storage.default"], "phone")
        let r = try await link.request(Outgoing.cfgGet(id: link.makeID()))
        XCTAssertEqual(r["cfg"]?["storage.default"], "phone")
    }

    @MainActor
    func testErrorsAndUnknownType() async throws {
        let (link, _, _) = await makeLink()
        do {
            try await link.request(Message("nope.never", id: link.makeID()))
            XCTFail("expected err")
        } catch LinkError.remote(let code, _) {
            XCTAssertEqual(code, "unknown_type")
        }
        do {
            try await link.request(Outgoing.subTx(id: link.makeID(), path: "/littlefs/sub/missing.sub"))
            XCTFail("expected err")
        } catch LinkError.remote(let code, _) {
            XCTAssertEqual(code, "no_file")
        }
    }

    @MainActor
    func testShellStreams() async throws {
        let (link, _, _) = await makeLink()
        var out = ""
        let code = try await link.shell("ls") { out += $0 }
        XCTAssertEqual(code, 0)
        XCTAssertTrue(out.contains("/littlefs (T-Embed)"))
        XCTAssertTrue(out.contains("LG_TV.ir"))
        var bad = ""
        let code2 = try await link.shell("frobnicate") { bad += $0 }
        XCTAssertEqual(code2, 127)
        XCTAssertTrue(bad.contains("command not found"))
    }

    @MainActor
    func testFileRoundTripLargerThanOneChunk() async throws {
        let (link, mock, _) = await makeLink()
        let data = Data((0..<5000).map { UInt8($0 % 251) })
        try await link.putFile(path: "/littlefs/sub/Big.sub", data: data)
        XCTAssertEqual(mock.files["/littlefs/sub/Big.sub"], data)
        let back = try await link.getFile(path: "/littlefs/sub/Big.sub")
        XCTAssertEqual(back, data)
        let list = try await link.list(path: "/littlefs/sub")
        XCTAssertTrue(list.contains { $0.name == "Big.sub" && $0.size == 5000 })
        try await link.remove(path: "/littlefs/sub/Big.sub")
        XCTAssertNil(mock.files["/littlefs/sub/Big.sub"])
        do {
            _ = try await link.getFile(path: "/littlefs/sub/Big.sub")
            XCTFail()
        } catch LinkError.remote(let code, _) { XCTAssertEqual(code, "no_file") }
    }

    @MainActor
    func testTooBigRejectedLocally() async throws {
        let (link, _, _) = await makeLink()
        do {
            try await link.putFile(path: "/littlefs/x", data: Data(count: EmbedLinkProtocol.maxFileBytes + 1))
            XCTFail()
        } catch LinkError.tooBig {}
    }

    @MainActor
    func testScanStreamsAdvEvents() async throws {
        let (link, mock, _) = await makeLink()
        var advs: [String] = []
        link.onEvent = { if case .adv(_, let n, _) = $0 { advs.append(n) } }
        try await link.request(Outgoing.btScan(id: link.makeID()), timeout: 5)
        XCTAssertEqual(advs.count, mock.pool.count)
        var rssis = 0
        link.onEvent = { if case .rssi = $0 { rssis += 1 } }
        try await link.request(Outgoing.btTrack(id: link.makeID(), mac: mock.pool[0].mac))
        await waitUntil { rssis >= 3 }
        link.send(Outgoing.btTrackStop())
    }

    @MainActor
    func testCaptureWithRequest() async throws {
        let (link, _, _) = await makeLink()
        var caps: [Capture] = []
        link.onEvent = { if case .capture(let c) = $0 { caps.append(c) } }
        let r = try await link.request(Outgoing.subRx(id: link.makeID(), freqMHz: 868.35), terminal: ["ok", "cap"], timeout: 5)
        XCTAssertEqual(r.type, "cap")
        XCTAssertEqual(caps.count, 1)
        XCTAssertTrue(caps[0].meta.hasPrefix("868.35MHz"))
        XCTAssertNil(caps[0].save)
    }

    @MainActor
    func testDeviceBrowsesAndFetchesFromPhone() async throws {
        let (link, mock, server) = await makeLink()
        defer { withExtendedLifetime(link) {} }  // the link must stay alive to answer the device
        var listing: [RemoteFileInfo]?
        mock.simulateBrowsePhone(path: "iphone:/ir") { listing = $0 }
        await waitUntil { listing != nil }
        XCTAssertEqual(listing?.first?.name, "TV.ir")

        var irResult: String?
        mock.simulateIRFromPhone(file: "TV.ir", button: "Power") { irResult = $0 }
        await waitUntil { irResult != nil }
        XCTAssertEqual(irResult, "IR TX ▸ Power (NEC 0x04 0x08)")

        var fetched: Data?
        var done = false
        mock.simulateFetchFromPhone(path: "iphone:/ir/TV.ir") { fetched = $0; done = true }
        await waitUntil { done }
        XCTAssertEqual(fetched, server.files["iphone:/ir/TV.ir"])

        var saved: Bool?
        let payload = Data(repeating: 0x55, count: 700)
        mock.simulateSaveToPhone(path: "iphone:/sub/Cap.sub", data: payload) { saved = $0 }
        await waitUntil { saved != nil }
        XCTAssertEqual(saved, true)
        XCTAssertEqual(server.files["iphone:/sub/Cap.sub"], payload)
    }

    @MainActor
    func testDisconnectFailsPending() async throws {
        let (link, mock, _) = await makeLink()
        mock.timeScale = 1  // make the reply slow
        let t = Task { @MainActor in try await link.request(Outgoing.nfcWriteURI(id: link.makeID(), uri: "https://x"), timeout: 10) }
        try await Task.sleep(nanoseconds: 50_000_000)
        mock.stop()
        do {
            _ = try await t.value
            XCTFail()
        } catch LinkError.notConnected {}
    }

    @MainActor
    func testTimeout() async throws {
        let (link, mock, _) = await makeLink()
        mock.timeScale = 1
        do {
            try await link.request(Outgoing.nfcWriteURI(id: link.makeID(), uri: "https://x"), timeout: 0.2)
            XCTFail()
        } catch LinkError.timeout {}
    }
}
