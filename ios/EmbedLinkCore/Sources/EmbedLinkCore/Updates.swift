import Foundation

// v0.14: "Update" in the app. The newest GitHub release (pre-releases count: every release from main is one) gives
// the firmware for the T-Embed (sent over the link, PROTOCOL.md "Firmware update over the link") and the .ipa,
// which SideStore installs (an app can't replace itself).

/// Release versions: `v0.14.0`, `0.14.0`, `0.14` (missing parts are 0). Anything after `-`/`+` is ignored.
public struct SemVer: Comparable, Equatable, Sendable, CustomStringConvertible {
    public var parts: [Int]

    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" || $0 == " " }) { s = String(s[..<cut]) }
        let p = s.split(separator: ".").map { Int($0) }
        guard !p.isEmpty, p.count <= 4, p.allSatisfy({ $0 != nil }) else { return nil }
        parts = p.map { $0! }
        while parts.count < 3 { parts.append(0) }
    }

    public static func < (a: SemVer, b: SemVer) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: SemVer, b: SemVer) -> Bool { !(a < b) && !(b < a) }
    public var description: String { parts.map(String.init).joined(separator: ".") }

    /// The EmbedLink version inside the firmware string from `hello` ("Bruce 1.9+embedlink 0.13.4").
    public static func embedLink(inFirmware fw: String) -> SemVer? {
        guard let r = fw.range(of: "embedlink ", options: .caseInsensitive) else { return nil }
        let rest = fw[r.upperBound...].split(separator: " ").first.map(String.init) ?? ""
        return SemVer(rest)
    }
}

public struct ReleaseAsset: Equatable, Sendable {
    public var name: String
    public var url: URL
    public var size: Int
}

public struct GitHubRelease: Equatable, Sendable {
    public var tag: String
    public var title: String
    public var notes: String
    public var page: URL?
    public var prerelease: Bool
    public var assets: [ReleaseAsset]
    public var version: SemVer? { SemVer(tag) }

    public static let firmwareAsset = "Bruce-EmbedLink-lilygo-t-embed-cc1101-app-0x10000.bin"
    public static let ipaAsset = "EmbedLink.ipa"
    public static let sumsAsset = "SHA256SUMS"

    public func asset(_ name: String) -> ReleaseAsset? { assets.first { $0.name == name } }
    public var firmware: ReleaseAsset? { asset(Self.firmwareAsset) }
    public var ipa: ReleaseAsset? { asset(Self.ipaAsset) }
    public var sums: ReleaseAsset? { asset(Self.sumsAsset) }

    /// `GET /repos/{owner}/{repo}/releases` (an array). Drafts and unparsable tags are skipped.
    public static func parseList(_ data: Data) throws -> [GitHubRelease] {
        guard case .array(let a) = try JSONValue.parse(data) else { throw LinkError.badReply("releases: not a list") }
        return a.compactMap { v in
            guard let tag = v["tag_name"]?.stringValue, v["draft"]?.boolValue != true else { return nil }
            let assets: [ReleaseAsset] = (v["assets"]?.arrayValue ?? []).compactMap { a in
                guard let n = a["name"]?.stringValue, let u = a["browser_download_url"]?.stringValue.flatMap(URL.init(string:)) else { return nil }
                return ReleaseAsset(name: n, url: u, size: a["size"]?.intValue ?? 0)
            }
            return GitHubRelease(tag: tag, title: v["name"]?.stringValue ?? tag, notes: v["body"]?.stringValue ?? "",
                                 page: v["html_url"]?.stringValue.flatMap(URL.init(string:)),
                                 prerelease: v["prerelease"]?.boolValue ?? false, assets: assets)
        }
    }

    /// The highest version that already has its files attached (the CI attaches them a few minutes after the tag).
    public static func newest(_ list: [GitHubRelease], needing: (GitHubRelease) -> Bool = { $0.firmware != nil || $0.ipa != nil }) -> GitHubRelease? {
        list.filter { $0.version != nil && needing($0) }.max { $0.version! < $1.version! }
    }
}

