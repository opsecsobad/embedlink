import Foundation

/// A simulated T-Embed that speaks PROTOCOL.md over an in-memory byte pipe, mirroring the
/// design emulator's behaviour. It lets the whole app run without hardware (Settings ›
/// "Simulated T-Embed"), powers SwiftUI previews, and is the peer for the Linux integration tests.
@MainActor
public final class MockPeripheral: LinkTransport {
    public var onReceive: ((Data) -> Void)?
    public var onState: ((TransportState) -> Void)?
    public private(set) var state: TransportState = .idle {
        didSet { if oldValue != state { onState?(state) } }
    }

    /// 1.0 = emulator timings; tests use ~0.01.
    public var timeScale: Double
    /// Split outgoing lines into random fragments (exercises the framer).
    public var fragment = true

    // simulated world (Settings › Simulator)
    public var phoneDistance: Double = 1.2 { didSet { checkRange() } }
    public var trackedDistance: Double = 7
    public var autoWalk = false
    public private(set) var battery = 87
    public private(set) var ringing = false
    public private(set) var lastLED: String = "auto"
    public private(set) var receivedVizFrames = 0
    public private(set) var gpsFixes: [GPSFix] = []
    public private(set) var log: [String] = []

    // device state
    public private(set) var files: [String: Data] = [:]
    public private(set) var cfg: [String: JSONValue] = ["storage.default": "both", "gps.source": "iphone", "viz.mode": "pulse", "portal.template": ""]
    /// v0.6: Bruce's persistent BLE-spam custom names by NVS namespace.
    private var blespamStore: [String: [String]] = ["bs_sp": ["My iPhone", "Office AirPods"], "bs_bn": ["FreeWiFi"]]
    private var psram = Data()
    private var uploads: [Int: (path: String, size: Int, crc: UInt32?, data: Data)] = [:]
    private var framer = LineFramer()
    private var tasks: [String: Task<Void, Never>] = [:]
    private var trackedMAC: String?
    // Simulated Bruce menus (`menu`, `options N`, `nav …`)
    private var brucePath: [Int] = []
    private var bruceCursor = 0
    public private(set) var bruceRunning: String?
    // v0.6 interactive: dynamic in-feature option lists (scan results, target pickers) a running
    // feature builds via loopOptions — exactly what the device surfaces through `menu`/`menusel`.
    var bruceDyn: [MockDyn] = []
    public private(set) var reboots = 0
    private var wdRunning = false
    private var wdCount = 0
    private var gpsWanted = false
    private var leashFired = false
    private var lostByRange = false
    private var stopped = true
    private var phoneReqID = 1_000_000
    private var phonePending: [Int: (Message) -> Void] = [:]
    private var capN = 1
    private var bootTime = Date()
    /// Simulate firmware without the `sys` message (v0.3.0 and older): `sys` → err unknown_type.
    public var legacyFirmware = false
    /// v0.14 OTA: drop this chunk once (tests the nack/resend path); the image the "device" accepted; Find LilyGO.
    public var otaDropSeq: Int?
    public private(set) var otaImage: Data?
    public private(set) var findingMe = false
    private var ota: (id: Int, size: Int, sha: String, data: Data, next: Int, acked: Int)?
    /// v0.14 RF Chat simulation: a friend ("Sam") who acks and answers.
    public private(set) var rfChatOpen = false
    private var rfChatName = "Me", rfChatKey = "", rfChatMid = 0
    /// v0.15 simulation: NFC card, USB Drop.
    private var nfcCardJSON: [String: JSONValue] = ["kind": "url", "url": "https://github.com/BruceDevices/firmware"]
    private var nfcCardMode = 0, nfcCardReads = 0
    public private(set) var dropOpen = false

    public struct SimDevice: Sendable {
        public var mac: String
        public var name: String
        public var distance: Double
    }

    public var pool: [SimDevice] = [
        SimDevice(mac: "4C:57:CA:11:22:01", name: "AirPods Pro", distance: 7),
        SimDevice(mac: "5A:12:9E:33:44:02", name: "Apple Watch", distance: 3),
        SimDevice(mac: "E1:7C:4B:55:66:03", name: "Tile Mate (keys)", distance: 9.5),
        SimDevice(mac: "A0:AB:51:77:88:04", name: "DualSense", distance: 5),
        SimDevice(mac: "F4:4E:FD:99:AA:05", name: "JBL Flip 6", distance: 11),
        SimDevice(mac: "C8:08:E9:BB:CC:06", name: "[LG] webOS TV", distance: 14),
        SimDevice(mac: "4C:00:13:DD:EE:07", name: "Unknown 4C:00:…", distance: 19),
    ]

    public init(timeScale: Double = 1, seedFiles: Bool = true) {
        self.timeScale = timeScale
        if seedFiles {
            for s in IRDatabase.sampleFiles() where s.location.hasDeviceCopy {
                files["\(FileKind(fileName: s.name).devicePath)/\(s.name)"] = Data(s.text.utf8)
            }
            files["/littlefs/js/hello.js"] = Data("display.println('hello from Bruce JS');\n".utf8)
            files["/littlefs/badusb/hello_world.txt"] = Data("REM hello\nSTRING hello world\nENTER\n".utf8)
            // A captured WPA handshake (binary .pcap) — the kind the user wants pulled to the phone.
            var pcap = Data([0xd4, 0xc3, 0xb2, 0xa1, 0x02, 0x00, 0x04, 0x00]) // pcap magic + version
            pcap.append(Data(repeating: 0, count: 16))
            pcap.append(Data("EAPOL-handshake-M1..M4 (simulated)".utf8))
            files["/littlefs/BrucePCAP/handshakes/HS_A1B2C3_HomeWiFi.pcap"] = pcap
            files["/littlefs/BrucePCAP/sniffer_001.pcap"] = pcap
            // A wardrive log saved on the device — Bruce's real WiGLE 1.6 format (note the Frequency column).
            let wigle = """
                WigleWifi-1.6,appRelease=v1.x,model=T-Embed,release=v1.x,device=ESP32,display=SPI TFT,board=ESP32,brand=Bruce
                MAC,SSID,AuthMode,FirstSeen,Channel,Frequency,RSSI,CurrentLatitude,CurrentLongitude,AltitudeMeters,AccuracyMeters,RCOIs,MfgrId,Type
                aa:bb:cc:00:11:22,"HomeWiFi",[WPA2_PSK],2026-12-04 18:00:00,6,2437,-52,37.774900,-122.419400,10,5,,,WIFI
                aa:bb:cc:00:11:33,"CoffeeOpen",[ESS],2026-12-04 18:01:00,1,2412,-70,37.775200,-122.418900,10,5,,,WIFI
                aa:bb:cc:00:11:44,"OldRouter",[WEP],2026-12-04 18:02:00,11,2462,-80,37.775500,-122.418500,10,5,,,WIFI
                aa:bb:cc:00:11:55,"Secure3",[WPA3_SAE],2026-12-04 18:03:00,36,5180,-60,37.775800,-122.418000,10,5,,,WIFI
                """
            files["/littlefs/BruceWardriving/20261204_wardriving.csv"] = Data(wigle.utf8)
        }
    }

    public var linkRSSI: Int? {
        state.isReady ? Heat.rssi(atDistance: phoneDistance, txPower: -42, n: 21) + jitter(2) : nil
    }

