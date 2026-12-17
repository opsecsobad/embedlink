import Foundation

// v0.14 RF Chat: text chat between two T-Embeds over the CC1101 (firmware module modules/rf/rfchat).
// The T-Embed does the radio, encryption and acks; the phone types, shows and keeps the history.

public struct RFChatMessage: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable { case sending, delivered, failed, received }
    public let id: UUID
    public var mid: Int?        // device message id (own messages)
    public var from: String
    public var text: String
    public var mine: Bool
    public var status: Status
    public var date: Date
    public var rssi: Int?

    public init(mid: Int?, from: String, text: String, mine: Bool, status: Status, date: Date = Date(), rssi: Int? = nil) {
        id = UUID()
        self.mid = mid
        self.from = from
        self.text = text
        self.mine = mine
        self.status = status
        self.date = date
        self.rssi = rssi
    }
}

public struct RFChatPeer: Equatable, Sendable {
    public var name: String
    public var rssi: Int
}

public struct RFChatState: Equatable, Sendable {
    public var open = false
    public var name = ""
    public var freq = 433.92
    public var keySet = false
    public var peers: [RFChatPeer] = []
    public var messages: [RFChatMessage] = []
    public var supported = false
}

extension AppModel {
    public var rfChatSupported: Bool { deviceInfo?.caps.contains("rfchat") ?? false }

    public func refreshRFChat() async {
        guard let link = requireLink(), rfChatSupported else { return }
        guard let r = try? await link.request(Message("rfchat.state", id: link.makeID()), timeout: 4) else { return }
        rfChat.supported = true
        rfChat.open = r.bool("open") ?? false
        rfChat.name = r.string("name") ?? rfChat.name
        rfChat.freq = r.double("freq") ?? rfChat.freq
        rfChat.keySet = r.bool("key") ?? false
        rfChat.peers = (r["peers"]?.arrayValue ?? []).compactMap { p in
            guard let n = p["name"]?.stringValue else { return nil }
            return RFChatPeer(name: n, rssi: p["rssi"]?.intValue ?? 0)
        }
    }

    /// Opens RF > Chat > Open chat on the T-Embed (the radio only runs while that screen is open).
    public func openRFChat() async {
        guard let link = requireLink() else { return }
        do {
            try await link.request(Message("rfchat.open", id: link.makeID()), timeout: 20)
            rfChat.open = true
        } catch {
            showToast("Couldn't open the chat: \(error)")
        }
    }

    public func configureRFChat(name: String?, key: String?, freq: Double?) async {
        guard let link = requireLink() else { return }
        var f: [String: JSONValue] = [:]
        if let name, !name.isEmpty { f["name"] = .string(name) }
        if let key, !key.isEmpty { f["key"] = .string(key) }
        if let freq { f["freq"] = .double(freq) }
        _ = try? await link.request(Message("rfchat.cfg", id: link.makeID(), f), timeout: 4)
        await refreshRFChat()
    }

    @discardableResult
    public func sendRFChat(_ text: String) async -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let link = requireLink() else { return false }
        do {
            let r = try await link.request(Message("rfchat.send", id: link.makeID(), ["text": .string(String(t.prefix(160)))]), timeout: 5)
            if let mid = r.int("mid"), !rfChat.messages.contains(where: { $0.mid == mid && $0.mine }) {
                appendRFChat(RFChatMessage(mid: mid, from: rfChat.name, text: String(t.prefix(160)), mine: true, status: .sending))
            }
            return true
        } catch LinkError.remote(let code, _) where code == "closed" {
            rfChat.open = false
            showToast("Open the chat on the T-Embed first")
        } catch {
            showToast("Not sent: \(error)")
        }
        return false
    }

    public func clearRFChatHistory() {
        rfChat.messages = []
    }

    func appendRFChat(_ m: RFChatMessage) {
        rfChat.messages.append(m)
        if rfChat.messages.count > 300 { rfChat.messages.removeFirst(rfChat.messages.count - 300) }
    }

    func handleRFChatEvent(_ m: Message) {
        let mid = m.int("mid")
        let from = m.string("from") ?? "?"
        switch m.string("ev") ?? "" {
        case "rx":
            appendRFChat(RFChatMessage(mid: nil, from: from, text: m.string("text") ?? "", mine: false, status: .received, rssi: m.int("rssi")))
            if !rfChat.peers.contains(where: { $0.name == from }) { rfChat.peers.append(RFChatPeer(name: from, rssi: m.int("rssi") ?? 0)) }
        case "tx":
            if let mid, !rfChat.messages.contains(where: { $0.mid == mid && $0.mine }) {
                appendRFChat(RFChatMessage(mid: mid, from: from, text: m.string("text") ?? "", mine: true, status: .sending))
            }
        case "ok", "fail":
            if let mid, let i = rfChat.messages.lastIndex(where: { $0.mid == mid && $0.mine }) {
                rfChat.messages[i].status = m.string("ev") == "ok" ? .delivered : .failed
            }
        case "peer":
            if let i = rfChat.peers.firstIndex(where: { $0.name == from }) { rfChat.peers[i].rssi = m.int("rssi") ?? 0 }
            else { rfChat.peers.append(RFChatPeer(name: from, rssi: m.int("rssi") ?? 0)) }
        case "open":
            rfChat.open = true
        case "close":
            rfChat.open = false
            for i in rfChat.messages.indices where rfChat.messages[i].status == .sending { rfChat.messages[i].status = .failed }
        default: break
        }
    }
}
