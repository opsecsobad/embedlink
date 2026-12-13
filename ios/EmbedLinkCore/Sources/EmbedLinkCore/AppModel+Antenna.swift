import Foundation

// v0.13 antenna mode: over the cable the T-Embed runs every feature for the phone (its screen shows a pixel scene);
// over Bluetooth the app only offers what runs beside the link (FeatureAccess).
extension AppModel {
    /// The link the phone uses right now.
    public var linkKind: LinkKind {
        guard isConnected else { return .none }
        return linkMedium == .usb || useSimulator ? .cable : .bluetooth  // the simulator demos everything
    }

    public func allows(_ tile: FeatureAccess.Tile) -> Bool { FeatureAccess.allows(tile, on: linkKind) }
    public func allows(_ path: [String]) -> Bool { FeatureAccess.allows(path, on: linkKind) }

    /// Polls the text the running feature shows (`scr.text`); unchanged screens cost a tiny reply.
    public func refreshFeatureText() async {
        guard isConnected, let link, deviceInfo?.has("scrtext") == true else { return }
        do {
            let r = try await link.request(Message("scr.text", id: link.makeID(), ["crc": .int(featureCRC)]), timeout: 4)
            if r.bool("same") == true { return }
            featureCRC = r.int("crc") ?? 0
            if let p = r.fields["prompt"]?.objectValue { handlePromptEvent(p.merging(["open": .bool(true)]) { a, _ in a }) }
            featureLines = r.fields["lines"]?.arrayValue?.compactMap(\.stringValue) ?? []
        } catch {
            // older firmware or a busy device: keep the last text
        }
    }

    func clearFeatureText() {
        featureLines = []
        featureCRC = 0
    }
}

/// Bruce asking for text (Wi-Fi password, file name, a number…). Answered with `prompt.answer`.
public struct DevicePrompt: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case text, hex, num }
    public var id: Int
    public var title: String
    public var text: String
    public var max: Int
    public var mask: Bool
    public var kind: Kind

    public init?(_ f: [String: JSONValue]) {
        guard let pid = f["pid"]?.intValue else { return nil }
        id = pid
        title = f["title"]?.stringValue ?? "Type here"
        text = f["text"]?.stringValue ?? ""
        max = f["max"]?.intValue ?? 0
        mask = f["mask"]?.boolValue ?? false
        kind = Kind(rawValue: f["kind"]?.stringValue ?? "") ?? .text
    }

    /// Keeps what the T-Embed accepts: hex digits for hex, digits (and . -) for numbers, the length limit.
    public func clean(_ s: String) -> String {
        var out = s
        switch kind {
        case .hex: out = String(out.uppercased().filter { "0123456789ABCDEF ".contains($0) })
        case .num: out = String(out.filter { "0123456789.-".contains($0) })
        case .text: break
        }
        if max > 0, out.count > max { out = String(out.prefix(max)) }
        return out
    }
}

extension AppModel {
    func handlePromptEvent(_ f: [String: JSONValue]) {
        if f["open"]?.boolValue == false {
            if devicePrompt?.id == f["pid"]?.intValue { devicePrompt = nil }
            return
        }
        guard let p = DevicePrompt(f), devicePrompt?.id != p.id else { return }
        devicePrompt = p
    }

    /// Sends the typed text to Bruce (nil = cancel, like Back on its keyboard).
    public func answerPrompt(_ text: String?) {
        guard let p = devicePrompt, let link = requireLink() else { return }
        devicePrompt = nil
        var f: [String: JSONValue] = ["pid": .int(p.id)]
        if let text { f["text"] = .string(p.clean(text)) } else { f["cancel"] = .bool(true) }
        Task {
            do { _ = try await link.request(Message("prompt.answer", id: link.makeID(), f), timeout: 4) }
            catch { showToast("⚠️ The T-Embed didn't take the text: \(error)") }
        }
    }
}
