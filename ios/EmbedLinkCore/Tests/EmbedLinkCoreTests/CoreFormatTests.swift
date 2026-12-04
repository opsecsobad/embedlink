import Foundation
import XCTest

@testable import EmbedLinkCore

final class JSONTests: XCTestCase {
    func testRoundTripAndKeyOrder() throws {
        let m = Message("hello", id: 1, ["app": "EmbedLink", "ver": "0.1.0", "proto": 1])
        XCTAssertEqual(m.json, #"{"t":"hello","id":1,"app":"EmbedLink","proto":1,"ver":"0.1.0"}"#)
        let back = try Message.parse(line: m.json)
        XCTAssertEqual(back, m)
    }

    func testNumbers() throws {
        let v = try JSONValue.parse(#"{"a":433.92,"b":-61,"c":1e3,"d":0.33,"e":4.0}"#)
        XCTAssertEqual(v["a"], .double(433.92))
        XCTAssertEqual(v["b"], .int(-61))
        XCTAssertEqual(v["c"]?.intValue, 1000)
        XCTAssertEqual(v["e"]?.intValue, 4)
        XCTAssertEqual(JSONValue.double(433.92).serialized(), "433.92")
        XCTAssertEqual(JSONValue.double(0.33).serialized(), "0.33")
        XCTAssertEqual(JSONValue.double(52.0).serialized(), "52")
    }

    func testStringsAndEscapes() throws {
        let s = "line1\nquote\" back\\ tab\t ctrl\u{01} emoji 🎧 ü"
        let enc = JSONValue.string(s).serialized()
        XCTAssertFalse(enc.contains("\n"))
        XCTAssertEqual(try JSONValue.parse(enc), .string(s))
        XCTAssertEqual(try JSONValue.parse(#""🎧 ü \/""#), .string("🎧 ü /"))
    }

    func testNestedAndLiterals() throws {
        let v = try JSONValue.parse(#" {"fs":{"littlefs":[1024,4096],"sd":null},"caps":["ir","sub"],"ok":true,"no":false} "#)
        XCTAssertEqual(v["fs"]?["littlefs"]?.arrayValue?.count, 2)
        XCTAssertEqual(v["fs"]?["sd"], .null)
        XCTAssertEqual(v["ok"], .bool(true))
        XCTAssertEqual(v["no"], .bool(false))
    }

    func testErrors() {
        for bad in ["", "{", #"{"a":}"#, "[1,]", #"{"a":1}x"#, "01x", #""unterminated"#, "{'a':1}", "nul"] {
            XCTAssertThrowsError(try JSONValue.parse(bad), bad)
        }
        XCTAssertThrowsError(try Message.parse(line: "[1,2]"))
        XCTAssertThrowsError(try Message.parse(line: #"{"id":1}"#))  // no "t"
    }
}

final class FramingTests: XCTestCase {
    func testFragmentedLines() {
        var f = LineFramer()
        XCTAssertEqual(f.feed(Data(#"{"t":"ok","#.utf8)), [])
        XCTAssertEqual(f.feed(Data(#""id":1}"#.utf8)), [])
        XCTAssertEqual(f.feed(Data("\n{\"t\":\"status\"}\r\n{\"t\"".utf8)), [.line(#"{"t":"ok","id":1}"#), .line(#"{"t":"status"}"#)])
        XCTAssertEqual(f.pendingByteCount, 4)
        XCTAssertEqual(f.feed(Data(":\"x\"}\n\n".utf8)), [.line(#"{"t":"x"}"#)])
    }

    func testUTF8SplitAcrossFragments() {
        var f = LineFramer()
        let bytes = Array("{\"t\":\"adv\",\"name\":\"🎧\"}\n".utf8)
        var out: [LineFramer.Output] = []
        for b in bytes { out += f.feed(Data([b])) }
        XCTAssertEqual(out, [.line("{\"t\":\"adv\",\"name\":\"🎧\"}")])
    }

    func testOverflowDropsLine() {
        var f = LineFramer(maxLineBytes: 10)
        let out = f.feed(Data("0123456789ABCDEF\nshort\n".utf8))
        XCTAssertEqual(out.count, 2)
        if case .overflow = out[0] {} else { XCTFail("expected overflow") }
        XCTAssertEqual(out[1], .line("short"))
    }

    func testChunks() {
        let d = Data(repeating: 0x41, count: 600)
        let c = LineFramer.chunks(d, maxWrite: 244)
        XCTAssertEqual(c.map(\.count), [244, 244, 112])
        XCTAssertEqual(c.reduce(Data(), +), d)
        XCTAssertEqual(LineFramer.chunks(Data([1, 2]), maxWrite: 244).count, 1)
    }

    func testCRC32() {
        XCTAssertEqual(CRC32.hex(Data("123456789".utf8)), "cbf43926")
        XCTAssertEqual(CRC32.hex(Data()), "00000000")
        XCTAssertEqual(CRC32.parse("0xCBF43926"), 0xCBF4_3926)
        XCTAssertEqual(CRC32.parse(.int(3_421_780_262)), 0xCBF4_3926)
    }
}

final class FlipperTests: XCTestCase {
    let sample = """
        Filetype: IR signals file
        Version: 1
        #
        name: Power
        type: parsed
        protocol: NEC
        address: 04 00 00 00
        command: 08 00 00 00
        #
        name: Vol_up
        type: parsed
        protocol: NECext
        address: EE 87 00 00
        command: 5D A0 00 00
        #
        name: Temp+
        type: raw
        frequency: 38000
        duty_cycle: 0.330000
        data: 3502 1750 436 1300
        data: 436 436
        """

    func testParseIR() {
        let f = IRFile.parse(sample)
        XCTAssertEqual(f.signals.count, 3)
        XCTAssertEqual(f.signals[0].payload, .parsed(protocol: "NEC", address: 0x04, command: 0x08))
        XCTAssertEqual(f.signals[1].payload, .parsed(protocol: "NECext", address: 0x87EE, command: 0xA05D))
        XCTAssertEqual(f.signals[2].payload, .raw(frequency: 38000, dutyCycle: 0.33, data: [3502, 1750, 436, 1300, 436, 436]))
        XCTAssertEqual(f.signals[0].summary, "NEC a=0x04 c=0x08")
        XCTAssertEqual(f.protocolSummary, "mixed")
        XCTAssertEqual(f.signal(named: "power")?.name, "Power")
    }

    func testIRRoundTrip() {
        let f = IRFile.parse(sample)
        XCTAssertEqual(IRFile.parse(f.serialized()), f)
    }

    func testIRTxMessage() {
        let sig = IRSignal(name: "Power", payload: .parsed(protocol: "NEC", address: 0x04, command: 0x08))
        XCTAssertEqual(Outgoing.irTx(id: 7, signal: sig).json, #"{"t":"ir.tx","id":7,"addr":"0x04","cmd":"0x08","proto":"NEC","rep":1}"#)
        let raw = IRSignal(name: "x", payload: .raw(frequency: 38000, dutyCycle: 0.33, data: [9000, 4500, 560]))
        XCTAssertEqual(Outgoing.irTx(id: 8, signal: raw).json, #"{"t":"ir.tx","id":8,"duty":0.33,"freq":38000,"raw":[9000,4500,560]}"#)
    }

    func testBrokenIRIsTolerated() {
        let f = IRFile.parse("Filetype: IR signals file\n#\nname: A\ntype: parsed\nprotocol: NEC\n#\nname: B\ntype: raw\ndata: 1 2 3\n")
        XCTAssertEqual(f.signals.map(\.name), ["B"])
        XCTAssertEqual(f.warnings.count, 1)
    }

    func testSubGhz() {
        let key = SubGhzFile.keyFile(frequencyHz: 433_920_000, protocolName: "Princeton", bits: 24, key: 0x5A3C71)
        XCTAssertTrue(key.contains("Key: 00 00 00 00 00 5A 3C 71"))
        let p = SubGhzFile.parse(key)
        XCTAssertEqual(p.summary, "433.92MHz · Princeton 24bit")
        let raw = SubGhzFile.parse(SubGhzFile.rawFile(frequencyHz: 868_350_000, samples: Array(repeating: 300, count: 700)))
        XCTAssertEqual(raw.summary, "868.35MHz · RAW 700 samples")
    }

    func testNFC() {
        let t = NFCFile.file(deviceType: "NTAG215", uid: "04:A2:11:22:33:44:55", atqa: "00 44", sak: "00")
        let f = NFCFile.parse(t)
        XCTAssertEqual(f.deviceType, "NTAG215")
        XCTAssertEqual(f.uid, "04 A2 11 22 33 44 55")
        XCTAssertEqual(f.summary, "NTAG215 · 04 A2 11 22 33 44 55")
    }

    func testRemoteClassification() {
        func kind(_ e: String) -> RemoteKind { IRDatabase.entries.first { $0.title == e }!.file.signals.isEmpty ? .generic : RemoteLayout.classify(signals: IRDatabase.entries.first { $0.title == e }!.file.signals, fileName: "x.ir") }
        XCTAssertEqual(kind("LG TV"), .tv)
        XCTAssertEqual(kind("Generic LED Strip 44-key"), .led)
        XCTAssertEqual(kind("Demo AC (RAW)"), .ac)
        XCTAssertEqual(kind("Epson Projector"), .generic)
        XCTAssertEqual(RemoteLayout.classify(signals: [IRSignal(name: "Power", payload: .parsed(protocol: "NEC", address: 0, command: 0))], fileName: "Daikin_AC.ir"), .ac)
    }

    func testButtonRolesAndLayout() {
        XCTAssertEqual(ButtonRole.of("Vol_up"), .volUp)
        XCTAssertEqual(ButtonRole.of("VOL-"), .volDown)
        XCTAssertEqual(ButtonRole.of("Ch_prev"), .chDown)
        XCTAssertEqual(ButtonRole.of("Temp-"), .tempDown)
        XCTAssertEqual(ButtonRole.of("Netflix"), nil)
        let lg = IRDatabase.entries[0]
        let layout = RemoteLayout(file: lg.file, fileName: lg.fileName)
        XCTAssertEqual(layout.tvExtras.map(\.name), ["Netflix"])
        XCTAssertEqual(layout.signal(.ok)?.name, "OK")
        let strip = RemoteLayout(file: IRDatabase.entries[5].file, fileName: "LED_Strip.ir")
        XCTAssertEqual(strip.ledColorSignals.count, 8)
        XCTAssertEqual(strip.ledOtherSignals.map(\.name), ["Bright+", "Bright-", "Flash", "Fade"])
        var ac = ACState()
        ac.apply(.tempUp)
        ac.apply(.tempUp)
        XCTAssertEqual(ac.temp, 24)
        for _ in 0..<20 { ac.apply(.tempDown) }
        XCTAssertEqual(ac.temp, 16)
    }

    func testIRDatabaseSearch() {
        XCTAssertEqual(IRDatabase.search("").count, 0)
        XCTAssertEqual(IRDatabase.search("sony").map(\.title), ["Sony Bravia TV"])
        XCTAssertTrue(IRDatabase.search("led").count >= 2)
        XCTAssertEqual(IRDatabase.search("ac").first?.kind, .ac)
        XCTAssertLessThanOrEqual(IRDatabase.search("e").count, 6)
    }
}

final class ProtocolModelTests: XCTestCase {
    func testOutgoingMatchesSpecExamples() {
        XCTAssertEqual(Outgoing.hello(id: 1).json, #"{"t":"hello","id":1,"app":"EmbedLink","proto":1,"ver":""# + EmbedLinkProtocol.appVersion + #""}"#)
        XCTAssertEqual(Outgoing.timeSync(date: Date(timeIntervalSince1970: 1_764_800_000), timeZone: TimeZone(identifier: "Europe/Amsterdam")!).json,
                       #"{"t":"time.sync","epoch":1764800000,"tz":"Europe/Amsterdam"}"#)
        XCTAssertEqual(Outgoing.cfgSet(id: 3, key: "storage.default", value: "phone").json, #"{"t":"cfg.set","id":3,"key":"storage.default","val":"phone"}"#)
        XCTAssertEqual(Outgoing.cfgSet(id: 4, key: "leash", value: ["on": true, "m": 8]).json, #"{"t":"cfg.set","id":4,"key":"leash","val":{"m":8,"on":true}}"#)
        XCTAssertEqual(Outgoing.subRx(id: 5, freqMHz: 433.92).json, #"{"t":"sub.rx","id":5,"freq":433.92,"preset":"AM650","raw":false}"#)
        XCTAssertEqual(Outgoing.subTx(id: 6, path: "/littlefs/sub/Garage.sub").json, #"{"t":"sub.tx","id":6,"path":"/littlefs/sub/Garage.sub","rep":3}"#)
        XCTAssertEqual(Outgoing.nfcWriteURI(id: 9, uri: "https://x.y").json, #"{"t":"nfc.write","id":9,"ndef":{"uri":"https://x.y"}}"#)
        XCTAssertEqual(Outgoing.btScan(id: 2).json, #"{"t":"bt.scan","id":2,"dur":4}"#)
        XCTAssertEqual(Outgoing.btTrackStop().json, #"{"t":"bt.track.stop"}"#)
        XCTAssertEqual(Outgoing.alarm(on: false).json, #"{"t":"alarm","on":false}"#)
        XCTAssertEqual(Outgoing.fsPut(id: 10, path: "/littlefs/ir/X.ir", size: 2048, crc: "cbf43926").json,
                       #"{"t":"fs.put","id":10,"crc32":"cbf43926","path":"/littlefs/ir/X.ir","size":2048}"#)
        let gps = Outgoing.gps(GPSFix(lat: 52.37, lon: 4.89, alt: 4, acc: 4.0, speed: 1.2, timestamp: Date(timeIntervalSince1970: 1_764_800_000)))
        XCTAssertEqual(gps.json, #"{"t":"gps","acc":4,"alt":4,"lat":52.37,"lon":4.89,"spd":1.2,"ts":1764800000}"#)
        let viz = Outgoing.vizFrame(levels: [0, 255, 128, 1, 2, 3, 4, 5], beat: true)
        XCTAssertEqual(Data(base64Encoded: viz.string("b")!), Data([0, 255, 128, 1, 2, 3, 4, 5]))
        XCTAssertEqual(Outgoing.fsChunk(id: 1, seq: 0, bytes: Data(repeating: 7, count: 180)).json.utf8.count < 300, true)
    }

    func testHelloReply() throws {
        let m = try Message.parse(line: #"{"t":"ok","id":1,"fw":"Bruce 1.9+embedlink 0.1","board":"T-Embed CC1101","proto":1,"caps":["ir","sub","nfc","bt","gps","fs","sh","viz","hid","ancs"],"fs":{"littlefs":[1200000,4194304],"sd":null}}"#)
        let i = DeviceInfo(helloReply: m)
        XCTAssertEqual(i.board, "T-Embed CC1101")
        XCTAssertEqual(i.littlefsUsed, 1_200_000)
        XCTAssertEqual(i.littlefsTotal, 4_194_304)
        XCTAssertFalse(i.hasSD)
        XCTAssertTrue(i.has("ancs"))
    }

    func testEvents() throws {
        func ev(_ s: String) throws -> DeviceEvent { DeviceEvent.from(try Message.parse(line: s)) }
        XCTAssertEqual(try ev(#"{"t":"status","batt":87,"heap":182000,"screen":"IR Read"}"#), .status(battery: 87, heap: 182000, screen: "IR Read"))
        XCTAssertEqual(try ev(#"{"t":"adv","mac":"AA","name":"AirPods Pro","rssi":-61}"#), .adv(mac: "AA", name: "AirPods Pro", rssi: -61))
        XCTAssertEqual(try ev(#"{"t":"alarm","on":true,"sound":"horn"}"#), .alarm(on: true, sound: .horn))
        XCTAssertEqual(try ev(#"{"t":"fakecall","name":"Mom","delay":3}"#), .fakeCall(name: "Mom", delay: 3))
        XCTAssertEqual(try ev(#"{"t":"gps.want","on":true}"#), .gpsWant(on: true))
        XCTAssertEqual(try ev(#"{"t":"leash","rssi":-88}"#), .leash(rssi: -88))
        if case .wdNet(let n) = try ev(#"{"t":"wd.net","bssid":"aa:bb","ssid":"x","sec":"WPA2","ch":6,"rssi":-70,"lat":52.1,"lon":4.2}"#) {
            XCTAssertEqual(n.bucket, "WPA2")
            XCTAssertEqual(n.lat, 52.1)
        } else { XCTFail() }
        if case .capture(let c) = try ev(#"{"t":"cap","kind":"ir","name":"Learned_1.ir","file":"Filetype: IR signals file\n#\nname: A\ntype: parsed\nprotocol: NEC\naddress: 20 00 00 00\ncommand: 10 00 00 00\n","meta":"NEC a=0x20 c=0x10","save":"phone"}"#) {
            XCTAssertEqual(c.kind, .ir)
            XCTAssertEqual(c.save, .phone)
            XCTAssertEqual(c.meta, "NEC a=0x20 c=0x10")
            XCTAssertEqual(IRFile.parse(c.fileText).signals.count, 1)
        } else { XCTFail() }
        if case .capture(let c) = try ev(#"{"t":"cap","kind":"nfc","uid":"04:A2:33:44","type":"NTAG215","atqa":"00 44","sak":"00","file":""}"#) {
            XCTAssertEqual(c.name, "Card_04A2.nfc")
            XCTAssertEqual(c.meta, "NTAG215 · 04:A2:33:44")
            XCTAssertNil(c.save)
        } else { XCTFail() }
    }

    func testStorageLocation() {
        XCTAssertEqual(StorageLocation.device.next, .phone)
        XCTAssertEqual(StorageLocation.phone.next, .both)
        XCTAssertEqual(StorageLocation.both.next, .device)
        XCTAssertEqual(StorageLocation.both.displayName, "LittleFS + iPhone")
        XCTAssertEqual(FileKind(fileName: "a.SUB"), .sub)
        XCTAssertEqual(FileKind.ir.devicePath, "/littlefs/ir")
    }
}

final class FeatureMathTests: XCTestCase {
    func testHeat() {
        XCTAssertEqual(Heat.of(rssi: -92), 0)
        XCTAssertEqual(Heat.of(rssi: -42), 1)
        XCTAssertEqual(Heat.label(0.9), "ON TOP OF IT")
        XCTAssertEqual(Heat.label(0.1), "FREEZING")
        XCTAssertEqual(Heat.distance(rssi: -45), 1, accuracy: 0.001)
        var t = TrackState(mac: "x", rssi: -90)
        for r in stride(from: -88, through: -50, by: 4) { t.update(rssi: r) }
        XCTAssertEqual(t.trend, .warmer)
        for _ in 0..<16 { t.update(rssi: -50) }
        XCTAssertEqual(t.trend, .steady)
    }

    func testWardriveXPAndAchievements() {
        var s = WardriveSession()
        let r = s.add(WardriveNetwork(bssid: "1", ssid: "a", security: "WEP", channel: 1, rssi: -70, lat: 1, lon: 1))
        XCTAssertEqual(r.newAchievements, [.first, .wep])
        XCTAssertEqual(s.xp, 50)
        XCTAssertEqual(s.level, 2)
        XCTAssertFalse(s.add(WardriveNetwork(bssid: "1", ssid: "a", security: "WEP", channel: 1, rssi: -40, lat: 2, lon: 2)).isNew)
        XCTAssertEqual(s.networks[0].lat, 2)  // stronger sighting replaces position
        for i in 0..<12 { s.add(WardriveNetwork(bssid: "o\(i)", ssid: "o", security: "OPEN", channel: 6, rssi: -80, lat: 1, lon: 1)) }
        XCTAssertTrue(s.achievements.contains(.open))
        XCTAssertEqual(WardriveSession.level(xp: 0), 1)
        XCTAssertEqual(WardriveSession.level(xp: 100), 3)
    }

    func testWigleCSV() {
        let n = WardriveNetwork(bssid: "AA:BB:CC:DD:EE:FF", ssid: "Hello, \"World\"", security: "WPA3", channel: 36, rssi: -70, lat: 52.1, lon: 4.2,
                                seen: Date(timeIntervalSince1970: 1_764_800_000))
        let csv = WigleCSV.csv([n, WardriveNetwork(bssid: "x", ssid: "nogps", security: "OPEN", channel: 1, rssi: -1, lat: nil, lon: nil)])
        let lines = csv.split(separator: "\n")
        XCTAssertTrue(lines[0].hasPrefix("WigleWifi-1.4,"))
        XCTAssertTrue(lines[1].hasPrefix("MAC,SSID,AuthMode,FirstSeen"))
        XCTAssertEqual(lines.count, 3)  // no-GPS row skipped
        XCTAssertEqual(lines[2], #"aa:bb:cc:dd:ee:ff,"Hello, ""World""",[WPA3-SAE-CCMP][ESS],2025-12-03 22:13:20,36,-70,52.100000,4.200000,0,5,WIFI"#)
    }

    func testFFTFindsTone() {
        let n = 1024, rate = 44100.0, f = 1000.0
        let s = (0..<n).map { Float(sin(2 * .pi * f * Double($0) / rate)) }
        let m = FFT.magnitudes(s)
        let peak = m.indices.max { m[$0] < m[$1] }!
        XCTAssertEqual(Double(peak) * rate / Double(n), f, accuracy: rate / Double(n))
    }

    func testAnalyzerProducesLevelsAndBeats() {
        var a = SpectrumAnalyzer(size: 1024, sampleRate: 44100)
        var beats = 0
        var lastLeds: [UInt8] = []
        for frame in 0..<80 {
            let kick = frame % 10 == 0
            let samples = (0..<2205).map { i -> Float in
                let t = Double(i) / 44100
                return Float((kick ? 0.9 : 0.05) * sin(2 * .pi * 60 * t) + 0.1 * sin(2 * .pi * 3000 * t))
            }
            a.push(samples)
            let fr = a.analyze()
            if fr.beat { beats += 1 }
            lastLeds = fr.leds
            XCTAssertEqual(fr.bands.count, 16)
        }
        XCTAssertEqual(lastLeds.count, 8)
        XCTAssertGreaterThanOrEqual(beats, 3)
    }
}
