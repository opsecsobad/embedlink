import Foundation

// v0.15: themes for the T-Embed, custom boot screen, NFC business card + card analyzer results,
// USB Drop (phone → computer through the T-Embed), plugin store (Bruce JS scripts from GitHub).

// MARK: - Themes

public struct DeviceTheme: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var bg: String, card: String, text: String, accent: String, mute: String

    public init(name: String, bg: String, card: String, text: String, accent: String, mute: String) {
        self.name = name; self.bg = bg; self.card = card; self.text = text; self.accent = accent; self.mute = mute
    }

    /// The firmware's `theme` value: "bg,card,text,accent,mute" (hex without #).
    public var wire: String { [bg, card, text, accent, mute].map { $0.replacingOccurrences(of: "#", with: "").lowercased() }.joined(separator: ",") }

    public static func parse(_ s: String, name: String = "Custom") -> DeviceTheme? {
        let p = s.split(separator: ",", omittingEmptySubsequences: false).map { "#" + $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 5, p.allSatisfy({ $0.count == 7 }) else { return nil }
        return DeviceTheme(name: name, bg: p[0], card: p[1], text: p[2], accent: p[3], mute: p[4])
    }

    public static let presets: [DeviceTheme] = [
        DeviceTheme(name: "Night", bg: "#1a1433", card: "#2d2459", text: "#ffe9c9", accent: "#ff7a1a", mute: "#9a90c9"),
        DeviceTheme(name: "Mint", bg: "#0f1f1a", card: "#1d3a31", text: "#e6fff5", accent: "#74f0b8", mute: "#7fa898"),
        DeviceTheme(name: "Ocean", bg: "#0b1a2e", card: "#16304f", text: "#e3f2ff", accent: "#5ac8fa", mute: "#7d9ab8"),
        DeviceTheme(name: "Rose", bg: "#24101a", card: "#40202f", text: "#ffe6ee", accent: "#ff8aa8", mute: "#b48aa0"),
        DeviceTheme(name: "Matrix", bg: "#000000", card: "#0f2a0f", text: "#b8ffb8", accent: "#30d158", mute: "#4f8f4f"),
        DeviceTheme(name: "Paper", bg: "#f2ead8", card: "#ded3bb", text: "#2a2418", accent: "#d9480f", mute: "#857a62"),
        DeviceTheme(name: "Bruce", bg: "#000000", card: "#2a1240", text: "#ffffff", accent: "#b46cff", mute: "#8a7a99"),
    ]
}

// MARK: - NFC card

public struct NFCShareCard: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case url, text, vcard }
    public var kind: Kind = .url
    public var url = ""
    public var text = ""
    public var name = "", phone = "", email = "", org = "", site = ""
    public init() {}

    public var vcard: String {
        var v = "BEGIN:VCARD\nVERSION:3.0\nFN:\(name)\n"
        if !org.isEmpty { v += "ORG:\(org)\n" }
        if !phone.isEmpty { v += "TEL:\(phone)\n" }
        if !email.isEmpty { v += "EMAIL:\(email)\n" }
        if !site.isEmpty { v += "URL:\(site)\n" }
        return v + "END:VCARD"
    }

    /// Size of the NDEF message the T-Embed serves (same encoding as the firmware). Max 500.
    public var ndefBytes: Int {
        var payload: Int, type: Int
        switch kind {
        case .text: type = 1; payload = 3 + text.utf8.count
        case .vcard: type = 10; payload = vcard.utf8.count
        case .url:
            type = 1
            var rest = url
            for p in ["https://www.", "http://www.", "https://", "http://", "tel:", "mailto:"] where rest.hasPrefix(p) {
                rest = String(rest.dropFirst(p.count)); break
            }
            payload = 1 + rest.utf8.count
        }
        return 2 + (payload < 256 ? 1 : 4) + type + payload
    }

    public static let maxBytes = 500

    var json: [String: JSONValue] {
        ["kind": .string(kind.rawValue), "url": .string(url), "text": .string(text), "name": .string(name),
         "phone": .string(phone), "email": .string(email), "org": .string(org), "site": .string(site)]
    }
    init(json c: JSONValue?) {
        kind = Kind(rawValue: c?["kind"]?.stringValue ?? "url") ?? .url
        url = c?["url"]?.stringValue ?? ""
        text = c?["text"]?.stringValue ?? ""
        name = c?["name"]?.stringValue ?? ""
        phone = c?["phone"]?.stringValue ?? ""
        email = c?["email"]?.stringValue ?? ""
        org = c?["org"]?.stringValue ?? ""
        site = c?["site"]?.stringValue ?? ""
    }
}

