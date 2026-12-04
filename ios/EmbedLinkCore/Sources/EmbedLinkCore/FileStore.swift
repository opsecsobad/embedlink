import Foundation

/// One file the app knows about, wherever it lives.
public struct FileEntry: Equatable, Sendable, Codable, Identifiable {
    public var name: String
    public var kind: FileKind
    public var location: StorageLocation
    public var meta: String
    public var size: Int
    public var modified: Date

    public var id: String { kind.rawValue + "/" + name }
    public var devicePath: String { "\(kind.devicePath)/\(name)" }
    public var phonePath: String { "\(EmbedLinkProtocol.phoneRoot)/\(kind.folder)/\(name)" }

    public init(name: String, kind: FileKind? = nil, location: StorageLocation, meta: String = "", size: Int = 0, modified: Date = Date()) {
        self.name = name
        self.kind = kind ?? FileKind(fileName: name)
        self.location = location
        self.meta = meta
        self.size = size
        self.modified = modified
    }
}

/// Phone-side storage: `Documents/<kind>/<name>` plus `index.json` that also remembers
/// device-only files (so the UI can show DEVICE badges without a live link).
///
/// Not thread-safe by design; owned by the main-actor `AppModel`.
public final class FileStore {
    public let root: URL
    public private(set) var entries: [FileEntry] = []
    private let fm = FileManager.default

    public init(root: URL) {
        self.root = root
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        load()
    }

    private var indexURL: URL { root.appendingPathComponent("index.json") }

    public func url(for entry: FileEntry) -> URL { url(kind: entry.kind, name: entry.name) }

    public func url(kind: FileKind, name: String) -> URL {
        root.appendingPathComponent(kind.folder, isDirectory: true).appendingPathComponent(Self.sanitize(name))
    }

    /// Keeps names to a single safe path component.
    public static func sanitize(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
        s = s.replacingOccurrences(of: "..", with: "_")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "unnamed" : s
    }

