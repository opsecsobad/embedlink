import Foundation
import XCTest

@testable import EmbedLinkCore

final class CoreAdditionsTests: XCTestCase {
    func tmpDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("el-add-\(UUID().uuidString)")
    }

    func testToneSynthWavHeader() {
        let d = ToneSynth.siren()
        XCTAssertEqual(String(decoding: d.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: d[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: d[36..<40], as: UTF8.self), "data")
        let dataLen = d[40..<44].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        XCTAssertEqual(Int(UInt32(littleEndian: dataLen)), d.count - 44)
        XCTAssertGreaterThan(d.count, 44 + ToneSynth.sampleRate)  // > 1 s
        let silent = ToneSynth.silence(seconds: 0.5)
        XCTAssertEqual(silent.count, 44 + ToneSynth.sampleRate)  // 0.5 s × 2 bytes
        XCTAssertTrue(silent.dropFirst(44).allSatisfy { $0 == 0 })
        XCTAssertFalse(ToneSynth.horn().dropFirst(44).allSatisfy { $0 == 0 })
    }

    func testRescanAdoptsAndDrops() throws {
        let dir = tmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileStore(root: dir)
        try store.save(name: "A.ir", data: Data("Filetype: IR signals file\n".utf8), location: .phone)
        try store.save(name: "B.ir", data: Data("x".utf8), location: .both)
        // Dropped in via the Files app.
        let irDir = dir.appendingPathComponent("ir")
        try Data("Filetype: IR signals file\nname: Power\ntype: parsed\nprotocol: NEC\naddress: 04 00 00 00\ncommand: 08 00 00 00\n".utf8)
            .write(to: irDir.appendingPathComponent("Dropped.ir"))
        try FileManager.default.removeItem(at: irDir.appendingPathComponent("A.ir"))
        try FileManager.default.removeItem(at: irDir.appendingPathComponent("B.ir"))
        XCTAssertTrue(store.rescan())
        XCTAssertNil(store.entry(kind: .ir, name: "A.ir"))
        XCTAssertEqual(store.entry(kind: .ir, name: "B.ir")?.location, .device)
        let d = store.entry(kind: .ir, name: "Dropped.ir")
        XCTAssertEqual(d?.location, .phone)
        XCTAssertEqual(d?.meta.hasPrefix("1 signals"), true)
        XCTAssertFalse(store.rescan())
        // Index survives a reload.
        XCTAssertNotNil(FileStore(root: dir).entry(kind: .ir, name: "Dropped.ir"))
    }

    @MainActor
    func testImportAndAutoConnect() async {
        let dir = tmpDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = UserDefaults(suiteName: "el-add-\(UUID())")!
        defaults.set(true, forKey: "el.simulator")
        let m = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m.timeScale = 0.01
        XCTAssertNil(m.importFile(name: "notes.pdf", data: Data()))
        let e = m.importFile(name: "Fan.ir", data: Data("Filetype: IR signals file\n".utf8))
        XCTAssertEqual(e?.location, .phone)
        let e2 = m.importFile(name: "Fan.ir", data: Data("Filetype: IR signals file\n".utf8))
        XCTAssertEqual(e2?.name, "Fan_2.ir")
        XCTAssertEqual(m.files.filter { $0.kind == .ir }.count, 2)

        m.autoConnectIfNeeded()
        XCTAssertNil(m.link)  // never connected before
        m.connect()
        await waitUntil(5) { m.isConnected }
        XCTAssertTrue(defaults.bool(forKey: "el.auto"))

        let m2 = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults, seedSamples: false)
        m2.timeScale = 0.01
        m.disconnect()
        XCTAssertFalse(defaults.bool(forKey: "el.auto"))
        defaults.set(true, forKey: "el.auto")
        m2.autoConnectIfNeeded()
        await waitUntil(5) { m2.isConnected }
        XCTAssertTrue(m2.isConnected)
        m2.disconnect()
    }
}

final class FirmwareCompatTests: XCTestCase {
    func testRfidIsNFC() {
        XCTAssertEqual(FileKind(fileName: "Card_04A1B2.rfid"), .nfc)
        let f = NFCFile.parse("Filetype: Bruce RFID File\nVersion 1\nDevice type: MIFARE Classic 1K\nUID: 04 A1 B2 C3\nSAK: 08\nATQA: 00 04\n")
        XCTAssertEqual(f.deviceType, "MIFARE Classic 1K")
        XCTAssertEqual(f.uid, "04 A1 B2 C3")
        XCTAssertEqual(f.sak, "08")
    }

    func testRescanAdoptsRfid() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-rfid-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileStore(root: dir)
        let nfcDir = dir.appendingPathComponent("nfc")
        try FileManager.default.createDirectory(at: nfcDir, withIntermediateDirectories: true)
        try Data("Device type: NTAG215\nUID: 04 11 22\n".utf8).write(to: nfcDir.appendingPathComponent("Tag.rfid"))
        store.rescan()
        XCTAssertEqual(store.entry(kind: .nfc, name: "Tag.rfid")?.meta, "NTAG215 · 04 11 22")
    }
}
