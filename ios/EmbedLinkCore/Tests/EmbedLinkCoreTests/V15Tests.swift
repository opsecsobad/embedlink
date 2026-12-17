import Foundation
import XCTest

@testable import EmbedLinkCore

final class V15Tests: XCTestCase {
    @MainActor
    func makeModel() async -> (AppModel, NullServices, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("v15-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "v15-\(UUID().uuidString)")!
        defaults.set(true, forKey: "el.simulator")
        let services = NullServices()
        let model = AppModel(services: services, storeRoot: dir, defaults: defaults)
        model.timeScale = 0.01
        model.connect()
        await waitUntil(5) { model.isConnected }
        return (model, services, dir)
    }

    func testThemeWireRoundTrip() {
        let night = DeviceTheme.presets[0]
        XCTAssertEqual(night.wire, "1a1433,2d2459,ffe9c9,ff7a1a,9a90c9")
        XCTAssertEqual(DeviceTheme.parse(night.wire)?.accent, "#ff7a1a")
        XCTAssertNil(DeviceTheme.parse("nope"))
    }

    func testNDEFSizeMatchesFirmwareEncoding() {
        var c = NFCShareCard()
        c.kind = .url
        c.url = "https://github.com"  // header 3 + type 1 + (1 prefix + "github.com")
        XCTAssertEqual(c.ndefBytes, 3 + 1 + 1 + 10)
        c.kind = .text
        c.text = "hi"
        XCTAssertEqual(c.ndefBytes, 3 + 1 + 3 + 2)
        c.kind = .vcard
        c.name = String(repeating: "a", count: 300)
        XCTAssertEqual(c.ndefBytes, 6 + 10 + c.vcard.utf8.count)  // long record: 4-byte length
    }

    func testPluginSourceParsing() {
        XCTAssertEqual(PluginSource.parse("BruceDevices/firmware/sd_files/interpreter"), .bruceOfficial)
        XCTAssertEqual(PluginSource.parse("https://github.com/BruceDevices/firmware/tree/main/sd_files/interpreter"), .bruceOfficial)
        XCTAssertEqual(PluginSource.parse("me/scripts")?.path, "")
        XCTAssertNil(PluginSource.parse("justone"))
        XCTAssertEqual(PluginSource.bruceOfficial.apiURL?.absoluteString,
                       "https://api.github.com/repos/BruceDevices/firmware/contents/sd_files/interpreter")
    }

    func testDropNames() {
        XCTAssertEqual(AppModel.dropName("a/b:c.pdf"), "a_b_c.pdf")
        XCTAssertLessThanOrEqual(AppModel.dropName(String(repeating: "x", count: 100) + ".pdf").utf8.count, 60)
        XCTAssertTrue(AppModel.dropName(String(repeating: "x", count: 100) + ".pdf").hasSuffix(".pdf"))
    }

    @MainActor
    func testPluginStoreInstallAndRun() async throws {
        let (m, services, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let listing = """
        [{"type":"file","name":"Snake_Game.js","path":"sd_files/interpreter/Snake_Game.js","size":120,
          "download_url":"https://raw.githubusercontent.com/x/y/main/Snake_Game.js"},
         {"type":"file","name":"README.md","path":"r","size":1,"download_url":"https://x/README.md"},
         {"type":"dir","name":"sub","path":"s","size":0,"download_url":null}]
        """
        services.fetchResponses[PluginSource.bruceOfficial.apiURL!.absoluteString] = Data(listing.utf8)
        services.fetchResponses["https://raw.githubusercontent.com/x/y/main/Snake_Game.js"] = Data("print('hi')".utf8)
        XCTAssertEqual(m.pluginSources, [.bruceOfficial])
        let list = await m.loadPlugins(from: .bruceOfficial)
        XCTAssertEqual(list.map(\.name), ["Snake_Game.js"])
        XCTAssertEqual(list[0].title, "Snake Game")
        let src = await m.fetchScript(list[0])
        XCTAssertEqual(src, "print('hi')")
        let ok = await m.installScript(name: list[0].name, source: src!)
        XCTAssertTrue(ok)
        XCTAssertEqual(m.installedScripts, ["Snake_Game.js"])
    }

    @MainActor
    func testNFCCardAndUSBDrop() async throws {
        let (m, _, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(m.v15Supported)
        var card = NFCShareCard()
        card.kind = .vcard
        card.name = "Ali"
        card.phone = "+100"
        let err = await m.saveNFCCard(card, background: true)
        XCTAssertNil(err)
        XCTAssertEqual(m.nfcCard.card.name, "Ali")
        XCTAssertTrue(m.nfcCard.background)
        await waitUntil(5) { m.nfcCard.reads == 1 }  // the simulated phone tapped the card

        await m.openDrop()
        XCTAssertTrue(m.usbDrop.on)
        let big = Data(repeating: 7, count: 2_000_000)  // over the 1 MB limit, fine for USB Drop
        let sent = await m.sendToDrop(name: "notes/class.pdf", data: big)
        XCTAssertTrue(sent)
        XCTAssertEqual(m.usbDrop.files.map(\.name), ["notes_class.pdf"])
        XCTAssertEqual(m.usbDrop.files.first?.size, 2_000_000)
        await m.clearDrop()
        XCTAssertTrue(m.usbDrop.files.isEmpty)
    }
}
