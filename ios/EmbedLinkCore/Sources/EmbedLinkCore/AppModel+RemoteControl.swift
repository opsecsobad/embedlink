import Foundation

// v0.6 "full remote control": custom Evil Portal HTML + template pick, Beacon-SPAM custom SSID lists,
// BLE-spam custom name lists, and a universal STOP. All gated on the firmware `ctrl` capability so the
// app degrades gracefully on older firmware. See PROTOCOL.md (2026-12-05 · v0.6.0).
extension AppModel {
    /// Device paths the firmware looks for (PROTOCOL.md v0.6.0).
    public enum Device {
        public static let portalsDir = "/littlefs/portals"
        public static let beaconList = "/littlefs/embedlink_ssids.txt"
        public static func portalPath(_ name: String) -> String { portalsDir + "/" + name }
    }

    /// Firmware supports the v0.6 remote-control additions.
    public var hasRemoteControl: Bool { deviceInfo?.has("ctrl") == true }

    // MARK: - Universal STOP

    /// Stop whatever feature is running on the T-Embed and return it to its menu, keeping the link.
    @discardableResult
    public func stopFeature() async -> Bool {
        guard requireLink() != nil else { return false }
        bruceRun = nil
        clearFeatureText()
        let out = await bruceShell("stop", timeout: 11) ?? ""
        let ok = out.contains("ok") || out.isEmpty
        logActivity(ok ? "Stopped the feature on the T-Embed" : "Stop: \(out.trimmingCharacters(in: .whitespacesAndNewlines))")
        await refreshBruceMenu()
        return ok
    }

    // MARK: - Evil Portal custom HTML

    /// List the template files already on the device (/littlefs/portals).
    @discardableResult
    public func refreshPortalTemplates() async -> [String] {
        guard let link = requireLink() else { return [] }
        do {
            let reply = try await link.request { Outgoing.fsLs(id: $0, path: Device.portalsDir) }
            let names = RemoteFileInfo.list(from: reply).filter { !$0.isDir }.map(\.name)
            portalTemplates = names
            return names
        } catch {
            portalTemplates = []
            return []
        }
    }

    /// Import an HTML file from the phone and upload it as a portal template.
    public func importPortalTemplate(name: String, html: Data) {
        guard let link = requireLink() else { return }
        let file = name.hasSuffix(".html") ? name : name + ".html"
        ctrlBusy = true
        Task {
            defer { self.ctrlBusy = false }
            do {
                try await link.putFile(path: Device.portalPath(file), data: html)
                await self.refreshPortalTemplates()
                self.logActivity("Uploaded portal template \(file)")
                self.showToast("📄 Uploaded \(file)")
            } catch {
                self.report(error, "Upload portal template")
            }
        }
    }

    /// Select the active portal template ("" = Bruce's built-in default). Evil Portal auto-loads it.
    public func setPortalTemplate(_ name: String) {
        guard let link = requireLink() else { return }
        let prev = portalTemplate
        portalTemplate = name
        Task {
            do {
                try await link.request { Outgoing.cfgSet(id: $0, key: "portal.template", value: .string(name)) }
                self.logActivity(name.isEmpty ? "Evil Portal: default template" : "Evil Portal template: \(name)")
            } catch {
                self.portalTemplate = prev
                self.showToast("This firmware can't pick a portal template — choose it on the device")
            }
        }
    }

    public func deletePortalTemplate(_ name: String) {
        guard let link = requireLink() else { return }
        Task {
            _ = try? await link.request { Outgoing.fsRm(id: $0, path: Device.portalPath(name)) }
            if self.portalTemplate == name { self.setPortalTemplate("") }
            await self.refreshPortalTemplates()
        }
    }

    // MARK: - Beacon SPAM custom SSID list

    /// Upload the staged SSID list (one per line) so Beacon SPAM › Custom SSIDs uses it directly.
    public func uploadBeaconSSIDs() {
        guard let link = requireLink() else { return }
        let text = beaconSSIDs
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { clearBeaconSSIDs(); return }
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        ctrlBusy = true
        Task {
            defer { self.ctrlBusy = false }
            do {
                try await link.putFile(path: Device.beaconList, data: data)
                self.beaconListOnDevice = true
                self.logActivity("Uploaded \(lines.count) custom SSIDs to the T-Embed")
                self.showToast("📡 \(lines.count) SSIDs ready for Beacon SPAM")
            } catch {
                self.report(error, "Upload SSID list")
            }
        }
    }

    public func clearBeaconSSIDs() {
        guard let link = requireLink() else { return }
        Task {
            _ = try? await link.request { Outgoing.fsRm(id: $0, path: Device.beaconList) }
            self.beaconListOnDevice = false
            self.logActivity("Removed the custom SSID list (Beacon SPAM uses the device picker)")
        }
    }

    // MARK: - BLE-spam custom name lists

    /// NVS namespaces Bruce uses for persistent BLE-spam custom names.
    public enum BlespamList: String, CaseIterable, Sendable {
        case swiftPair = "bs_sp"
        case beacon = "bs_bn"
        public var title: String { self == .swiftPair ? "Swift Pair names" : "BLE Beacon names" }
    }

    @discardableResult
    public func refreshBlespamNames(_ list: BlespamList) async -> [String] {
        guard let link = requireLink(), hasRemoteControl else { return [] }
        do {
            let reply = try await link.request { Outgoing.blespamNames(id: $0, ns: list.rawValue) }
            let names = reply["names"]?.arrayValue?.compactMap(\.stringValue) ?? []
            blespamNames[list.rawValue] = names
            return names
        } catch {
            return blespamNames[list.rawValue] ?? []
        }
    }

    public func setBlespamNames(_ list: BlespamList, _ names: [String]) {
        guard let link = requireLink() else { return }
        let cleaned = names.map { String($0.prefix(29)) }.filter { !$0.isEmpty }.prefix(32).map { $0 }
        blespamNames[list.rawValue] = cleaned
        Task {
            do {
                _ = try await link.request { Outgoing.blespamNamesSet(id: $0, ns: list.rawValue, names: cleaned) }
                self.logActivity("Saved \(cleaned.count) \(list.title) to the T-Embed")
                self.showToast("✅ Saved \(list.title)")
            } catch {
                self.showToast("This firmware can't manage BLE-spam names")
            }
        }
    }
}
