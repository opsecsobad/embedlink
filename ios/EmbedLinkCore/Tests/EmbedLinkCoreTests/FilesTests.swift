import Foundation
import XCTest
@testable import EmbedLinkCore

final class DeviceFilesTests: XCTestCase {
    @MainActor
    func makeModel() async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-files-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-files-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        m.connect()
        await waitUntil(5) { m.isConnected }
        return (m, dir)
    }

    @MainActor
    func testBrowseNavigateAndFolders() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.fsBrowse(AppModel.fsRoot)
        await waitUntil(5) { !m.fsLoading && !m.fsEntries.isEmpty }
        // Folders first, then files; BrucePCAP is a folder here.
        XCTAssertTrue(m.fsEntries.contains { $0.name == "BrucePCAP" && $0.isDir })
        XCTAssertTrue(m.fsEntries.first?.isDir == true)
        // Navigate into the handshakes folder.
        m.fsEnter("BrucePCAP")
        await waitUntil(5) { m.fsPath == "/littlefs/BrucePCAP" && !m.fsLoading }
        m.fsEnter("handshakes")
        await waitUntil(5) { m.fsPath == AppModel.handshakeDir && m.fsEntries.contains { $0.name.hasSuffix(".pcap") } }
        m.fsUp()
        await waitUntil(5) { m.fsPath == "/littlefs/BrucePCAP" }
    }

    @MainActor
    func testUploadDownloadEditDelete() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.fsBrowse(AppModel.fsRoot)
        await waitUntil(5) { !m.fsLoading }

        // Upload a text file from the phone.
        m.fsUpload(name: "notes.txt", data: Data("hello device".utf8))
        await waitUntil(5) { m.fsEntries.contains { $0.name == "notes.txt" } }

        // Read it back, edit, save.
        let text = await m.fsReadText("notes.txt")
        XCTAssertEqual(text, "hello device")
        XCTAssertTrue(AppModel.isTextFile("notes.txt"))
        let saved = await m.fsSaveText("notes.txt", "edited!")
        XCTAssertTrue(saved)
        let reread = await m.fsReadText("notes.txt")
        XCTAssertEqual(reread, "edited!")

        // Download to a local URL.
        let url = await m.fsDownload("notes.txt")
        XCTAssertNotNil(url)
        XCTAssertEqual(try? Data(contentsOf: url!), Data("edited!".utf8))

        // Delete it.
        m.fsDelete("notes.txt")
        await waitUntil(5) { !m.fsEntries.contains { $0.name == "notes.txt" } }
    }

    @MainActor
    func testPullLatestHandshake() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = await m.pullLatestHandshake()
        XCTAssertNotNil(url)
        XCTAssertTrue(url!.lastPathComponent.hasSuffix(".pcap"))
        let data = try? Data(contentsOf: url!)
        XCTAssertEqual(data?.prefix(4), Data([0xd4, 0xc3, 0xb2, 0xa1])) // pcap magic
        XCTAssertFalse(AppModel.isTextFile(url!.lastPathComponent)) // .pcap is binary
    }
}
