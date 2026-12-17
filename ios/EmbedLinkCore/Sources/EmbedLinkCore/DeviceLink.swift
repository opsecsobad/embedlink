import Foundation

// MARK: - Transport abstraction

public enum TransportState: Equatable, Sendable {
    case idle
    case unavailable(String)  // Bluetooth off / unauthorized
    case scanning
    case connecting
    case ready  // subscribed to TX, can write

    public var isReady: Bool { self == .ready }
}

extension LinkTransport {
    public var lastDropReason: String? { nil }
}

/// A byte pipe to the T-Embed. `BLETransport` (CoreBluetooth, app target) and
/// `MockPeripheral` (simulated device, this package) implement it.
/// All calls and callbacks happen on the main actor.
@MainActor
public protocol LinkTransport: AnyObject {
    var onReceive: ((Data) -> Void)? { get set }
    var onState: ((TransportState) -> Void)? { get set }
    var state: TransportState { get }
    /// Latest link RSSI if known.
    var linkRSSI: Int? { get }
    /// Begin scanning/connecting; keeps reconnecting until `stop()`.
    func start()
    /// Disconnect and stop reconnecting.
    func stop()
    /// Why the last connection dropped (CoreBluetooth's error, e.g. "connection timed out"), if known.
    var lastDropReason: String? { get }
    /// Queue bytes for the device (the transport splits into ATT-sized writes).
    func write(_ data: Data)
}

/// Serves the device's requests for phone storage (`iphone:` paths, `ir.get`; §5, §8).
@MainActor
public protocol PhoneFileServer: AnyObject {
    func list(path: String) -> [RemoteFileInfo]?
    func read(path: String) -> Data?
    func write(path: String, data: Data) -> Bool
    func remove(path: String) -> Bool
    func irSignal(file: String, button: String) -> IRSignal?
}

public enum LogDirection: String, Sendable { case toDevice = "→", fromDevice = "←", note = "·" }

// MARK: - DeviceLink

/// The protocol client: framing, request ids, replies, streams, file transfer, and the
/// phone-as-server side. One instance per transport.
@MainActor
public final class DeviceLink {
    public let transport: LinkTransport
    public var onEvent: ((DeviceEvent) -> Void)?
    public var onState: ((TransportState) -> Void)?
    public var onLog: ((LogDirection, String) -> Void)?
    public weak var phoneFiles: PhoneFileServer?
    /// v0.14: `ota.ack` flow control for `sendFirmware` (set while a firmware update is being sent).
    var otaAckHandler: ((Message) -> Void)?

    private var framer = LineFramer(maxLineBytes: EmbedLinkProtocol.maxIncomingLineBytes)
    private var nextID = 1
    private var pending: [Int: Pending] = [:]
    /// Requests whose traffic stays out of the link log (1 Hz system-monitor polling).
    private var quietIDs: Set<Int> = []
    private var deviceUploads: [Int: DeviceUpload] = [:]
    private var watchdog: Task<Void, Never>?

    /// Device-originated message types we understand (anything else with an `id` gets `unknown_type`).
    static let knownEvents: Set<String> = [
        "status", "cap", "adv", "rssi", "alarm", "leash", "fakecall", "viz", "gps.want", "wd.net", "wd.state",
        "portal.cred", "portal.state", "link.limited", "cfg",
        "bt.track.stop", "viz.f", "prompt", "scr.f", "scr.d", "findme", "rfchat", "nfcx",
    ]

    private final class Pending {
        let terminal: Set<String>
        var idleTimeout: TimeInterval
        var deadline: Date
        var continuation: CheckedContinuation<Message, Error>?
        var onStream: ((Message) -> Void)?
        init(terminal: Set<String>, timeout: TimeInterval, continuation: CheckedContinuation<Message, Error>, onStream: ((Message) -> Void)?) {
            self.terminal = terminal
            idleTimeout = timeout
            deadline = Date().addingTimeInterval(timeout)
            self.continuation = continuation
            self.onStream = onStream
        }
    }

    private struct DeviceUpload {
        var path: String
        var size: Int
        var crc: UInt32?
        var data = Data()
        var nextSeq = 0
    }

    public init(transport: LinkTransport) {
        self.transport = transport
        transport.onReceive = { [weak self] data in self?.receive(data) }
        transport.onState = { [weak self] st in self?.stateChanged(st) }
    }