public struct NFCCardState: Equatable, Sendable {
    public var card = NFCShareCard()
    public var background = false
    public var reads = 0
    public var armed = false
    public var loaded = false
}

/// What the T-Embed's Card analyzer / Read card found.
public struct NFCScan: Equatable, Sendable {
    public var std, type, uid, freq, rate, advice: String
    public var atqa, sak, ats, extra: String?
    public var date = Date()
}

// MARK: - USB Drop

public struct USBDropState: Equatable, Sendable {
    public struct File: Equatable, Sendable, Identifiable { public var id: String { name }; public var name: String; public var size: Int }
    public var on = false
    public var mounted = false
    public var files: [File] = []
    public var free = 0
    public var error: String?
    public var sending: String?
    public var progress = 0.0
}

// MARK: - Plugin store

public struct PluginSource: Codable, Equatable, Sendable, Identifiable, Hashable {
    public var id: String { "\(owner)/\(repo)/\(path)" }
    public var owner: String, repo: String, path: String
    public init(owner: String, repo: String, path: String) { self.owner = owner; self.repo = repo; self.path = path }

    /// "owner/repo" or "owner/repo/folder/sub" or a github.com URL to a folder.
    public static func parse(_ s: String) -> PluginSource? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://", "http://", "github.com/", "www.github.com/"] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        var parts = t.split(separator: "/").map(String.init)
        if parts.count >= 4, parts[2] == "tree" || parts[2] == "blob" { parts.removeSubrange(2...3) } // …/tree/<branch>/…
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && !$0.contains("?") }) else { return nil }
        return PluginSource(owner: parts[0], repo: parts[1], path: parts.dropFirst(2).joined(separator: "/"))
    }

    public var apiURL: URL? {
        URL(string: "https://api.github.com/repos/\(owner)/\(repo)/contents/\(path)")
    }

    public static let bruceOfficial = PluginSource(owner: "BruceDevices", repo: "firmware", path: "sd_files/interpreter")
}

public struct PluginScript: Equatable, Sendable, Identifiable {
    public var id: String { path }
    public var name: String, path: String, size: Int, downloadURL: URL

    /// GitHub contents API listing → the .js files in it.
    public static func parseList(_ data: Data) -> [PluginScript] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { o in
            guard (o["type"] as? String) == "file", let n = o["name"] as? String, n.lowercased().hasSuffix(".js"),
                  let p = o["path"] as? String, let u = (o["download_url"] as? String).flatMap(URL.init(string:)) else { return nil }
            return PluginScript(name: n, path: p, size: o["size"] as? Int ?? 0, downloadURL: u)
        }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// "Snake_Stick_CoreS3.js" → "Snake Stick CoreS3"
    public var title: String {
        String(name.dropLast(3)).replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
    }
}

extension AppModel {
    nonisolated public static let dropDir = "/littlefs/embedlink/drop"
    public static let scriptsDir = "/littlefs/scripts"
    public static let bootImagePath = "/littlefs/boot.jpg"

    public var v15Supported: Bool { deviceInfo?.caps.contains("nfccard") ?? false }

    // MARK: theme

    public func applyDeviceTheme(_ t: DeviceTheme) {
        sendCfg("theme", .string(t.wire))
        deviceTheme = t.wire
    }

