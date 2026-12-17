import Foundation
import XCTest

@testable import EmbedLinkCore

final class UpdateTests: XCTestCase {
    func testSHA256Vectors() {
        XCTAssertEqual(SHA256.hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256.hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256.hex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(SHA256.hex(Data(repeating: 0x61, count: 1000)),
                       "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    func testSemVer() {
        XCTAssertEqual(SemVer("v0.14.0"), SemVer("0.14"))
        XCTAssertLessThan(SemVer("0.13.4")!, SemVer("v0.14.0")!)
        XCTAssertLessThan(SemVer("0.9.9")!, SemVer("0.10.0")!)
        XCTAssertNil(SemVer("latest"))
        XCTAssertEqual(SemVer.embedLink(inFirmware: "Bruce 1.9+embedlink 0.13.4"), SemVer("0.13.4"))
        XCTAssertNil(SemVer.embedLink(inFirmware: "Bruce 1.9"))
    }

    static let releasesJSON = """
    [{"tag_name":"v0.14.0","name":"EmbedLink v0.14.0","body":"notes","draft":false,"prerelease":true,
      "html_url":"https://github.com/x/y/releases/tag/v0.14.0",
      "assets":[{"name":"EmbedLink.ipa","browser_download_url":"https://example.com/EmbedLink.ipa","size":10},
                {"name":"Bruce-EmbedLink-lilygo-t-embed-cc1101-app-0x10000.bin","browser_download_url":"https://example.com/fw.bin","size":20},
                {"name":"SHA256SUMS","browser_download_url":"https://example.com/sums","size":30}]},
     {"tag_name":"v0.15.0","name":"too new","draft":true,"assets":[]},
     {"tag_name":"v0.14.1","name":"files not attached yet","draft":false,"assets":[]},
     {"tag_name":"v0.13.4","name":"old","draft":false,"assets":[{"name":"EmbedLink.ipa","browser_download_url":"https://example.com/old.ipa","size":1}]}]
    """

    func testReleaseListAndPlan() throws {
        let list = try GitHubRelease.parseList(Data(Self.releasesJSON.utf8))
        XCTAssertEqual(list.count, 3)  // the draft is skipped
        let newest = try XCTUnwrap(GitHubRelease.newest(list))
        XCTAssertEqual(newest.tag, "v0.14.0")  // v0.14.1 has no files yet
        XCTAssertNotNil(newest.firmware)
        let plan = UpdatePlan(release: newest, firmware: SemVer("0.13.4"), app: SemVer("0.14.0"))
        XCTAssertTrue(plan.firmwareNeeded)
        XCTAssertFalse(plan.appNeeded)
        XCTAssertFalse(UpdatePlan(release: newest, firmware: nil, app: SemVer("0.13.0")).firmwareNeeded)
        XCTAssertEqual(SideStore.installURL(for: newest.ipa!.url)?.absoluteString,
                       "sidestore://install?url=https://example.com/EmbedLink.ipa")
    }

    func testSums() {
        let s = SHA256Sums.parse("""
        41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3  firmware/Bruce-EmbedLink-lilygo-t-embed-cc1101-app-0x10000.bin
        e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 *firmware/otadata-blank-0xE000.bin
        """)
        XCTAssertEqual(s["Bruce-EmbedLink-lilygo-t-embed-cc1101-app-0x10000.bin"], "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
        XCTAssertNotNil(s["otadata-blank-0xE000.bin"])
    }

    @MainActor
    func testSendFirmwareWithALostChunk() async throws {
        let mock = MockPeripheral(timeScale: 0.01)
        let link = DeviceLink(transport: mock)
        link.start()
        await waitUntil { link.isReady }
        _ = try await link.hello()
        var image = Data([0xE9])
        for i in 0..<40_000 { image.append(UInt8(truncatingIfNeeded: i &* 31 &+ 7)) }
        mock.otaDropSeq = 9
        var last = FirmwareSendProgress(sent: 0, total: 0, resends: 0)
        try await link.sendFirmware(image, sha256: SHA256.hex(image), version: "0.14.0") { last = $0 }
        XCTAssertEqual(mock.otaImage, image)
        XCTAssertEqual(last.sent, image.count)
        XCTAssertGreaterThan(last.resends, 0)
    }

    @MainActor
    func testSendFirmwareBadHash() async throws {
        let mock = MockPeripheral(timeScale: 0.01)
        let link = DeviceLink(transport: mock)
        link.start()
        await waitUntil { link.isReady }
        let image = Data(repeating: 0xE9, count: 3000)
        do {
            try await link.sendFirmware(image, sha256: String(repeating: "0", count: 64), version: "x") { _ in }
            XCTFail("should fail")
        } catch LinkError.remote(let code, _) {
            XCTAssertEqual(code, "sha")
        }
        XCTAssertNil(mock.otaImage)
    }

    @MainActor
    func testCheckForUpdatesAndFindMe() async throws {
        let services = NullServices()
        services.fetchResponses[AppModel.releasesURL.absoluteString] = Data(Self.releasesJSON.utf8)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("upd-\(UUID().uuidString)")
        let model = AppModel(services: services, storeRoot: dir, defaults: UserDefaults(suiteName: "upd-\(UUID().uuidString)")!, seedSamples: false)
        model.appVersion = SemVer("0.13.4")
        await model.checkForUpdates()
        guard case .available(let plan) = model.update else { return XCTFail("\(model.update)") }
        XCTAssertTrue(plan.appNeeded)
        XCTAssertFalse(plan.firmwareNeeded)  // not connected: unknown
        await model.runUpdate(plan)
        guard case .installApp(let url, _) = model.update else { return XCTFail("\(model.update)") }
        XCTAssertEqual(url.scheme, "sidestore")
    }
}

final class RFChatTests: XCTestCase {
    @MainActor
    func testChatRoundTripWithTheSimulatedFriend() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rfc-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "rfc-\(UUID().uuidString)")!
        defaults.set(true, forKey: "el.simulator")
        let model = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults)
        model.timeScale = 0.01
        model.connect()
        await waitUntil(5) { model.isConnected }
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(model.rfChatSupported)
        await model.configureRFChat(name: "Ali", key: "correct horse", freq: nil)
        XCTAssertTrue(model.rfChat.keySet)
        let early = await model.sendRFChat("too early")
        XCTAssertFalse(early)  // chat not open yet
        await model.openRFChat()
        XCTAssertTrue(model.rfChat.open)
        let sent = await model.sendRFChat("hi from class")
        XCTAssertTrue(sent)
        await waitUntil(5) { model.rfChat.messages.contains { $0.mine && $0.status == RFChatMessage.Status.delivered } }
        await waitUntil(8) { model.rfChat.messages.contains { !$0.mine && $0.from == "Sam" } }
        XCTAssertEqual(model.rfChat.messages.filter { $0.mine }.count, 1)  // tx event + ok reply didn't double it
    }
}