    public var isReady: Bool { transport.state.isReady }

    public func start() { transport.start() }

    public func stop() {
        transport.stop()
        failAll(.notConnected)
    }

    public func makeID() -> Int {
        defer { nextID = nextID >= 999_999 ? 1 : nextID + 1 }
        return nextID
    }

    // MARK: sending

    /// Fire-and-forget.
    public func send(_ m: Message) {
        guard transport.state.isReady else {
            onLog?(.note, "dropped (not connected): \(m.type)")
            return
        }
        if m.type != "ota.chunk" && !(m.id.map(quietIDs.contains) ?? false) { onLog?(.toDevice, m.json) }
        transport.write(m.line)
    }

    /// Sends `m` (which must carry an `id`) and waits for a terminal reply with that id.
    /// `err` always terminates by throwing `LinkError.remote`. Non-terminal messages with the
    /// same id go to `onStream`, and each one extends the idle timeout.
    @discardableResult
    public func request(_ m: Message, terminal: Set<String> = ["ok"], timeout: TimeInterval = 5, quiet: Bool = false,
                        onStream: ((Message) -> Void)? = nil) async throws -> Message {
        guard let id = m.id else { throw LinkError.badReply("request without id") }
        guard transport.state.isReady else { throw LinkError.notConnected }
        if quiet { quietIDs.insert(id) }  // polling traffic stays out of the link log
        defer { if quiet { quietIDs.remove(id) } }
        return try await withCheckedThrowingContinuation { cont in
            pending[id]?.continuation?.resume(throwing: LinkError.cancelled)
            pending[id] = Pending(terminal: terminal, timeout: timeout, continuation: cont, onStream: onStream)
            ensureWatchdog()
            send(m)
        }
    }

    /// Convenience: build with a fresh id.
    @discardableResult
    public func request(terminal: Set<String> = ["ok"], timeout: TimeInterval = 5, _ build: (Int) -> Message) async throws -> Message {
        try await request(build(makeID()), terminal: terminal, timeout: timeout)
    }

    // MARK: high-level operations

    public func hello() async throws -> DeviceInfo {
        let r = try await request(Outgoing.hello(id: makeID()), timeout: 6)
        return DeviceInfo(helloReply: r)
    }

    /// System monitor snapshot (`sys`, PROTOCOL proposals). Older firmware throws `.remote(code: "unknown_type")`.
    public func systemInfo(tasks: Bool = true) async throws -> SystemSnapshot {
        let id = makeID()
        quietIDs.insert(id)
        defer { quietIDs.remove(id) }
        let r = try await request(Message("sys", id: id, ["tasks": .bool(tasks)]), timeout: 4)
        return SystemSnapshot(sysReply: r)
    }

    /// Runs a shell line; streams `sh.out` data; returns the exit code from `sh.end`.
    public func shell(_ line: String, timeout: TimeInterval = 15, onOutput: @escaping (String) -> Void) async throws -> Int {
        let r = try await request(Outgoing.shell(id: makeID(), line: line), terminal: ["sh.end"], timeout: timeout) { m in
            if m.type == "sh.out", let d = m.string("data") { onOutput(d) }
        }
        return r.int("code") ?? 0
    }

    public func list(path: String) async throws -> [RemoteFileInfo] {
        let r = try await request(Outgoing.fsLs(id: makeID(), path: path), timeout: 6)
        return RemoteFileInfo.list(from: r)
    }

    /// Upload (§8): `fs.put` → ok, `fs.chunk`×n, `fs.end` → ok / err crc.
    public func putFile(path: String, data: Data, progress: ((Double) -> Void)? = nil) async throws {
        let limit = path.hasPrefix(AppModel.dropDir + "/") ? EmbedLinkProtocol.maxDropBytes : EmbedLinkProtocol.maxFileBytes
        guard data.count <= limit else { throw LinkError.tooBig }
        let id = makeID()
        let crc = CRC32.hex(data)
        try await request(Outgoing.fsPut(id: id, path: path, size: data.count, crc: crc), timeout: 6)
        let n = EmbedLinkProtocol.chunkRawBytes
        var seq = 0
        var off = 0
        while off < data.count {
            guard transport.state.isReady else { throw LinkError.notConnected }
            let end = min(off + n, data.count)
            send(Outgoing.fsChunk(id: id, seq: seq, bytes: data.subdata(in: off..<end)))
            seq += 1
            off = end
            if seq % 16 == 0 {
                progress?(Double(off) / Double(max(1, data.count)))
                await Task.yield()
            }
        }
        progress?(1)
        try await request(Outgoing.fsEnd(id: id, crc: crc), timeout: 15)
    }

