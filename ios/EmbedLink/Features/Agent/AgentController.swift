import Foundation
import Network
import Observation
import UIKit
import UserNotifications
import EmbedLinkCore

/// Agent tab: boots the embedded Debian (LinuxKit) on Start. Debian's init starts `embedlink-agentd`, which signs
/// in to Claude and runs Claude Code as a Remote Control server: the user talks to it from the Claude app while
/// EmbedLink stays alive in the background (silent-audio keep-alive). No terminal. `lilygo` reaches the T-Embed
/// through the loopback bridge below. App ⇄ daemon: files in Documents/.agent (see `AgentWorkspace`).
@MainActor
@Observable
final class AgentController {
    enum Phase: Equatable {
        case asleep                          // never started, or stopped
        case booting                         // unpacking / booting Debian, daemon not reporting yet
        case starting(String)                // daemon: installing / starting Claude
        case login(URL?, String)             // sign-in link + optional hint (bad code)
        case checking                        // code sent, waiting for Claude
        case running(URL?)                   // Remote Control is up (session link when printed)
        case failed(String)
    }

    private(set) var phase: Phase = .asleep {
        didSet { phaseChanged(from: oldValue) }
    }
    /// v0.11 progress: when the current wake-up stage began (the percentage follows typical times inside it).
    private(set) var stageSince = Date()
    private(set) var bootWasFirst = false

    var stage: AgentProgress.Stage? {
        switch phase {
        case .asleep, .failed: return nil
        case .booting: return .booting(firstStart: bootWasFirst)
        case .starting(let m): return AgentProgress.startingStage(message: m)
        case .login: return .waitingForSignIn
        case .checking: return .checking
        case .running: return .running
        }
    }

    private func phaseChanged(from old: Phase) {
        let oldStage: AgentProgress.Stage? = {
            switch old {
            case .asleep, .failed: return nil
            case .booting: return .booting(firstStart: bootWasFirst)
            case .starting(let m): return AgentProgress.startingStage(message: m)
            case .login: return .waitingForSignIn
            case .checking: return .checking
            case .running: return .running
            }
        }()
        if oldStage != stage { stageSince = Date() }
        switch phase {
        case .running: if case .running = old {} else { notify("Claude is ready", "Open the Claude app and pick “\(Self.sessionName)”.") }
        case .login: if case .login = old {} else { notify("Claude needs you", "Sign in once to finish waking Claude up.") }
        case .failed(let m): notify("Claude couldn't wake up", m)
        default: break
        }
    }