    public func loadDeviceTheme() async {
        guard let link = requireLink() else { return }
        if let r = try? await link.request(Outgoing.cfgGet(id: link.makeID()), timeout: 4), let t = r["cfg"]?["theme"]?.stringValue {
            deviceTheme = t
        }
    }

    // MARK: boot screen (Bruce shows /boot.jpg from LittleFS at startup)

    public func uploadBootImage(_ jpeg: Data) async -> Bool {
        guard let link = requireLink() else { return false }
        do {
            try await link.putFile(path: Self.bootImagePath, data: jpeg)
            showToast("Boot screen saved: you'll see it next time the T-Embed starts")
            return true
        } catch {
            showToast("Boot screen not sent: \(error)")
            return false
        }
    }

    public func removeBootImage() async {
        guard let link = requireLink() else { return }
        try? await link.remove(path: Self.bootImagePath)
        try? await link.remove(path: "/littlefs/boot.gif")
        showToast("Back to Bruce's boot screen")
    }

    // MARK: NFC card

    public func loadNFCCard() async {
        guard let link = requireLink() else { return }
        guard let r = try? await link.request(Message("nfc.card.get", id: link.makeID()), timeout: 4) else { return }
        applyCardReply(r)
    }

    /// Saves the card on the T-Embed. Returns an error text (too long, …) or nil.
    @discardableResult
    public func saveNFCCard(_ card: NFCShareCard, background: Bool) async -> String? {
        guard card.ndefBytes <= NFCShareCard.maxBytes else { return "Too long: \(card.ndefBytes) of \(NFCShareCard.maxBytes) bytes" }
        guard let link = requireLink() else { return "Not connected" }
        do {
            let r = try await link.request(Message("nfc.card.set", id: link.makeID(), ["card": .object(card.json), "mode": .int(background ? 1 : 0)]), timeout: 5)
            applyCardReply(r)
            return nil
        } catch {
            return "\(error)"
        }
    }

    func applyCardReply(_ r: Message) {
        nfcCard.card = NFCShareCard(json: r["card"])
        nfcCard.background = (r.int("mode") ?? 0) == 1
        nfcCard.reads = r.int("reads") ?? nfcCard.reads
        nfcCard.armed = r.bool("armed") ?? false
        nfcCard.loaded = true
    }

    func handleNFCXEvent(_ m: Message) {
        switch m.string("ev") ?? "" {
        case "scan":
            lastCardScan = NFCScan(std: m.string("std") ?? "", type: m.string("type") ?? "", uid: m.string("uid") ?? "",
                                   freq: m.string("freq") ?? "13.56 MHz", rate: m.string("rate") ?? "", advice: m.string("advice") ?? "",
                                   atqa: m.string("atqa"), sak: m.string("sak"), ats: m.string("ats"), extra: m.string("extra"))
            appendLog(.note, "NFC: \(lastCardScan?.type ?? "") \(lastCardScan?.uid ?? "")")
        case "card.read":
            nfcCard.reads = m.int("n") ?? nfcCard.reads + 1
            showToast("Someone read your NFC card")
        default: break
        }
    }

    // MARK: USB Drop

    public func refreshDrop(nudge: Bool = false) async {
        guard let link = requireLink() else { return }
        guard let r = try? await link.request(Message(nudge ? "drop.refresh" : "drop.state", id: link.makeID()), timeout: 5) else { return }
        usbDrop.on = r.bool("on") ?? false
        usbDrop.mounted = r.bool("mounted") ?? false
        usbDrop.free = r.int("free") ?? 0
        usbDrop.error = r.string("error")
        usbDrop.files = (r["files"]?.arrayValue ?? []).compactMap { f in
            guard let n = f["name"]?.stringValue else { return nil }
            return USBDropState.File(name: n, size: f["size"]?.intValue ?? 0)
        }
    }

    public func openDrop() async {
        guard let link = requireLink() else { return }
        do {
            try await link.request(Message("drop.open", id: link.makeID()), timeout: 20)
        } catch {
            showToast("Couldn't open USB Drop: \(error)")
        }
        await refreshDrop()
    }