    // MARK: persistence

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        entries = (try? dec.decode([FileEntry].self, from: data)) ?? []
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(entries) { try? data.write(to: indexURL, options: .atomic) }
    }

    // MARK: queries

    public func entry(kind: FileKind, name: String) -> FileEntry? {
        entries.first { $0.kind == kind && $0.name == name }
    }

    public func entries(of kind: FileKind) -> [FileEntry] { entries.filter { $0.kind == kind } }

    public func data(for entry: FileEntry) -> Data? {
        guard entry.location.hasPhoneCopy else { return nil }
        return try? Data(contentsOf: url(for: entry))
    }

    public func text(for entry: FileEntry) -> String? {
        data(for: entry).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Files the device may browse under `iphone:` (phone copies only).
    public func phoneListing(path: String) -> [RemoteFileInfo]? {
        let p = Self.stripPhoneRoot(path)
        if p.isEmpty {
            let kinds = Set(entries.filter { $0.location.hasPhoneCopy }.map(\.kind))
            return FileKind.allCases.filter(kinds.contains).map { RemoteFileInfo(name: $0.folder, size: 0, isDir: true) }
        }
        guard let kind = FileKind(rawValue: p), !p.contains("/") else { return nil }
        return entries.filter { $0.kind == kind && $0.location.hasPhoneCopy }
            .sorted { $0.name < $1.name }
            .map { RemoteFileInfo(name: $0.name, size: $0.size, isDir: false) }
    }

    /// "iphone:/ir/LG_TV.ir" → (ir, "LG_TV.ir")
    public static func resolvePhonePath(_ path: String) -> (FileKind, String)? {
        let p = stripPhoneRoot(path)
        let parts = p.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2, let kind = FileKind(rawValue: String(parts[0])) else {
            if parts.count == 1 {
                let name = String(parts[0])
                let k = FileKind(fileName: name)
                return k == .other ? nil : (k, name)
            }
            return nil
        }
        return (kind, String(parts[1]))
    }

    static func stripPhoneRoot(_ path: String) -> String {
        var p = path
        if p.hasPrefix(EmbedLinkProtocol.phoneRoot) { p.removeFirst(EmbedLinkProtocol.phoneRoot.count) }
        if p.hasPrefix("/iphone") { p.removeFirst("/iphone".count) }
        return p.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    // MARK: mutations

    /// Writes a phone copy (if `location` has one) and records the entry. Returns the stored entry.
    @discardableResult
    public func save(name: String, kind: FileKind? = nil, data: Data?, location: StorageLocation, meta: String? = nil) throws -> FileEntry {
        let clean = Self.sanitize(name)
        let k = kind ?? FileKind(fileName: clean)
        var e = entry(kind: k, name: clean) ?? FileEntry(name: clean, kind: k, location: location)
        e.location = location
        e.modified = Date()
        if let data {
            e.size = data.count
            e.meta = meta ?? Self.describe(kind: k, data: data)
        } else if let meta {
            e.meta = meta
        }
        if location.hasPhoneCopy {
            guard let data = data ?? (try? Data(contentsOf: url(for: e))) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let u = url(for: e)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u, options: .atomic)
        } else {
            try? fm.removeItem(at: url(for: e))
        }
        upsert(e)
        return e
    }

    /// Records a device-side file without data (DEVICE badge).
    public func recordDeviceFile(name: String, kind: FileKind, size: Int, sd: Bool = false) {
        if var e = entry(kind: kind, name: name) {
            if e.location == .phone { e.location = .both }
            if e.size == 0 { e.size = size }
            upsert(e)
        } else {
            upsert(FileEntry(name: name, kind: kind, location: sd ? .sd : .device, meta: "", size: size))
        }
    }

    public func setLocation(_ entry: FileEntry, to loc: StorageLocation) {
        guard var e = self.entry(kind: entry.kind, name: entry.name) else { return }
        if !loc.hasPhoneCopy { try? fm.removeItem(at: url(for: e)) }
        e.location = loc
        upsert(e)
    }

    public func updateMeta(_ entry: FileEntry, meta: String) {
        guard var e = self.entry(kind: entry.kind, name: entry.name) else { return }
        e.meta = meta
        upsert(e)
    }

    public func remove(_ entry: FileEntry) {
        try? fm.removeItem(at: url(for: entry))
        entries.removeAll { $0.id == entry.id }
        save()
    }

    /// Adopts files that appeared in Documents/<kind>/ outside the app (Files app, iTunes sharing)
    /// and drops phone-only entries whose file vanished. Returns true if anything changed.
    @discardableResult
    public func rescan() -> Bool {
        var changed = false
        for kind in FileKind.allCases where kind != .other {
            let dir = root.appendingPathComponent(kind.folder, isDirectory: true)
            let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            let present = Set(names.filter { !$0.hasPrefix(".") })
            for name in present.sorted() where entry(kind: kind, name: name) == nil {
                let u = dir.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue,
                      let data = try? Data(contentsOf: u) else { continue }
                let attrs = try? fm.attributesOfItem(atPath: u.path)
                let mod = attrs?[.modificationDate] as? Date ?? Date()
                entries.append(FileEntry(name: name, kind: kind, location: .phone,
                                         meta: Self.describe(kind: kind, data: data), size: data.count, modified: mod))
                changed = true
            }
            for e in entries where e.kind == kind && e.location.hasPhoneCopy && !present.contains(e.name) {
                if e.location == .both {
                    if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i].location = .device }
                } else {
                    entries.removeAll { $0.id == e.id }
                }
                changed = true
            }
        }
        if changed { save() }
        return changed
    }

    /// Device listing for one folder arrived: reconcile badges.
    /// - present on device and phone → both; device only → device;
    /// - previously device/both but now missing on device → phone (or dropped if no phone copy).
    public func reconcileDevice(kind: FileKind, deviceFiles: [RemoteFileInfo]) {
        let names = Set(deviceFiles.filter { !$0.isDir }.map(\.name))
        for f in deviceFiles where !f.isDir {
            recordDeviceFile(name: f.name, kind: kind, size: f.size)
        }
        for e in entries where e.kind == kind && !names.contains(e.name) {
            switch e.location {
            case .both: setLocation(e, to: .phone)
            case .device: entries.removeAll { $0.id == e.id }
            default: break
            }
        }
        save()
    }

    /// Unique name in a folder: "Learned_1.ir", "Learned_2.ir"…
    public func uniqueName(_ name: String, kind: FileKind? = nil) -> String {
        let k = kind ?? FileKind(fileName: name)
        guard entry(kind: k, name: name) != nil else { return name }
        let ns = name as NSString
        let base = ns.deletingPathExtension, ext = ns.pathExtension
        var n = 2
        while true {
            let cand = ext.isEmpty ? "\(base)_\(n)" : "\(base)_\(n).\(ext)"
            if entry(kind: k, name: cand) == nil { return cand }
            n += 1
        }
    }

    private func upsert(_ e: FileEntry) {
        if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = e } else { entries.append(e) }
        save()
    }

    public static func describe(kind: FileKind, data: Data) -> String {
        let text = String(decoding: data, as: UTF8.self)
        switch kind {
        case .ir:
            let f = IRFile.parse(text)
            return "\(f.signals.count) signals · \(f.protocolSummary)"
        case .sub: return SubGhzFile.parse(text).summary
        case .nfc: return NFCFile.parse(text).summary
        case .js: return "Bruce JS"
        case .badusb: return "DuckyScript"
        case .wd:
            let n = max(0, text.split(whereSeparator: \.isNewline).count - 2)
            return "WiGLE CSV · \(n) networks"
        case .other: return ""
        }
    }
}