    /// A local notification, so you hear about it with EmbedLink in the background.
    private func notify(_ title: String, _ body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "agent-\(title)", content: c, trigger: nil))
    }
    private(set) var startedAt: Date?
    private(set) var bridgePort: UInt16 = 0

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private let bridge = AgentBridgeServer()
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var lastStatus: AgentDaemonStatus?
    @ObservationIgnored let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    /// PID 1 of Debian (rootfs overlay, see ios/Agent/overlay): starts embedlink-agentd, then the real init.
    static let bootCommand = ["/usr/local/bin/embedlink-init"]
    /// What the Agent page's Terminal runs: the agent's logs live, Ctrl-C for a shell (rootfs overlay).
    static let terminalCommand = ["/usr/local/bin/embedlink-console"]

    /// Debian is up, so the terminal can be opened.
    var terminalReady: Bool { LKHost.shared.state == .running }

    /// Everything the Log sheet shows: works even when Debian never booted.
    func logReport() -> String {
        let host: String = {
            switch LKHost.shared.state {
            case .idle: return "not started"
            case .preparing: return LKHost.shared.rootInstalled ? "booting" : "unpacking Debian (first start)"
            case .running: return "running"
            case .failed: return "failed: \(LKHost.shared.errorMessage ?? "unknown error")"
            @unknown default: return "unknown"
            }
        }()
        var out = "EmbedLink agent log · \(Date().formatted(date: .abbreviated, time: .standard))\n"
        out += "Debian: \(host)\n"
        out += "Image in app: \(LKHost.shared.bundleHasRoot ? "yes" : "NO") · unpacked: \(LKHost.shared.rootInstalled ? "yes" : "no")\n"
        out += "App phase: \(phase)\n"
        out += "T-Embed bridge port: \(bridgePort == 0 ? "not started" : String(bridgePort))\n"
        let dir = docs.appendingPathComponent(".agent", isDirectory: true)
        for name in ["state.json", "agentd.log", "login.log", "claude.log"] {
            let url = dir.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else {
                out += "\n── \(name): (none yet)\n"
                continue
            }
            let text = String(decoding: data.suffix(24 * 1024), as: UTF8.self)
            out += "\n── \(name)\n" + AgentController.stripANSI(text) + "\n"
        }
        return out
    }

    /// claude.log comes from a pseudo-terminal: drop colour/cursor escapes and carriage returns for plain text.
    nonisolated static func stripANSI(_ s: String) -> String {
        var out = ""
        var it = s.unicodeScalars.makeIterator()
        while let c = it.next() {
            if c == "\u{1B}" {
                guard let n = it.next() else { break }
                if n == "[" { while let x = it.next(), !(x.value >= 0x40 && x.value <= 0x7E) {} }
                else if n == "]" { while let x = it.next(), x != "\u{07}" && x != "\u{1B}" {} }
                continue
            }
            if c == "\r" { continue }
            out.unicodeScalars.append(c)
        }
        return out
    }
    /// Name of the session in the Claude app (embedlink-agentd passes it to `claude remote-control --name`).
    static let sessionName = "T-Embed agent"

    var canRun: Bool { LKHost.shared.bundleHasRoot || LKHost.shared.rootInstalled }
    var firstStart: Bool { !LKHost.shared.rootInstalled }
    var claudeMDURL: URL { AgentWorkspace.claudeMD(in: docs) }
    var isAwake: Bool {
        switch phase {
        case .asleep, .failed: false
        default: true
        }
    }

    /// Start (or Try again): boot Debian once per app launch, then ask the daemon to run Claude.
    func start() {
        guard let model else { return }
        if case .booting = phase { return }
        startedAt = Date()
        bootWasFirst = firstStart
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        AgentWorkspace.installClaudeMD(in: docs)
        model.setAgentAwake(true)
        if LKHost.shared.state == .running {
            phase = .starting("Waking Claude up…")
            request(run: true)
            watch()
            return
        }
        phase = .booting
        AgentWorkspace.resetDaemonFiles(in: docs)
        request(run: true)
        bridge.start(model: model, docs: docs) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.fail("The T-Embed bridge couldn't start: \(error.localizedDescription)")
            case .success(let port):
                self.bridgePort = port
                LKHost.shared.terminalCommand = Self.terminalCommand
                LKHost.shared.start(withBootCommand: Self.bootCommand) { error in
                    if let error { return self.fail(error) }
                    model.logActivity("Agent woke up")
                    self.watch()
                }
            }
        }
    }

    /// Put Claude to sleep (Debian keeps running; Start again is quick).
    func stop() {
        request(run: false)
        phase = .asleep
        startedAt = nil
        model?.setAgentAwake(false)
        model?.logActivity("Agent went to sleep")
    }

    func submitLoginCode(_ code: String) {
        do {
            try AgentWorkspace.submitLoginCode(code, in: docs)
            phase = .checking
        } catch {
            phase = .failed("Couldn't hand the code to Claude: \(error.localizedDescription)")
        }
    }

    /// App became active again: the network (and its DNS servers) may have changed.
    func appBecameActive() {
        if LKHost.shared.state == .running { LKHost.shared.refreshNetwork() }
    }

    func resetClaudeMD() { AgentWorkspace.installClaudeMD(in: docs, overwrite: true) }

    private func request(run: Bool) {
        try? AgentWorkspace.request(run: run, in: docs)
    }

    private func fail(_ message: String) {
        phase = .failed(message)
        model?.setAgentAwake(false)
    }

    /// Follows Documents/.agent/state.json (written by embedlink-agentd) twice a second.
    private func watch() {
        guard watcher == nil else { return }
        watcher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func poll() {
        guard let st = AgentWorkspace.readStatus(in: docs), st != lastStatus else { return }
        lastStatus = st
        // Our own Stop already shows asleep; a "stopped" before the daemon picked up Start is stale.
        if case .asleep = phase { return }
        switch st.state {
        case .stopped:
            if case .booting = phase { return } // daemon's first line; our "run" request is next
            if case .starting = phase { return }
            phase = .asleep
            model?.setAgentAwake(false)
        case .starting: phase = .starting(st.message.isEmpty ? "Waking Claude up…" : st.message)
        case .login: phase = .login(st.link, st.message)
        case .checking: phase = .checking
        case .running:
            if case .running = phase {} else { model?.logActivity("Agent is on: open the Claude app") }
            phase = .running(st.link)
        case .error: fail(st.message.isEmpty ? "Claude stopped." : st.message)
        }
    }
}