/// `sha256sum` output: "<hex>  firmware/<name>" per line → [file name: hex].
public enum SHA256Sums {
    public static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 2, f[0].count == 64 else { continue }
            var name = String(f[f.count - 1])
            if name.hasPrefix("*") { name.removeFirst() }
            out[(name as NSString).lastPathComponent] = f[0].lowercased()
        }
        return out
    }
}

/// What "Update" would do right now.
public struct UpdatePlan: Equatable, Sendable {
    public var release: GitHubRelease
    public var firmwareFrom: SemVer?  // nil = unknown (not connected, or older firmware without the number)
    public var appFrom: SemVer?
    public var firmwareNeeded: Bool
    public var appNeeded: Bool
    public var anything: Bool { firmwareNeeded || appNeeded }

    public init(release: GitHubRelease, firmware: SemVer?, app: SemVer?) {
        self.release = release
        firmwareFrom = firmware
        appFrom = app
        let to = release.version
        firmwareNeeded = release.firmware != nil && firmware != nil && to != nil && firmware! < to!
        appNeeded = release.ipa != nil && to != nil && (app.map { $0 < to! } ?? true)
    }
}

/// SideStore installs an .ipa from a link (same scheme as AltStore's `altstore://install?url=`).
public enum SideStore {
    public static func installURL(for ipa: URL) -> URL? {
        var c = URLComponents()
        c.scheme = "sidestore"
        c.host = "install"
        c.queryItems = [URLQueryItem(name: "url", value: ipa.absoluteString)]
        return c.url
    }
}

// MARK: - sending the firmware

public struct FirmwareSendProgress: Equatable, Sendable {
    public var sent: Int
    public var total: Int
    public var resends: Int
    public var fraction: Double { total == 0 ? 0 : Double(sent) / Double(total) }
}

extension DeviceLink {
    /// `ota.begin` → ok {chunk, window} → `ota.chunk`… with `ota.ack` flow control → `ota.end` → ok, device reboots.
    /// Go-back-N: a `nack` (or 4 s without an ack) resends from the device's next expected chunk.
    public func sendFirmware(_ image: Data, sha256: String, version: String,
                             progress: @escaping (FirmwareSendProgress) -> Void) async throws {
        let id = makeID()
        let begin = try await request(Message("ota.begin", id: id, [
            "size": .int(image.count), "sha256": .string(sha256), "ver": .string(version),
        ]), timeout: 15)
        let chunk = max(64, min(begin.int("chunk") ?? 512, 1024))
        let window = max(2, min(begin.int("window") ?? 8, 64))
        let total = (image.count + chunk - 1) / chunk
        var acked = 0, next = 0, resends = 0
        var lastAck = Date()
        otaAckHandler = { m in
            guard m.id == id, let seq = m.int("seq") else { return }
            lastAck = Date()
            if m.bool("nack") == true {
                acked = max(acked, seq)
                if seq < next { resends += next - seq; next = seq }
            } else {
                acked = max(acked, seq)
            }
        }
        defer { otaAckHandler = nil }
        while acked < total {
            try Task.checkCancellation()
            guard isReady else { throw LinkError.notConnected }
            if next < total && next < acked + window {
                let off = next * chunk
                let part = image.subdata(in: off..<min(off + chunk, image.count))
                send(Message("ota.chunk", id: id, ["seq": .int(next), "b64": .string(part.base64EncodedString())]))
                next += 1
                if next % 4 == 0 { await Task.yield() }
                continue
            }
            if Date().timeIntervalSince(lastAck) > 4 {  // stalled: resend everything not acknowledged
                if Date().timeIntervalSince(lastAck) > 30 {
                    send(Message("ota.abort", id: makeID()))
                    throw LinkError.timeout
                }
                resends += next - acked
                next = acked
                lastAck = Date().addingTimeInterval(-1)
            }
            progress(FirmwareSendProgress(sent: min(acked * chunk, image.count), total: image.count, resends: resends))
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        progress(FirmwareSendProgress(sent: image.count, total: image.count, resends: resends))
        try await request(Message("ota.end", id: id), timeout: 30)
    }
}