    // MARK: LinkTransport

    public func start() {
        stopped = false
        guard state == .idle || state == .scanning else { return }
        state = .scanning
        after(0.6, key: "connect") { [weak self] in
            guard let self, !self.stopped else { return }
            if self.phoneDistance > 26 { return }  // out of range; checkRange() reconnects
            self.state = .connecting
            self.after(0.4, key: "connect2") { [weak self] in
                guard let self, !self.stopped else { return }
                self.bootTime = Date()
                self.state = .ready
                self.startBackgroundTicks()
            }
        }
    }

    public func stop() {
        stopped = true
        for (_, t) in tasks { t.cancel() }
        tasks.removeAll()
        framer.reset()
        inbox.removeAll()
        trackedMAC = nil
        wdRunning = false
        ringing = false
        state = .idle
    }

    public func write(_ data: Data) {
        guard state.isReady else { return }
        for out in framer.feed(data) {
            guard case .line(let l) = out, let m = try? Message.parse(line: l) else { continue }
            inbox.append(m)
        }
        guard !draining, !inbox.isEmpty else { return }
        draining = true
        // One drain task keeps messages strictly in order (BLE writes are ordered too).
        let ns = UInt64(0.04 * timeScale * 1_000_000_000)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: ns)
            guard let self else { return }
            while !self.inbox.isEmpty {
                let m = self.inbox.removeFirst()
                if self.state.isReady { self.handle(m) }
            }
            self.draining = false
        }
    }

    private var inbox: [Message] = []
    private var draining = false

    // MARK: plumbing

    private func jitter(_ a: Int) -> Int { Int.random(in: -a...a) }

    private func after(_ seconds: Double, key: String? = nil, _ body: @escaping @MainActor () -> Void) {
        let ns = UInt64(max(0, seconds * timeScale) * 1_000_000_000)
        let t = Task { @MainActor in
            if ns > 0 { try? await Task.sleep(nanoseconds: ns) }
            if Task.isCancelled { return }
            body()
        }
        if let key {
            tasks[key]?.cancel()
            tasks[key] = t
        }
    }

    private func repeating(_ key: String, every seconds: Double, _ body: @escaping @MainActor () -> Bool) {
        tasks[key]?.cancel()
        let ns = UInt64(max(0.001, seconds * timeScale) * 1_000_000_000)
        tasks[key] = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: ns)
                if Task.isCancelled || !body() { return }
            }
        }
    }

    private func cancel(_ key: String) {
        tasks[key]?.cancel()
        tasks[key] = nil
    }

    private func emit(_ m: Message) {
        guard state.isReady else { return }
        log.append("← " + m.json)
        if log.count > 200 { log.removeFirst(log.count - 200) }
        let data = m.line
        if fragment && data.count > 20 {
            // split like BLE notifications of a 247-MTU link would, plus a random cut
            let cut = Int.random(in: 1..<data.count)
            let parts = [data.subdata(in: 0..<cut), data.subdata(in: cut..<data.count)]
            for p in parts { for c in LineFramer.chunks(p, maxWrite: 244) { onReceive?(c) } }
        } else {
            onReceive?(data)
        }
    }

    private func ok(_ id: Int?, _ extra: [String: JSONValue] = [:]) {
        guard let id else { return }
        emit(Outgoing.ok(id: id, extra))
    }

    private func err(_ id: Int?, _ code: String, _ msg: String = "") {
        emit(Outgoing.err(id: id, code: code, msg: msg))
    }

    /// Device → phone request (roles swapped; ids ≥ 1,000,000, see PROTOCOL.md proposals).
    private func askPhone(_ build: (Int) -> Message, _ reply: @escaping (Message) -> Void) {
        let id = phoneReqID
        phoneReqID += 1
        phonePending[id] = reply
        emit(build(id))
    }

    private func startBackgroundTicks() {
        emit(Message("status", ["batt": .int(battery), "heap": .int(182_000), "screen": "Main Menu"]))
        repeating("status", every: 30) { [weak self] in
            guard let self, self.state.isReady else { return false }
            if Int.random(in: 0..<4) == 0 { self.battery = max(5, self.battery - 1) }
            self.emit(Message("status", ["batt": .int(self.battery), "heap": .int(180_000 + Int.random(in: 0...4000)), "screen": "Main Menu"]))
            return true
        }
        repeating("leash", every: 0.5) { [weak self] in
            guard let self, self.state.isReady else { return false }
            self.checkLeash()
            return true
        }
    }

    private func checkRange() {
        if state.isReady && phoneDistance > 26 {
            lostByRange = true
            for (k, t) in tasks where k != "connect" { t.cancel() }
            tasks.removeAll()
            trackedMAC = nil
            wdRunning = false
            ringing = false
            state = .scanning
        } else if lostByRange && phoneDistance < 22 && !stopped {
            lostByRange = false
            state = .idle
            start()
        }
        if phoneDistance < leashMeters - 1 { leashFired = false }
    }

    private var leashMeters: Double {
        Double(cfg["leash"]?["m"]?.intValue ?? 8)
    }

    private func checkLeash() {
        guard cfg["leash"]?["on"]?.boolValue == true, !leashFired, phoneDistance > leashMeters else { return }
        leashFired = true
        emit(Message("leash", ["rssi": .int(linkRSSI ?? -90)]))
    }

    // MARK: protocol handling (phone → device)

    private func handle(_ m: Message) {
        log.append("→ " + m.json)
        if routeStream(m) { return }
        let id = m.id
        switch m.type {
        case "ok", "err":
            if let id, let r = phonePending.removeValue(forKey: id) { r(m) }

        case "hello":
            let used = files.values.reduce(0) { $0 + $1.count } + 1_100_000
            ok(id, [
                "fw": "Bruce 1.x+embedlink 0.1 (simulated)", "board": "T-Embed CC1101", "proto": 1,
                "caps": .array((["ir", "sub", "nfc", "bt", "gps", "fs", "sh", "viz", "hid", "ctrl"]
                    + (legacyFirmware ? [] : ["radioshare", "wifiscan", "portal", "ota", "findme", "rfchat", "theme", "nfccard", "nfcx", "drop"])).map { JSONValue.string($0) }),
                "fs": ["littlefs": [.int(used), .int(4_194_304)], "sd": .null],
            ])

        case "time.sync": break

        case "sys":
            if legacyFirmware { return err(id, "unknown_type", "sys") }
            ok(id, sysReply(tasks: m.bool("tasks") ?? true))

        case "reboot":
            // Like the device: restart at once (menus back to the main menu, screen on). No reply.
            reboots += 1
            brucePath = []
            bruceRunning = nil
            cfg["screen.off"] = .bool(false)

        case "cfg.set":
            guard let key = m.string("key"), let val = m["val"] else { return err(id, "bad_args", "key/val") }
            cfg[key] = val
            ok(id)

        case "cfg.get":
            var c = cfg
            c["beacon.listPresent"] = .bool(files[AppModel.Device.beaconList] != nil)
            ok(id, ["cfg": .object(c)])

        case "blespam.names":
            ok(id, ["names": .array((blespamStore[m.string("ns") ?? ""] ?? []).map { .string($0) })])

        case "blespam.names.set":
            guard let ns = m.string("ns") else { return err(id, "bad_args", "ns") }
            blespamStore[ns] = (m["names"]?.arrayValue?.compactMap(\.stringValue) ?? []).map { String($0.prefix(29)) }
            ok(id)

        case "sh":
            runShell(m.string("line") ?? "", id: id)

        case "ir.tx":
            if m["raw"] == nil && m.string("proto") == nil { return err(id, "bad_args", "proto or raw") }
            after(0.14) { [weak self] in self?.ok(id) }

        case "ir.rx":
            let to = Double(m.int("timeout") ?? 10)
            after(min(to, 2.0), key: "rx") { [weak self] in
                guard let self else { return }
                let a = UInt32.random(in: 1...254), c = UInt32.random(in: 1...254)
                let sig = IRSignal(name: "Learned_\(self.capN)", payload: .parsed(protocol: "NEC", address: a, command: c))
                self.capN += 1
                let file = IRFile(signals: [sig]).serialized()
                self.emit(Message("cap", id: id, ["kind": "ir", "name": .string(sig.name + ".ir"), "file": .string(file), "meta": .string(sig.summary)]))
            }

        case "sub.rx":
            let freq = m.double("freq") ?? 433.92
            let raw = m.bool("raw") ?? false
            after(2.4, key: "rx") { [weak self] in
                guard let self else { return }
                let hz = Int((freq * 1_000_000).rounded())
                let text: String
                if raw {
                    text = SubGhzFile.rawFile(frequencyHz: hz, samples: (0..<1200).map { i in (i % 2 == 0 ? 1 : -1) * Int.random(in: 200...1200) })
                } else {
                    let proto = ["Princeton", "CAME", "EV1527", "Nice FLO"].randomElement()!
                    let bits = proto == "CAME" || proto == "Nice FLO" ? 12 : 24
                    text = SubGhzFile.keyFile(frequencyHz: hz, protocolName: proto, bits: bits, key: UInt64.random(in: 0x10000...0xFFFFFF))
                }
                let name = "Capture_\(self.capN).sub"
                self.capN += 1
                self.emit(Message("cap", id: id, ["kind": "sub", "name": .string(name), "file": .string(text)]))
            }

        case "sub.tx":
            let path = m.string("path") ?? ""
            if path == EmbedLinkProtocol.psramPath {
                if psram.isEmpty { return err(id, "no_file", "psram empty") }
            } else if files[path] == nil {
                return err(id, "no_file", path)
            }
            after(0.3) { [weak self] in self?.ok(id) }

        case "nfc.read":
            after(1.8, key: "rx") { [weak self] in
                guard let self else { return }
                let type = ["Mifare Classic 1K", "NTAG215", "Mifare Ultralight", "DESFire EV2", "NTAG213"].randomElement()!
                let n = type.hasPrefix("Mifare Classic") ? 4 : 7
                let uid = (0..<n).map { _ in String(format: "%02X", Int.random(in: 0...255)) }.joined(separator: ":")
                let atqa = n == 4 ? "00 04" : "00 44", sak = n == 4 ? "08" : "00"
                self.emit(Message("cap", id: id, [
                    "kind": "nfc", "uid": .string(uid), "type": .string(type), "atqa": .string(atqa), "sak": .string(sak),
                    "name": .string("Card_" + uid.replacingOccurrences(of: ":", with: "").prefix(4) + ".nfc"),
                    "file": .string(NFCFile.file(deviceType: type, uid: uid, atqa: atqa, sak: sak)),
                ]))
            }

        case "nfc.write":
            guard m["ndef"]?["uri"]?.stringValue != nil else { return err(id, "bad_args", "ndef.uri") }
            after(2.0) { [weak self] in self?.ok(id) }

        case "fs.ls":
            let p = (m.string("path") ?? "/littlefs").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let prefix = "/" + p + "/"
            var out: [String: RemoteFileInfo] = [:]
            for (path, d) in files where path.hasPrefix(prefix) {
                let rest = path.dropFirst(prefix.count)
                if let slash = rest.firstIndex(of: "/") {
                    let dir = String(rest[..<slash])
                    out[dir] = RemoteFileInfo(name: dir, size: 0, isDir: true)
                } else {
                    out[String(rest)] = RemoteFileInfo(name: String(rest), size: d.count, isDir: false)
                }
            }
            ok(id, ["files": .array(out.values.sorted { $0.name < $1.name }.map(\.json))])

        case "ota.begin":
            guard !legacyFirmware else { return err(id, "unknown_type", m.type) }
            guard let id, let size = m.int("size"), let sha = m.string("sha256") else { return err(id, "bad_args") }
            ota = (id, size, sha, Data(), 0, 0)
            ok(id, ["chunk": 512, "window": 16, "ack": 4, "slot": "ota_1"])

        case "ota.chunk":
            guard var o = ota, m.id == o.id, let seq = m.int("seq"), let d = m.string("b64").flatMap({ Data(base64Encoded: $0) }) else { return }
            if seq == otaDropSeq {
                otaDropSeq = nil
                return
            }
            if seq < o.next { return }
            if seq > o.next {
                emit(Message("ota.ack", id: o.id, ["seq": .int(o.next), "nack": .bool(true)]))
                ota = o
                return
            }
            o.data.append(d)
            o.next += 1
            if o.next - o.acked >= 4 || o.data.count >= o.size {
                o.acked = o.next
                emit(Message("ota.ack", id: o.id, ["seq": .int(o.next), "got": .int(o.data.count)]))
            }
            ota = o

        case "ota.end":
            guard let o = ota, m.id == o.id else { return err(id, "bad_args", "no update") }
            ota = nil
            guard o.data.count == o.size else { return err(id, "bad_args", "short") }
            guard SHA256.hex(o.data) == o.sha else { return err(id, "sha") }
            otaImage = o.data
            ok(id, ["slot": "ota_1", "reboot": .bool(true)])

        case "ota.abort":
            ota = nil
            if id != nil { ok(id) }

        case "rfchat.state":
            ok(id, ["open": .bool(rfChatOpen), "name": .string(rfChatName), "freq": .double(433.92), "key": .bool(!rfChatKey.isEmpty),
                    "peers": .array(rfChatOpen ? [["name": "Sam", "rssi": -61]] : [])])

        case "rfchat.cfg":
            if let n = m.string("name"), !n.isEmpty { rfChatName = n }
            if let k = m.string("key"), !k.isEmpty { rfChatKey = k }
            ok(id)

        case "rfchat.open":
            guard !rfChatKey.isEmpty else { return err(id, "busy", "Set an encryption key first") }
            rfChatOpen = true
            emit(Message("rfchat", id: nil, ["ev": "open", "from": .string(rfChatName)]))
            ok(id)
            after(1.0, key: "rfchat-peer") { [weak self] in self?.emit(Message("rfchat", id: nil, ["ev": "peer", "from": "Sam", "rssi": -61])) }

        case "rfchat.send":
            guard rfChatOpen else { return err(id, "closed", "open RF > Chat on the T-Embed") }
            rfChatMid += 1
            let mid = rfChatMid, text = m.string("text") ?? ""
            ok(id, ["mid": .int(mid)])
            emit(Message("rfchat", id: nil, ["ev": "tx", "mid": .int(mid), "from": .string(rfChatName), "text": .string(text)]))
            after(0.6, key: "rfchat-ok\(mid)") { [weak self] in self?.emit(Message("rfchat", id: nil, ["ev": "ok", "mid": .int(mid)])) }
            after(2.0, key: "rfchat-rx\(mid)") { [weak self] in
                self?.emit(Message("rfchat", id: nil, ["ev": "rx", "from": "Sam", "text": .string("got it: \(text)"), "rssi": -63]))
            }

        case "nfc.card.get", "nfc.card.set":
            if m.type == "nfc.card.set" {
                if let c = m["card"]?.objectValue { nfcCardJSON = c }
                if let mode = m.int("mode") { nfcCardMode = mode }
                if nfcCardMode == 1 {
                    after(1.5, key: "nfccard") { [weak self] in
                        guard let self else { return }
                        self.nfcCardReads += 1
                        self.emit(Message("nfcx", id: nil, ["ev": "card.read", "n": .int(self.nfcCardReads)]))
                    }
                }
            }
            ok(id, ["card": .object(nfcCardJSON), "mode": .int(nfcCardMode), "bytes": 40, "max": 500, "reads": .int(nfcCardReads), "armed": .bool(nfcCardMode == 1)])

        case "drop.state", "drop.refresh":
            let dropFiles = files.filter { $0.key.hasPrefix(AppModel.dropDir + "/") }
                .map { JSONValue.object(["name": .string(String($0.key.dropFirst(AppModel.dropDir.count + 1))), "size": .int($0.value.count)]) }
            ok(id, ["on": .bool(dropOpen), "mounted": .bool(dropOpen), "files": .array(dropFiles), "free": 5_000_000])

        case "drop.clear":
            for k in files.keys where k.hasPrefix(AppModel.dropDir + "/") { files[k] = nil }
            ok(id)

        case "drop.open":
            dropOpen = true
            ok(id)

        case "findme":
            findingMe = m.bool("on") ?? false
            if id != nil { ok(id) }

        case "fs.put":
            guard let id, let path = m.string("path") else { return err(id, "bad_args") }
            let size = m.int("size") ?? 0
            if size > (path.hasPrefix(AppModel.dropDir + "/") ? EmbedLinkProtocol.maxDropBytes : EmbedLinkProtocol.maxFileBytes) { return err(id, "too_big") }
            uploads[id] = (path, size, CRC32.parse(m["crc32"]), Data())
            ok(id)

        case "fs.chunk":
            guard let id, var u = uploads[id], let b = m.string("b64"), let d = Data(base64Encoded: b) else { return }
            u.data.append(d)
            uploads[id] = u

        case "fs.end":
            guard let id, let u = uploads.removeValue(forKey: id) else { return err(id, "bad_args", "no upload") }
            if let c = u.crc, c != CRC32.checksum(u.data) { return err(id, "crc") }
            if u.path == EmbedLinkProtocol.psramPath { psram = u.data } else { files[u.path] = u.data }
            ok(id)

        case "fs.get":
            guard let id, let p = m.string("path"), let d = (p == EmbedLinkProtocol.psramPath ? psram : files[p]) else {
                return err(id, "no_file", m.string("path") ?? "")
            }
            var seq = 0, off = 0
            while off < d.count {
                let e = min(off + EmbedLinkProtocol.chunkRawBytes, d.count)
                emit(Outgoing.fsChunk(id: id, seq: seq, bytes: d.subdata(in: off..<e)))
                seq += 1
                off = e
            }
            emit(Outgoing.fsEnd(id: id, crc: CRC32.hex(d)))

        case "fs.rm":
            guard let p = m.string("path"), files.removeValue(forKey: p) != nil else { return err(id, "no_file") }
            ok(id)

        case "wifi.scan":
            let aps: [[String: JSONValue]] = [
                ["ssid": "HomeWiFi", "bssid": "AA:BB:CC:00:11:22", "rssi": .int(-48), "ch": .int(6), "enc": "WPA2"],
                ["ssid": "Office5G", "bssid": "AA:BB:CC:00:11:66", "rssi": .int(-58), "ch": .int(36), "enc": "WPA3"],
                ["ssid": "Starbucks", "bssid": "AA:BB:CC:00:11:77", "rssi": .int(-71), "ch": .int(1), "enc": "WPA2"],
                ["ssid": "xfinitywifi", "bssid": "AA:BB:CC:00:11:88", "rssi": .int(-80), "ch": .int(11), "enc": "OPEN"],
                ["ssid": "", "bssid": "AA:BB:CC:00:11:99", "rssi": .int(-84), "ch": .int(11), "enc": "WPA2"],
            ]
            after(1.5) { [weak self] in self?.ok(id, ["aps": .array(aps.map { JSONValue.object($0) })]) }

        case "portal.start":
            guard let ssid = m.string("ssid"), !ssid.isEmpty else { return err(id, "bad_args", "ssid") }
            let credsPath = "/littlefs/BruceEvilCreds/\(ssid)_creds.csv"
            ok(id)
            after(0.3) { [weak self] in
                self?.emit(Message("portal.state", ["on": true, "ssid": .string(ssid), "ip": "172.0.0.1",
                                                     "file": .string(credsPath)]))
            }
            // Simulate two victims submitting the captive-portal form.
            let victims = ["email: victim@example.com, password: hunter2",
                           "email: another@mail.com, password: p@ssw0rd!"]
            for (i, line) in victims.enumerated() {
                after(1.2 + Double(i) * 1.1) { [weak self] in
                    guard let self else { return }
                    self.files[credsPath, default: Data()].append(Data((line + "\n").utf8))
                    self.emit(Message("portal.cred", ["text": .string(line), "ssid": .string(ssid)]))
                }
            }

        case "portal.stop":
            ok(id)
            after(0.2) { [weak self] in self?.emit(Message("portal.state", ["on": false, "ssid": "", "ip": ""])) }

        case "bt.scan":
            trackedMAC = nil
            cancel("track")
            let gap = 0.38
            for (i, d) in pool.enumerated() {
                after(0.3 + Double(i) * gap) { [weak self] in
                    guard let self else { return }
                    self.emit(Message("adv", ["mac": .string(d.mac), "name": .string(d.name), "rssi": .int(Heat.rssi(atDistance: d.distance) + self.jitter(3))]))
                }
            }
            after(0.3 + Double(pool.count) * gap) { [weak self] in self?.ok(id) }

        case "bt.track":
            guard let mac = m.string("mac"), let d = pool.first(where: { $0.mac == mac }) else { return err(id, "bad_args", "mac") }
            trackedMAC = mac
            trackedDistance = d.distance
            ok(id)
            repeating("track", every: 0.25) { [weak self] in
                guard let self, self.state.isReady, let mac = self.trackedMAC else { return false }
                if self.autoWalk { self.trackedDistance = min(20, max(0.1, self.trackedDistance + Double.random(in: -0.55...0.25))) }
                self.emit(Message("rssi", ["mac": .string(mac), "rssi": .int(Heat.rssi(atDistance: self.trackedDistance) + self.jitter(3))]))
                return true
            }

        case "bt.track.stop":
            trackedMAC = nil
            cancel("track")

        case "gps":
            gpsFixes.append(GPSFix(lat: m.double("lat") ?? 0, lon: m.double("lon") ?? 0, alt: m.double("alt") ?? 0, acc: m.double("acc") ?? 5))
            if gpsFixes.count > 50 { gpsFixes.removeFirst() }

        case "wd.start":
            guard cfg["gps.source"]?.stringValue != "module" else { return err(id, "no_hw", "GPS module not connected") }
            let mode = m.string("mode") ?? "WiFi"
            startWardrive(mode: mode)
            ok(id)

        case "wd.stop":
            stopWardrive()
            ok(id)

        case "alarm":
            ringing = m.bool("on") ?? false

        case "viz":
            if m.bool("on") == false { receivedVizFrames = 0 }

        case "viz.f":
            receivedVizFrames += 1

        default:
            err(id, "unknown_type", m.type)
        }
    }

    // MARK: wardrive

    private func startWardrive(mode: String) {
        wdRunning = true
        wdCount = 0
        gpsWanted = true
        emit(Message("gps.want", ["on": true]))
        emit(Message("wd.state", ["on": true, "mode": .string(mode), "count": 0]))
        let ssids = ["TP-Link_3F2A", "FRITZ!Box 7590 KQ", "Vodafone-8C21", "eduroam", "Starbucks WiFi", "DIRECT-7B-HP Laser", "NETGEAR47",
                     "Galaxy A54 1E3F", "xfinitywifi", "Pretty Fly for a WiFi", "FBI Surveillance Van", "Bill Wi the Science Fi", "Linksys00042",
                     "HUAWEI-B535-9A1C", "Guest", "KPN_5G_44F0", "Tell My WiFi Love Her", "ASUS_RT-AX88", "Hotel Lobby", "iPhone (2)",
                     "Ring Setup 3A", "SKY8C7E1", "Free Public WiFi", "Mom Use This One", "Pixel_6823", "DLink-Home", "CasaWifi", "Office-IoT",
                     "Printer-Setup", "Lan Solo", "The LAN Before Time", "ESP_8F12A0"]
        repeating("wd", every: 1) { [weak self] in
            guard let self, self.wdRunning, self.state.isReady else { return false }
            guard let fix = self.gpsFixes.last else { return true }
            let n = Double.random(in: 0..<1) < 0.25 ? 0 : Int.random(in: 1...3)
            for _ in 0..<n {
                let r = Double.random(in: 0..<1)
                let sec = r < 0.04 ? "WEP" : r < 0.18 ? "OPEN" : r < 0.32 ? "WPA3" : "WPA2"
                let bssid = (0..<6).map { _ in String(format: "%02X", Int.random(in: 0...255)) }.joined(separator: ":")
                self.wdCount += 1
                self.emit(Message("wd.net", [
                    "bssid": .string(bssid), "ssid": .string(ssids.randomElement()!), "sec": .string(sec),
                    "ch": .int([1, 6, 11, 36, 44, 149].randomElement()!), "rssi": .int(Int.random(in: -92...(-40))),
                    "lat": .double(fix.lat + Double.random(in: -0.0007...0.0007)), "lon": .double(fix.lon + Double.random(in: -0.0007...0.0007)),
                ]))
            }
            if n > 0 { self.emit(Message("wd.state", ["on": true, "mode": "WiFi", "count": .int(self.wdCount)])) }
            return true
        }
    }

    private func stopWardrive() {
        guard wdRunning else { return }
        wdRunning = false
        cancel("wd")
        gpsWanted = false
        emit(Message("gps.want", ["on": false]))
        emit(Message("wd.state", ["on": false, "mode": "WiFi", "count": .int(wdCount)]))
    }

    // MARK: simulator controls (what you'd do on the T-Embed itself)

    /// iPhone › Find Phone › click.
    public func simulateRingPhone(sound: AlarmSound? = nil) {
        ringing = true
        var f: [String: JSONValue] = ["on": true]
        if let sound { f["sound"] = .string(sound.rawValue) }
        emit(Message("alarm", f))
    }

    public func simulateStopRing() {
        ringing = false
        emit(Message("alarm", ["on": false]))
    }

    /// iPhone › Fake Call › click.
    public func simulateFakeCall(name: String = "Mom", delay: Int = 3) {
        emit(Message("fakecall", ["name": .string(name), "delay": .int(delay)]))
    }

    /// IR Read / RF Scan / RFID Read on the device, then "iPhone" or "LittleFS + iPhone" in the save dialog.
    public func simulateDeviceCapture(kind: FileKind, save: Capture.SaveChoice) {
        let file: String, name: String
        switch kind {
        case .sub:
            file = SubGhzFile.keyFile(frequencyHz: 433_920_000, protocolName: "Princeton", bits: 24, key: UInt64.random(in: 0x10000...0xFFFFFF))
            name = "Capture_\(capN).sub"
        case .nfc:
            let uid = (0..<7).map { _ in String(format: "%02X", Int.random(in: 0...255)) }.joined(separator: ":")
            file = NFCFile.file(deviceType: "NTAG215", uid: uid, atqa: "00 44", sak: "00")
            name = "Card_\(capN).nfc"
        default:
            let sig = IRSignal(name: "Learned_\(capN)", payload: .parsed(protocol: "NEC", address: UInt32.random(in: 1...254), command: UInt32.random(in: 1...254)))
            file = IRFile(signals: [sig]).serialized()
            name = "Learned_\(capN).ir"
        }
        capN += 1
        if save == .both { files["\(kind.devicePath)/\(name)"] = Data(file.utf8) }
        emit(Message("cap", ["kind": .string(kind.rawValue), "name": .string(name), "file": .string(file), "save": .string(save.rawValue)]))
    }

    /// Custom IR › iPhone source: pick a file+button stored on the phone; only that signal is fetched.
    public func simulateIRFromPhone(file: String, button: String, completion: @escaping @MainActor (String) -> Void) {
        askPhone({ Message("ir.get", id: $0, ["file": .string(file), "button": .string(button)]) }) { r in
            if r.type == "ok" {
                completion("IR TX ▸ \(button) (\(r.string("proto") ?? "RAW") \(r.string("addr") ?? "") \(r.string("cmd") ?? ""))")
            } else {
                completion("error: \(r.string("code") ?? "err")")
            }
        }
    }

    /// Files › iPhone on the device.
    public func simulateBrowsePhone(path: String = "iphone:/", completion: @escaping @MainActor ([RemoteFileInfo]?) -> Void) {
        askPhone({ Outgoing.fsLs(id: $0, path: path) }) { r in
            completion(r.type == "ok" ? RemoteFileInfo.list(from: r) : nil)
        }
    }

    /// Device saves a file to the phone with `fs.put iphone:…` (roles swapped).
    public func simulateSaveToPhone(path: String, data: Data, completion: @escaping @MainActor (Bool) -> Void) {
        let crc = CRC32.hex(data)
        askPhone({ Outgoing.fsPut(id: $0, path: path, size: data.count, crc: crc) }) { [weak self] r in
            guard let self, r.type == "ok", let id = r.id else { return completion(false) }
            var seq = 0, off = 0
            while off < data.count {
                let e = min(off + EmbedLinkProtocol.chunkRawBytes, data.count)
                self.emit(Outgoing.fsChunk(id: id, seq: seq, bytes: data.subdata(in: off..<e)))
                seq += 1
                off = e
            }
            self.phonePending[id] = { end in completion(end.type == "ok") }
            self.emit(Outgoing.fsEnd(id: id, crc: crc))
        }
    }

    /// Device fetches a phone file (`fs.get iphone:…`), e.g. Custom SubGhz › iPhone.
    public func simulateFetchFromPhone(path: String, completion: @escaping @MainActor (Data?) -> Void) {
        // The phone streams fs.chunk/fs.end with this id; collect them through the pending table.
        let id = phoneReqID
        phoneReqID += 1
        var buf = Data()
        fetchCollectors[id] = { m in
            if m.type == "fs.chunk", let b = m.string("b64"), let d = Data(base64Encoded: b) { buf.append(d); return false }
            if m.type == "fs.end" {
                let okCRC = CRC32.parse(m["crc32"]).map { $0 == CRC32.checksum(buf) } ?? true
                completion(okCRC ? buf : nil)
                return true
            }
            completion(nil)
            return true
        }
        emit(Outgoing.fsGet(id: id, path: path))
    }

    private var fetchCollectors: [Int: (Message) -> Bool] = [:]

    /// The friend walks off with the phone (leash demo).
    public func simulateWalkOff() {
        repeating("walk", every: 0.12) { [weak self] in
            guard let self else { return false }
            self.phoneDistance = min(16, self.phoneDistance + 0.6)
            return self.phoneDistance < 16
        }
    }

    public func simulateReboot() {
        stop()
        stopped = false
        after(2.6, key: "reboot") { [weak self] in
            guard let self else { return }
            self.state = .idle
            self.start()
        }
    }

    /// Hook for device-request replies that arrive as streams (fs.get from phone).
    func routeStream(_ m: Message) -> Bool {
        guard let id = m.id, let c = fetchCollectors[id] else { return false }
        if c(m) { fetchCollectors[id] = nil }
        return true
    }

    // MARK: simulated Bruce menus

    private var bruceNode: BruceTreeNode {
        var n = BruceTreeNode.root ?? BruceTreeNode(name: "Main Menu", kids: [])
        for i in brucePath where i < n.kids.count { n = n.kids[i] }
        return n
    }

    /// A dynamic on-screen option list built inside a running feature (scan results / target picker).
    struct MockDyn {
        var title: String
        var options: [String]
        var flow: Flow
        enum Flow { case wifiScan, wifiTarget(String) }
    }

    /// Simulated nearby networks, formatted exactly like Bruce's Wi-Fi atk picker labels.
    static let mockAPs = [
        "#HomeWiFi (-42|WPA2/PSK|ch.6)", "#Office5G (-58|WPA3/PSK|ch.36)",
        "#Starbucks (-71|WPA2/PSK|ch.1)", "FreePublic (-80|Open|ch.11)",
    ]

    /// Leaf features that, when selected, scan and present a dynamic list instead of just "running".
    /// "Target Atks" scans Wi-Fi then shows the networks to pick a target (Bruce's real flow).
    func bruceDynRoot(for leaf: String) -> MockDyn? {
        guard leaf == "Target Atks" else { return nil }
        return MockDyn(title: "Select Network", options: Self.mockAPs + ["Main Menu"], flow: .wifiScan)
    }

    /// Advance a dynamic flow by selecting option `i`. Returns the chosen label, or nil if out of range.
    @discardableResult
    func bruceDynSelect(_ i: Int) -> String? {
        guard let top = bruceDyn.last, i >= 0, i < top.options.count else { return nil }
        let label = top.options[i]
        if label == "Main Menu" { bruceDyn = []; brucePath = []; bruceRunning = nil; return label }
        switch top.flow {
        case .wifiScan:
            bruceDyn.append(MockDyn(title: label, options: ["Deauth", "Clear Attack", "Main Menu"], flow: .wifiTarget(label)))
        case .wifiTarget(let ssid):
            let name = ssid.split(separator: " ").first.map(String.init) ?? ssid
            bruceDyn = []; bruceRunning = "\(label): \(name)"
        }
        return label
    }

    /// Same shape as EmbedLink's `menu` command on the device.
    func bruceMenuJSON() -> String {
        if let top = bruceDyn.last {
            let opts: [JSONValue] = top.options.enumerated().map { i, l in ["n": .int(i), "label": .string(l)] }
            let m: JSONValue = [
                "width": 320, "height": 170, "menu": .string("regular_menu"),
                "menu_title": .string(top.title), "options": .array(opts), "active": .int(0),
            ]
            let v: JSONValue = ["live": .bool(bruceRunning == nil), "screen": .string(bruceRunning ?? top.title), "m": m]
            return v.serialized()
        }
        let node = bruceNode
        let opts: [JSONValue] = node.kids.enumerated().map { i, k in ["n": .int(i), "label": .string(k.name)] }
        let m: JSONValue = [
            "width": 320, "height": 170,
            "menu": .string(brucePath.isEmpty ? "main_menu" : "sub_menu"),
            "menu_title": .string(node.name),
            "options": .array(opts),
            "active": .int(min(bruceCursor, max(0, node.kids.count - 1))),
        ]
        let v: JSONValue = ["live": .bool(bruceRunning == nil), "screen": .string(bruceRunning ?? node.name), "m": m]
        return v.serialized()
    }

    @discardableResult
    func bruceSelect(_ i: Int) -> String? {
        if !bruceDyn.isEmpty { return bruceDynSelect(i) }
        guard bruceRunning == nil else { return nil }
        let node = bruceNode
        guard i >= 0, i < node.kids.count else { return nil }
        let k = node.kids[i]
        switch k.name {
        case "Main Menu": brucePath = []
        case "Back": if !brucePath.isEmpty { brucePath.removeLast() }
        default:
            if k.isLeaf, let dyn = bruceDynRoot(for: k.name) { bruceDyn = [dyn] } // opens a scan/target flow
            else if k.isLeaf { bruceRunning = k.name }
            else { brucePath.append(i) }
        }
        bruceCursor = 0
        return k.name
    }

    func bruceNav(_ n: String) {
        switch n {
        case "esc", "back":
            if bruceRunning != nil { bruceRunning = nil } else if !bruceDyn.isEmpty { bruceDyn.removeLast() } else if !brucePath.isEmpty {
                bruceCursor = brucePath.removeLast()
            }
        case "up", "prev", "prevpage": bruceCursor = max(0, bruceCursor - 1)
        case "down", "next", "nextpage": bruceCursor = min(max(0, bruceNode.kids.count - 1), bruceCursor + 1)
        case "sel", "select": bruceSelect(bruceCursor)
        default: break
        }
    }

    // MARK: shell

    private func runShell(_ line: String, id: Int?) {
        let parts = line.split(separator: " ").map(String.init)
        guard let cmd = parts.first else { return emit(Message("sh.end", id: id, ["code": 0])) }
        let a = Array(parts.dropFirst())
        func out(_ s: String, code: Int = 0) {
            after(0.12) { [weak self] in
                guard let self else { return }
                // split long output into ≤ 3 KB pieces to stay under the 4096-byte line limit
                var rest = Substring(s)
                while !rest.isEmpty {
                    let piece = rest.prefix(3000)
                    rest = rest.dropFirst(piece.count)
                    self.emit(Message("sh.out", id: id, ["data": .string(String(piece))]))
                }
                self.emit(Message("sh.end", id: id, ["code": .int(code)]))
            }
        }
        switch cmd {
        case "menu":
            out(bruceMenuJSON() + "\n")
            return
        case "menurun":
            let path = a.joined(separator: " ").split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            bruceRunning = nil
            bruceDyn = []
            brucePath = []
            for label in path {
                let kids = bruceNode.kids
                guard let i = kids.firstIndex(where: { $0.name.lowercased() == label.lowercased() })
                    ?? kids.firstIndex(where: { $0.name.lowercased().hasPrefix(label.lowercased()) }), bruceRunning == nil
                else { return out("menurun: '\(label)' isn't in \(bruceNode.name)\n", code: 1) }
                bruceSelect(i)
            }
            out("ok\n")
            return
        case "menusel":
            guard bruceRunning == nil else { return out("menusel: no menu on screen\n", code: 1) }
            guard let n = a.first.flatMap(Int.init), let label = bruceSelect(n) else {
                return out("menusel: index out of range\n", code: 1)
            }
            out("Selected \(n): \(label)\n")
            return
        case "options", "option":
            if let n = a.first.flatMap(Int.init), let label = bruceSelect(n) {
                out("Selected option \(n): \(label)\n")
            } else {
                out(bruceNode.kids.enumerated().map { "\($0.offset) - \($0.element.name)" }.joined(separator: "\n") + "\n")
            }
            return
        case "menunav", "nav", "navigate":
            bruceNav((a.first ?? "").lowercased())
            out("")
            return
        case "stop": // v0.6 universal STOP: end the running feature, back to its menu
            bruceRunning = nil
            bruceDyn = []
            out("ok\n")
            return
        case "ls":
            let p = a.first ?? ""
            if p.hasPrefix("/iphone") || p.hasPrefix("iphone:") {
                askPhone({ Outgoing.fsLs(id: $0, path: "iphone:/") }) { [weak self] r in
                    guard let self else { return }
                    let dirs = RemoteFileInfo.list(from: r).filter(\.isDir).map(\.name)
                    var lines = ["/iphone (app storage)"]
                    var remaining = dirs.count
                    if remaining == 0 { return out(lines.joined(separator: "\n")) }
                    var per: [String: [RemoteFileInfo]] = [:]
                    for d in dirs {
                        self.askPhone({ Outgoing.fsLs(id: $0, path: "iphone:/\(d)") }) { r2 in
                            per[d] = RemoteFileInfo.list(from: r2)
                            remaining -= 1
                            if remaining == 0 {
                                for d in dirs {
                                    lines.append("  \(d)/")
                                    for f in per[d] ?? [] { lines.append("    " + f.name.padding(toLength: 30, withPad: " ", startingAt: 0) + String(format: " %5d", f.size)) }
                                }
                                out(lines.joined(separator: "\n"))
                            }
                        }
                    }
                }
                return
            }
            out("/littlefs (T-Embed)\n" + littlefsListing())
        case "cat":
            let q = (a.first ?? "").split(separator: "/").last.map(String.init)?.lowercased() ?? ""
            if let (_, d) = files.first(where: { $0.key.split(separator: "/").last?.lowercased() == q }) {
                out(String(decoding: d.prefix(2500), as: UTF8.self))
            } else {
                out("cat: \(a.first ?? ""): no such file", code: 1)
            }
        case "df":
            let used = Double(files.values.reduce(0) { $0 + $1.count } + 1_100_000) / 1_048_576
            out(String(format: "Filesystem   Size   Used  Avail\nlittlefs     4.0M   %.1fM   %.1fM\npsram        8.0M   %.1fM   %.1fM", used, 4 - used, 1.2 + Double(psram.count) / 1_048_576, 6.8))
        case "storage":
            if let v = a.first {
                let map = ["device": "device", "iphone": "phone", "phone": "phone", "both": "both"]
                if let m = map[v] { cfg["storage.default"] = .string(m); out("default storage = \(v)") } else { out("usage: storage [device|iphone|both]", code: 1) }
            } else {
                let v = cfg["storage.default"]?.stringValue ?? "both"
                out("default storage = \(v == "phone" ? "iphone" : v)")
            }
        case "ir":
            if a.first == "tx" {
                let rq = (a.count > 1 ? a[1] : "").lowercased()
                let bq = (a.count > 2 ? a[2...].joined(separator: " ") : "power").lowercased()
                guard !rq.isEmpty, let (path, d) = files.first(where: { $0.key.hasPrefix("/littlefs/ir/") && $0.key.lowercased().contains(rq) }) else {
                    return out("ir: remote not found on LittleFS. try: " + files.keys.filter { $0.hasPrefix("/littlefs/ir/") }.map { RemoteLayout.displayName(fileName: String($0.split(separator: "/").last!)) }.joined(separator: ", "), code: 1)
                }
                let f = IRFile.parse(String(decoding: d, as: UTF8.self))
                guard let s = f.signal(named: bq) else { return out("ir: button not found. has: " + f.signals.map(\.name).joined(separator: ", "), code: 1) }
                out("sent \(s.protocolName) \(RemoteLayout.displayName(fileName: String(path.split(separator: "/").last!))) › \(s.name)")
            } else if a.first == "rx" || a.first == "learn" {
                out("waiting for IR signal… (use the IR Read screen)")
            } else {
                out("usage: ir tx <remote> <button> | ir rx", code: 1)
            }
        case "subghz", "rf":
            switch a.first {
            case "scan": out("scanning \(a.count > 2 ? "\(a[1])–\(a[2]) Hz" : "band")…\nstrongest: 433.92 MHz  -62 dBm")
            case "rx": out("listening on \(a.count > 1 ? a[1] : "433.92") …\ncaptured: Princeton 24-bit key 0x4C5B30")
            case "tx", "txp", "tx_from_file": out("transmitted \(a.dropFirst().joined(separator: " "))")
            default: out("usage: rf scan|rx|tx|txp|tx_from_file", code: 1)
            }
        case "nfc", "rfid":
            switch a.first {
            case "read", "clone": out("hold a card near the T-Embed…\nUID 04:A2:1B:3C  NTAG215")
            case "erase": out("tag erased")
            case "loadfile", "write": out("wrote \(a.dropFirst().joined(separator: " "))")
            case "save": out("saved")
            default: out("hold a card near the T-Embed…")
            }
        case "bt":
            out("scanning 4s… (see Finder tab)")
        case "tone", "beep": out("♪ \(a.joined(separator: " "))")
        case "tts", "say": out("🗣 \(a.joined(separator: " "))")
        case "wifi": out("scanning Wi-Fi…\n  FreeWiFi      -48  WPA2\n  Starbucks     -71  WPA2\n  xfinitywifi   -80  open")
        case "sniffer": out("sniffing 802.11… (STOP to end)")
        case "scan": out(a.first == "hosts" ? "ARP scan…\n  192.168.1.1  router\n  192.168.1.42 iPhone" : "usage: scan hosts")
        case "led":
            let v = (a.first ?? "").lowercased()
            if v.isEmpty { out("usage: led <color|rainbow|off|hex|effect>", code: 1) } else {
                let arg = a.count > 1 ? a[1] : v
                lastLED = v == "off" ? "auto" : arg
                out(v == "off" ? "leds: auto" : v == "rainbow" ? "leds: rainbow 🌈" : "leds: \(v) \(a.dropFirst().joined(separator: " "))")
            }
        case "wardrive":
            if a.first == "start" { startWardrive(mode: "WiFi") } else if a.first == "stop" { stopWardrive() }
            out("wardrive " + (wdRunning ? "running" : "stopped"))
        case "neofetch":
            out("""
                   ▄▄▄▄▄▄▄     bruce@t-embed
                  █ ▄▄▄▄▄ █    ─────────────
                  █ █▀▀▀█ █    OS: Bruce + EmbedLink mod
                  █ █▄▄▄█ █    Host: LilyGO T-Embed CC1101 Plus
                  █▄▄▄▄▄▄▄█    CPU: ESP32-S3 @ 240MHz (2 cores)
                     ▄█▄       Memory: 512K SRAM + 8M PSRAM
                    ◖███◗      Flash: 16MB · LittleFS 4MB
                               Radios: CC1101 · PN532 · IR · BLE5 · WiFi
                               Antennas: internal
                               Link: BLE → iPhone (\(linkRSSI ?? -60) dBm)
                """)
        case "uptime":
            out("up \(Int(Date().timeIntervalSince(bootTime) / 60)) min, load: 0.\(Int.random(in: 10...60))")
        case "free":
            out("        total    used    free\nsram    512K     \(Int.random(in: 260...320))K    \(Int.random(in: 190...250))K\npsram   8192K    1210K   6982K")
        case "meminfo":
            out("internal free \(52_000 + Int.random(in: 0...6000)), largest DMA block 29696, min ever 31200, psram free 8380000\nstack headroom: loopTask=2380 embedlink=3312 embedlinkJob=5120 embedlinkAncs=2100 nimble_host=2600 btController=1500\n")
        case "top":
            let r = SystemSnapshot(sysReply: Message("ok", id: 0, sysReply(tasks: true)))
            var t = "up \(SysFormat.uptime(r.uptime))  cpu \(r.cpuMHz ?? 240) MHz  load \(r.coreLoad.map { SysFormat.percent($0) }.joined(separator: " "))\n"
            t += "TASK             CORE PRI S  STACK  CPU%\n"
            for k in r.tasks {
                func rj(_ v: String, _ w: Int) -> String { String(repeating: " ", count: max(0, w - v.count)) + v }
                t += k.name.padding(toLength: 17, withPad: " ", startingAt: 0) + rj(k.core.map(String.init) ?? "*", 4) + rj("\(k.priority ?? 0)", 4)
                    + " " + k.state + rj("\(k.stackFree ?? 0)", 7) + rj(String(format: "%.1f", k.cpu ?? 0), 6) + "\n"
            }
            out(t)
        case "whoami": out("root (there is only root)")
        case "uname": out("Bruce 1.x-embedlink esp32s3 xtensa FreeRTOS")
        case "sudo": out("nice try. you are already root.")
        case "reboot":
            out("rebooting…")
            after(0.3) { [weak self] in self?.simulateReboot() }
        default:
            out("\(cmd): command not found (try help)", code: 127)
        }
    }

    /// Fields of the device's `sys` reply (firmware el_sys.cpp), with plausible live numbers.
    func sysReply(tasks: Bool) -> [String: JSONValue] {
        let up = Int(Date().timeIntervalSince(bootTime))
        let busy = bruceRunning != nil || wdRunning
        let l0 = Double(Int.random(in: 4...14)) + (busy ? 30 : 0), l1 = Double(Int.random(in: 8...22)) + (busy ? 25 : 0)
        let used = files.values.reduce(0) { $0 + $1.count } + 1_100_000
        func task(_ n: String, _ c: Int, _ p: Int, _ st: String, _ stack: Int, _ cpu: Double) -> JSONValue {
            ["n": .string(n), "c": .int(c), "p": .int(p), "s": .string(st), "st": .int(stack), "cpu": .double(cpu)]
        }
        var r: [String: JSONValue] = [
            "up": .int(up), "screen": .string(bruceRunning ?? "Main Menu"), "batt": .int(battery),
            "cpu": ["mhz": 240, "load": [.double(l0), .double(l1)], "temp": .double(38.5 + Double(Int.random(in: 0...20)) / 10)],
            "ram": [
                "int": [.int(74_000 + Int.random(in: 0...6000)), .int(358_000)], "intMin": 40_200,
                "intBlk": 45_056, "dma": 45_056, "ps": [.int(8_120_000 + Int.random(in: 0...20000)), .int(8_386_000)], "blePs": 21_480,
            ],
            "fs": ["littlefs": [.int(used), .int(4_194_304)], "sd": .null],
            "link": [
                "state": "encrypted", "rssi": .int(linkRSSI ?? -60), "mtu": 247, "enc": true, "secs": .int(up),
                "tx": .int(up * 180), "rx": .int(up * 60), "txMsgs": .int(up), "rxMsgs": .int(up / 2), "txFail": 0,
                "itvl": 15.0, "lat": 0, "to": 4000, "phy": [2, 2], "dl": [251, 251],
            ],
            "svc": [
                ["n": "Phone link", "on": true, "d": "encrypted"],
                ["n": "Phone GPS", "on": .bool(gpsWanted)],
                ["n": "Wardriving", "on": .bool(wdRunning), "d": .string(wdRunning ? "WiFi, \(wdCount) found" : "")],
                ["n": "BT finder", "on": .bool(trackedMAC != nil)],
                ["n": "Visualizer", "on": false],
                ["n": "Find Phone", "on": .bool(ringing)],
                ["n": "Dim mode", "on": .bool(cfg["screen.off"]?.boolValue ?? false)],
                ["n": "Wi-Fi", "on": .bool(wdRunning)],
                ["n": "WebUI", "on": false],
                ["n": "Bluetooth (Bruce)", "on": false],
                ["n": "SD card", "on": false],
            ],
        ]
        if tasks {
            r["tasks"] = [
                task("IDLE1", 1, 0, "R", 1_380, 100 - l1), task("IDLE0", 0, 0, "Y", 1_390, 100 - l0),
                task("loopTask", 1, 1, "B", 2_380, l1 * 0.7), task("btController", 0, 23, "B", 1_500, l0 * 0.4),
                task("nimble_host", 0, 21, "B", 2_600, l0 * 0.3), task("embedlink", 0, 2, "B", 3_312, l0 * 0.2),
                task("embedlinkJob", 1, 1, "B", 5_120, busy ? 6 : 0.2), task("embedlinkAncs", 0, 1, "B", 2_100, 0.1),
                task("esp_timer", 0, 22, "B", 3_100, 0.4), task("ipc0", 0, 24, "B", 480, 0), task("ipc1", 1, 24, "B", 470, 0),
                task("sys_evt", -1, 20, "B", 760, 0), task("Tmr Svc", -1, 1, "B", 1_400, 0), task("serialcmds", 1, 1, "B", 2_900, 0.3),
            ]
        }
        return r
    }

    private func littlefsListing() -> String {
        var dirs: [String: [(String, Int)]] = [:]
        for (p, d) in files where p.hasPrefix("/littlefs/") {
            let comps = p.split(separator: "/")
            guard comps.count >= 3 else { continue }
            dirs[String(comps[1]), default: []].append((String(comps.last!), d.count))
        }
        return dirs.keys.sorted().map { d in
            "  \(d)/\n" + dirs[d]!.sorted { $0.0 < $1.0 }.map { "    " + $0.0.padding(toLength: 30, withPad: " ", startingAt: 0) + String(format: " %5d", $0.1) }.joined(separator: "\n")
        }.joined(separator: "\n")
    }
}