/// HTTP/1.1 on 127.0.0.1 (random port, bearer token) for `lilygo` in Debian. Parsing and routing live in
/// EmbedLinkCore (`AgentHTTP`, `AppModel.agentRun`), tested on Linux.
@MainActor
final class AgentBridgeServer {
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var token = ""
    private weak var model: AppModel?
    private var docs: URL?

    func start(model: AppModel, docs: URL, completion: @escaping @MainActor (Result<UInt16, Error>) -> Void) {
        self.model = model
        self.docs = docs
        if listener != nil, port != 0 {
            completion(.success(port))
            return
        }
        token = AgentWorkspace.makeToken()
        let params = NWParameters.tcp
        params.acceptLocalOnly = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener: NWListener
        do {
            listener = try NWListener(using: params)
        } catch {
            completion(.failure(error))
            return
        }
        var reported = false
        listener.stateUpdateHandler = { [weak self] st in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch st {
                case .ready:
                    guard !reported, let p = listener.port?.rawValue else { return }
                    reported = true
                    self.port = p
                    do {
                        try AgentWorkspace.writeBridgeEnv(in: docs, port: p, token: self.token)
                        completion(.success(p))
                    } catch {
                        completion(.failure(error))
                    }
                case .failed(let error):
                    self.listener?.cancel()
                    self.listener = nil
                    self.port = 0
                    if !reported {
                        reported = true
                        completion(.failure(error))
                    }
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            MainActor.assumeIsolated { self?.serve(conn) }
        }
        self.listener = listener
        listener.start(queue: .main)
    }

    private func serve(_ conn: NWConnection) {
        conn.start(queue: .main)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else {
                    conn.cancel()
                    return
                }
                var buf = buffer
                if let data { buf.append(data) }
                let request: AgentHTTPRequest?
                do {
                    request = try AgentHTTPRequest.parse(buf)
                } catch {
                    self.reply(conn, AgentHTTP.response(status: error as? AgentHTTPError == .tooLarge ? 413 : 400, text: "bad request\n"))
                    return
                }
                guard let request else {
                    if done || error != nil { conn.cancel() } else { self.receive(conn, buffer: buf) }
                    return
                }
                let token = self.token
                let model = self.model
                Task { @MainActor in
                    let response = await AgentHTTP.handle(request, token: token) { args in
                        guard let model else { return AgentReply(1, "EmbedLink isn't ready yet") }
                        return await model.agentRun(args)
                    }
                    self.reply(conn, response)
                }
            }
        }
    }

    private func reply(_ conn: NWConnection, _ data: Data) {
        conn.send(content: data, isComplete: true, completion: .contentProcessed { _ in conn.cancel() })
    }
}