    /// Name safe for LittleFS + FAT (no slashes or control characters, ≤ 60 bytes).
    nonisolated public static func dropName(_ name: String) -> String {
        var n = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)).joined(separator: "_")
        while n.utf8.count > 60 {
            let ext = (n as NSString).pathExtension
            let base = (n as NSString).deletingPathExtension
            n = String(base.dropLast(4)) + (ext.isEmpty ? "" : "." + ext)
        }
        return n.isEmpty ? "file" : n
    }

    @discardableResult
    public func sendToDrop(name: String, data: Data) async -> Bool {
        guard let link = requireLink() else { return false }
        guard data.count <= EmbedLinkProtocol.maxDropBytes else {
            showToast("\(name) is over 4 MB")
            return false
        }
        if data.count + 16_384 > usbDrop.free, usbDrop.free > 0 {
            showToast("Not enough space on the T-Embed for \(name)")
            return false
        }
        let n = Self.dropName(name)
        usbDrop.sending = n
        usbDrop.progress = 0
        defer { usbDrop.sending = nil }
        do {
            try await link.putFile(path: Self.dropDir + "/" + n, data: data) { [weak self] p in
                Task { @MainActor in self?.usbDrop.progress = p }
            }
            await refreshDrop(nudge: true)
            return true
        } catch {
            showToast("\(n) not sent: \(error)")
            return false
        }
    }

    public func removeFromDrop(_ name: String) async {
        guard let link = requireLink() else { return }
        try? await link.remove(path: Self.dropDir + "/" + name)
        await refreshDrop(nudge: true)
    }

    public func clearDrop() async {
        guard let link = requireLink() else { return }
        _ = try? await link.request(Message("drop.clear", id: link.makeID()), timeout: 8)
        await refreshDrop()
    }

    // MARK: plugin store

    public func addPluginSource(_ text: String) -> Bool {
        guard let s = PluginSource.parse(text) else { return false }
        if !pluginSources.contains(s) { pluginSources.append(s) }
        return true
    }

    public func removePluginSource(_ s: PluginSource) {
        pluginSources.removeAll { $0 == s }
    }

    public func loadPlugins(from source: PluginSource) async -> [PluginScript] {
        guard let url = source.apiURL else { return [] }
        do {
            let data = try await services.fetch(url, progress: nil)
            let list = PluginScript.parseList(data)
            if list.isEmpty { showToast("No .js scripts in \(source.id)") }
            return list
        } catch {
            showToast("Couldn't load \(source.id): \(error)")
            return []
        }
    }

    public func fetchScript(_ s: PluginScript) async -> String? {
        guard let d = try? await services.fetch(s.downloadURL, progress: nil) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public func refreshInstalledScripts() async {
        guard let link = requireLink() else { return }
        let l = (try? await link.list(path: Self.scriptsDir)) ?? []
        installedScripts = l.filter { !$0.isDir && $0.name.lowercased().hasSuffix(".js") }.map(\.name).sorted()
    }

    @discardableResult
    public func installScript(name: String, source: String) async -> Bool {
        guard let link = requireLink() else { return false }
        do {
            try await link.putFile(path: Self.scriptsDir + "/" + Self.dropName(name), data: Data(source.utf8))
            await refreshInstalledScripts()
            showToast("Installed \(name): JS Interpreter on the T-Embed, or Run here")
            return true
        } catch {
            showToast("\(name) not installed: \(error)")
            return false
        }
    }

    public func removeScript(_ name: String) async {
        guard let link = requireLink() else { return }
        try? await link.remove(path: Self.scriptsDir + "/" + name)
        await refreshInstalledScripts()
    }

    /// Starts the script on the T-Embed (Bruce's `js run_from_file`); it runs on the device screen.
    public func runScript(_ name: String) async {
        guard let link = requireLink() else { return }
        _ = try? await link.shell("js run_from_file /scripts/\(name)", timeout: 6) { _ in }
        showToast("\(name) is running on the T-Embed")
    }
}
