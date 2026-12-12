import Foundation
import Network
import EmbedLinkCore

/// The T-Embed over a plain Lightning/USB-C <-> USB-C cable, no camera adapter (PROTOCOL.md "USB cable without
/// an adapter").
///
/// The T-Embed acts as the USB host, like a Mac, and opens a connection through Apple's usbmux to a port on the
/// iPhone's loopback, the same way Xcode and iproxy reach apps. We listen on 127.0.0.1 only (never on Wi-Fi),
/// and the JSON Lines stream travels as is. The listener keeps running in the background thanks to the silent
/// audio keep-alive.
@MainActor
final class MuxTransport: LinkTransport {
    static let port: UInt16 = 62790

    var onReceive: ((Data) -> Void)?
    var onState: ((TransportState) -> Void)?
    private(set) var state: TransportState = .idle {
        didSet { if state != oldValue { onState?(state) } }
    }
    var linkRSSI: Int? { nil }
    private(set) var lastDropReason: String?

    private var listener: NWListener?
    private var conn: NWConnection?
    private var wanted = false
    private var retry: Task<Void, Never>?

    func start() {
        wanted = true
        listen()
    }

    func stop() {
        wanted = false
        retry?.cancel()
        listener?.cancel()
        listener = nil
        drop(reason: nil)
    }

    func write(_ data: Data) {
        guard state == .ready, let conn else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    // MARK: Listener

    private func listen() {
        guard wanted, listener == nil else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
        guard let l = try? NWListener(using: params) else { scheduleRetry(); return }
        l.newConnectionHandler = { [weak self] c in
            Task { @MainActor in self?.accept(c) }
        }
        l.stateUpdateHandler = { [weak self] s in
            Task { @MainActor in
                guard let self else { return }
                switch s {
                case .failed, .cancelled:
                    if self.listener === l { self.listener = nil }
                    self.scheduleRetry()
                default: break
                }
            }
        }
        listener = l
        l.start(queue: .main)
    }

    private func scheduleRetry() {
        guard wanted else { return }
        retry?.cancel()
        retry = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.listen()
        }
    }

    // MARK: Connection (one at a time: a new one from the T-Embed replaces the old)

    private func accept(_ c: NWConnection) {
        conn?.cancel()
        conn = c
        state = .connecting
        c.stateUpdateHandler = { [weak self] s in
            Task { @MainActor in
                guard let self, self.conn === c else { return }
                switch s {
                case .ready:
                    self.lastDropReason = nil
                    self.state = .ready
                    self.receive(on: c)
                case .failed(let e):
                    self.drop(reason: "USB cable: \(e.localizedDescription)")
                case .cancelled:
                    self.drop(reason: "USB cable unplugged")
                default: break
                }
            }
        }
        c.start(queue: .main)
    }

    private func receive(on c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            Task { @MainActor in
                guard let self, self.conn === c else { return }
                if let data, !data.isEmpty { self.onReceive?(data) }
                if done || err != nil {
                    self.drop(reason: "USB cable unplugged")
                } else {
                    self.receive(on: c)
                }
            }
        }
    }

    private func drop(reason: String?) {
        if let reason, state == .ready { lastDropReason = reason }
        conn?.cancel()
        conn = nil
        state = .idle
    }
}