    /// Download (§8): `fs.get` → `fs.chunk`×n → `fs.end` (with crc32).
    public func getFile(path: String) async throws -> Data {
        var chunks: [Int: Data] = [:]
        var bad = false
        let end = try await request(Outgoing.fsGet(id: makeID(), path: path), terminal: ["fs.end"], timeout: 8) { m in
            guard m.type == "fs.chunk" else { return }
            if let seq = m.int("seq"), let b = m.string("b64"), let d = Data(base64Encoded: b) {
                chunks[seq] = d
            } else {
                bad = true
            }
        }
        if bad { throw LinkError.badReply("bad chunk") }
        var out = Data()
        for k in chunks.keys.sorted() { out.append(chunks[k]!) }
        if let want = CRC32.parse(end["crc32"]), want != CRC32.checksum(out) { throw LinkError.crcMismatch }
        return out
    }

    public func remove(path: String) async throws {
        try await request(Outgoing.fsRm(id: makeID(), path: path), timeout: 6)
    }

    // MARK: receiving

    private func stateChanged(_ st: TransportState) {
        if !st.isReady {
            framer.reset()
            deviceUploads.removeAll()
            failAll(.notConnected)
        }
        onState?(st)
    }

    func receive(_ data: Data) {
        for out in framer.feed(data) {
            switch out {
            case .line(let l): handle(line: l)
            case .overflow(let n): onLog?(.note, "dropped over-long line (\(n) B)")
            }
        }
    }

    private func handle(line: String) {
        let m: Message
        do { m = try Message.parse(line: line) } catch {
            onLog?(.note, "bad line: \(error)")
            return
        }
        if m.type == "ota.ack" {  // v0.14: firmware update flow control, never logged (thousands per update)
            otaAckHandler?(m)
            return
        }
        if m.type != "viz.f" && m.type != "scr.f" && m.type != "scr.d" && m.type != "rssi" && !(m.id.map(quietIDs.contains) ?? false) { onLog?(.fromDevice, m.json) }
        let id = m.id

        switch m.type {
        case "ok", "err":
            guard let id, let p = pending[id] else { return }
            if m.type == "err" {
                finish(id, throwing: .remote(code: m.string("code") ?? "err", msg: m.string("msg") ?? ""))
            } else if p.terminal.contains("ok") {
                finish(id, with: m)
            } else {
                p.deadline = Date().addingTimeInterval(p.idleTimeout)  // an ack, keep waiting
            }
            return

        case "fs.chunk", "fs.end":
            if let id, deviceUploads[id] != nil {
                handleDeviceUpload(m, id: id)
                return
            }

        case "fs.ls", "fs.get", "fs.put", "fs.rm", "ir.get":
            if let id, pending[id] == nil {
                serve(m, id: id)
                return
            }

        default: break
        }

        if let id, let p = pending[id] {
            if p.terminal.contains(m.type) {
                finish(id, with: m)
            } else {
                p.deadline = Date().addingTimeInterval(p.idleTimeout)
                p.onStream?(m)
            }
            if m.type == "cap" { onEvent?(.capture(Capture(message: m))) }
            return
        }

        if Self.knownEvents.contains(m.type) || ["sh.out", "sh.end", "fs.chunk", "fs.end"].contains(m.type) {
            if Self.knownEvents.contains(m.type) { onEvent?(DeviceEvent.from(m)) }
        } else if id != nil {
            send(Outgoing.err(id: id, code: "unknown_type", msg: m.type))
        } else {
            onEvent?(.other(m))
        }
    }

    private func finish(_ id: Int, with m: Message) {
        guard let p = pending.removeValue(forKey: id) else { return }
        p.continuation?.resume(returning: m)
        p.continuation = nil
    }

