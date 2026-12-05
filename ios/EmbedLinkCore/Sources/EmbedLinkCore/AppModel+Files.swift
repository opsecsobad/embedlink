import Foundation

// v0.6 device file manager: a real browser over the T-Embed's storage using the fs protocol
// (fs.ls / fs.get / fs.put / fs.rm). Browse folders, view/edit text files, download a file to the
// iPhone, upload from the iPhone, delete. This is also how a captured handshake reaches the phone:
// browse to /littlefs/BrucePCAP/handshakes and download, or use `pullLatestHandshake()`.

extension AppModel {
    public static let fsRoot = "/littlefs"
    public static let handshakeDir = "/littlefs/BrucePCAP/handshakes"

    /// Is this a text file we can show/edit inline (vs. binary we only download)?
    public static func isTextFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["txt", "ir", "sub", "nfc", "rfid", "js", "json", "csv", "html", "htm", "log", "md", "cfg",
                "ini", "ndef", "bs", "c", "h", "py", "sh", "xml", "yaml", "yml", ""].contains(ext)
    }

    // MARK: browsing

    /// List `path` on the device and update the browser state.
    public func fsBrowse(_ path: String) {
        guard let link = requireLink() else { return }
        fsPath = path
        fsLoading = true
        fsError = nil
        Task {
            defer { fsLoading = false }
            do {
                let entries = try await link.list(path: path)
                guard fsPath == path else { return } // a newer navigation won
                fsEntries = entries.sorted { ($0.isDir ? 0 : 1, $0.name.lowercased()) < ($1.isDir ? 0 : 1, $1.name.lowercased()) }
            } catch {
                fsError = "\(error)"
                fsEntries = []
            }
        }
    }

    public func fsRefresh() { fsBrowse(fsPath) }
    public func fsEnter(_ dir: String) { fsBrowse(fsChild(fsPath, dir)) }
    public func fsUp() {
        let parts = fsPath.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return } // don't go above /littlefs
        fsBrowse("/" + parts.dropLast().joined(separator: "/"))
    }

    func fsChild(_ base: String, _ name: String) -> String {
        base.hasSuffix("/") ? base + name : base + "/" + name
    }

    // MARK: transfers

    /// Download a device file to a temp URL on the iPhone (for a share sheet / "save to Files").
    /// Returns nil and toasts on failure.
    public func fsDownload(_ name: String) async -> URL? {
        guard let link = requireLink() else { return nil }
        let path = fsChild(fsPath, name)
        do {
            let data = try await link.getFile(path: path)
            let dir = store.root.appendingPathComponent("_downloads", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            try data.write(to: url)
            logActivity("Downloaded \(name) (\(data.count) B) from the T-Embed")
            return url
        } catch {
            showToast("⚠️ Download failed: \(error)")
            return nil
        }
    }

    /// Upload data from the iPhone into the folder being browsed.
    public func fsUpload(name: String, data: Data) {
        guard let link = requireLink() else { return }
        let path = fsChild(fsPath, name)
        Task {
            do {
                try await link.putFile(path: path, data: data)
                showToast("Uploaded \(name) to the T-Embed")
                fsRefresh()
            } catch {
                showToast("⚠️ Upload failed: \(error)")
            }
        }
    }

    public func fsDelete(_ name: String) {
        guard let link = requireLink() else { return }
        let path = fsChild(fsPath, name)
        Task {
            do { try await link.remove(path: path); fsRefresh() }
            catch { showToast("⚠️ Delete failed: \(error)") }
        }
    }

    // MARK: text view / edit

    public func fsReadText(_ name: String) async -> String? {
        guard let link = requireLink() else { return nil }
        do {
            let data = try await link.getFile(path: fsChild(fsPath, name))
            return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        } catch {
            showToast("⚠️ Couldn't open \(name): \(error)")
            return nil
        }
    }

    /// Save edited text back to the device (overwrites in place).
    public func fsSaveText(_ name: String, _ text: String) async -> Bool {
        guard let link = requireLink() else { return false }
        do {
            try await link.putFile(path: fsChild(fsPath, name), data: Data(text.utf8))
            showToast("Saved \(name)")
            return true
        } catch {
            showToast("⚠️ Save failed: \(error)")
            return false
        }
    }

    // MARK: handshakes

    /// Pull the newest captured handshake .pcap to the iPhone. Returns its local URL, or nil if none.
    @discardableResult
    public func pullLatestHandshake() async -> URL? {
        guard let link = requireLink() else { return nil }
        let dirs = [Self.handshakeDir, "/littlefs/BrucePCAP", "/littlefs/ProbeData"]
        for dir in dirs {
            guard let entries = try? await link.list(path: dir) else { continue }
            let pcaps = entries.filter { !$0.isDir && $0.name.lowercased().hasSuffix(".pcap") }
            guard let newest = pcaps.last else { continue }
            let saved = fsPath
            fsPath = dir
            let url = await fsDownload(newest.name)
            fsPath = saved
            if url != nil { showToast("📥 Handshake \(newest.name) saved to the iPhone") }
            return url
        }
        showToast("No handshake capture found on the T-Embed yet")
        return nil
    }
}
