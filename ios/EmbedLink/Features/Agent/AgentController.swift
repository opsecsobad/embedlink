import Foundation
import Network
import Observation
import UIKit
import EmbedLinkCore

/// Agent tab state: boots the embedded Debian (LinuxKit) on Start and serves `lilygo` on 127.0.0.1.
@MainActor
@Observable
final class AgentController {
    enum State: Equatable { case idle, preparing, running, failed(String) }

    private(set) var state: State = .idle
    /// The terminal covers the whole screen (tab bar hidden).
    var fullScreen = false
    private(set) var startedAt: Date?
    private(set) var bridgePort: UInt16 = 0

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private let bridge = AgentBridgeServer()
    @ObservationIgnored let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    /// Command each terminal session runs (shipped in the rootfs overlay, see ios/Agent/overlay).
    static let launchCommand = ["/usr/local/bin/embedlink-agent"]

    var debianInstalled: Bool { LKHost.shared.rootInstalled }
    var canRun: Bool { LKHost.shared.bundleHasRoot || LKHost.shared.rootInstalled }
    var claudeMDURL: URL { AgentWorkspace.claudeMD(in: docs) }

    func start() {
        guard let model else { return }
        switch state {
        case .running:
            fullScreen = true
            return
        case .preparing:
            return
        default: break
        }
        state = .preparing
        startedAt = Date()
        AgentWorkspace.installClaudeMD(in: docs)
        // Keep the phone awake and the app alive while the agent works (Debian is interpreted: long tasks).
        UIApplication.shared.isIdleTimerDisabled = true
        bridge.start(model: model, docs: docs) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.state = .failed("The lilygo bridge couldn't start: \(error.localizedDescription)")
                UIApplication.shared.isIdleTimerDisabled = false
            case .success(let port):
                self.bridgePort = port
                LKHost.shared.start(withLaunchCommand: Self.launchCommand) { error in
                    if let error {
                        self.state = .failed(error)
                        UIApplication.shared.isIdleTimerDisabled = false
                        return
                    }
                    self.state = .running
                    self.fullScreen = true
                    model.logActivity("Agent started")
                }
            }
        }
    }

    /// Back from the full-screen terminal to the Agent landing page (Debian keeps running).
    func minimize() { fullScreen = false }

    /// App became active again: the network (and its DNS servers) may have changed.
    func appBecameActive() {
        if state == .running { LKHost.shared.refreshNetwork() }
    }

    func resetClaudeMD() { AgentWorkspace.installClaudeMD(in: docs, overwrite: true) }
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