    private func finish(_ id: Int, throwing e: LinkError) {
        guard let p = pending.removeValue(forKey: id) else { return }
        p.continuation?.resume(throwing: e)
        p.continuation = nil
    }

    private func failAll(_ e: LinkError) {
        for id in Array(pending.keys) { finish(id, throwing: e) }
    }

    private func ensureWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self else { return }
                let now = Date()
                for (id, p) in self.pending where p.deadline < now {
                    self.finish(id, throwing: .timeout)
                }
                if self.pending.isEmpty {
                    self.watchdog = nil
                    return
                }
            }
        }
    }

    // MARK: phone-as-server (device browsing / saving to iphone:)

    private func serve(_ m: Message, id: Int) {
        guard let server = phoneFiles else {
            send(Outgoing.err(id: id, code: "no_file", msg: "phone storage unavailable"))
            return
        }
        switch m.type {
        case "fs.ls":
            if let files = server.list(path: m.string("path") ?? "") {
                send(Outgoing.ok(id: id, ["files": .array(files.map(\.json))]))
            } else {
                send(Outgoing.err(id: id, code: "no_file", msg: m.string("path") ?? ""))
            }
        case "fs.get":
            guard let data = server.read(path: m.string("path") ?? "") else {
                send(Outgoing.err(id: id, code: "no_file", msg: m.string("path") ?? ""))
                return
            }
            guard data.count <= EmbedLinkProtocol.maxFileBytes else {
                send(Outgoing.err(id: id, code: "too_big"))
                return
            }
            let n = EmbedLinkProtocol.chunkRawBytes
            var seq = 0, off = 0
            while off < data.count {
                let e = min(off + n, data.count)
                send(Outgoing.fsChunk(id: id, seq: seq, bytes: data.subdata(in: off..<e)))
                seq += 1
                off = e
            }
            send(Outgoing.fsEnd(id: id, crc: CRC32.hex(data)))
        case "fs.put":
            let size = m.int("size") ?? 0
            guard size <= EmbedLinkProtocol.maxFileBytes else {
                send(Outgoing.err(id: id, code: "too_big"))
                return
            }
            guard let path = m.string("path"), FileStore.resolvePhonePath(path) != nil else {
                send(Outgoing.err(id: id, code: "bad_args", msg: "path"))
                return
            }
            deviceUploads[id] = DeviceUpload(path: path, size: size, crc: CRC32.parse(m["crc32"]))
            send(Outgoing.ok(id: id))
        case "fs.rm":
            if server.remove(path: m.string("path") ?? "") {
                send(Outgoing.ok(id: id))
            } else {
                send(Outgoing.err(id: id, code: "no_file"))
            }
        case "ir.get":
            guard let sig = server.irSignal(file: m.string("file") ?? "", button: m.string("button") ?? "") else {
                send(Outgoing.err(id: id, code: "no_file", msg: "\(m.string("file") ?? "") / \(m.string("button") ?? "")"))
                return
            }
            var f = Outgoing.irTx(id: id, signal: sig).fields
            f["t"] = .string("ok")
            f["name"] = .string(sig.name)
            send(Message(fields: f))
        default:
            send(Outgoing.err(id: id, code: "unknown_type", msg: m.type))
        }
    }

    private func handleDeviceUpload(_ m: Message, id: Int) {
        guard var up = deviceUploads[id] else { return }
        if m.type == "fs.chunk" {
            guard let b = m.string("b64"), let d = Data(base64Encoded: b) else {
                deviceUploads[id] = nil
                send(Outgoing.err(id: id, code: "bad_args", msg: "b64"))
                return
            }
            up.data.append(d)
            up.nextSeq += 1
            if up.data.count > EmbedLinkProtocol.maxFileBytes {
                deviceUploads[id] = nil
                send(Outgoing.err(id: id, code: "too_big"))
                return
            }
            deviceUploads[id] = up
            return
        }
        // fs.end
        deviceUploads[id] = nil
        let want = CRC32.parse(m["crc32"]) ?? up.crc
        if let want, want != CRC32.checksum(up.data) {
            send(Outgoing.err(id: id, code: "crc"))
            return
        }
        if phoneFiles?.write(path: up.path, data: up.data) == true {
            send(Outgoing.ok(id: id))
        } else {
            send(Outgoing.err(id: id, code: "denied"))
        }
    }
}
