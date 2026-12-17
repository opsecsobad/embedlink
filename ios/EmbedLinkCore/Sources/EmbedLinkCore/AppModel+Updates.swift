import Foundation

// v0.14: Update (firmware over the link + app through SideStore) and Find LilyGO.

public enum UpdateStep: Equatable, Sendable {
    case idle
    case checking
    case upToDate(String)
    case available(UpdatePlan)
    case downloading(Double)
    case sending(FirmwareSendProgress)
    case rebooting(String)          // waiting for the T-Embed to come back on the new firmware
    case installApp(URL, URL?)      // SideStore link, release page (fallback)
    case done(String)
    case failed(String)

    public var busy: Bool {
        switch self {
        case .checking, .downloading, .sending, .rebooting: true
        default: false
        }
    }
}

extension AppModel {
    public static let releasesURL = URL(string: "https://api.github.com/repos/opsecsobad/embedlink/releases?per_page=15")!

    /// EmbedLink version the T-Embed reported in `hello`.
    public var deviceFirmwareVersion: SemVer? { deviceInfo.flatMap { SemVer.embedLink(inFirmware: $0.firmware) } }
    /// The firmware can receive updates over the link (v0.14+ with two app slots).
    public var deviceCanUpdateOverLink: Bool { deviceInfo?.caps.contains("ota") ?? false }

    public func checkForUpdates() async {
        guard !update.busy else { return }
        update = .checking
        do {
            let data = try await services.fetch(Self.releasesURL, progress: nil)
            let list = try GitHubRelease.parseList(data)
            guard let rel = GitHubRelease.newest(list) else { return update = .upToDate("No releases yet.") }
            let plan = UpdatePlan(release: rel, firmware: isConnected ? deviceFirmwareVersion : nil, app: appVersion)
            latestRelease = rel
            update = plan.anything ? .available(plan) : .upToDate("Everything is on \(rel.tag).")
        } catch {
            update = .failed("Couldn't check GitHub: \(error)")
        }
    }

    /// Firmware first (the app keeps running through it), then the app (installing it closes EmbedLink).
    public func runUpdate(_ plan: UpdatePlan) async {
        guard !update.busy else { return }
        let rel = plan.release
        if plan.firmwareNeeded {
            guard isConnected, let link = link else { return update = .failed("Connect the T-Embed first.") }
            guard deviceCanUpdateOverLink else {
                return update = .failed("This T-Embed firmware can't update over Bluetooth yet. Flash \(rel.tag) over USB once (web flasher), then updates work from here.")
            }
            guard let fw = rel.firmware else { return update = .failed("\(rel.tag) has no firmware file.") }
            do {
                update = .downloading(0)
                let image = try await services.fetch(fw.url) { [weak self] p in self?.update = .downloading(p) }
                let sha = SHA256.hex(image)
                if let sums = rel.sums {
                    let text = String(decoding: try await services.fetch(sums.url, progress: nil), as: UTF8.self)
                    guard let want = SHA256Sums.parse(text)[fw.name] else { return update = .failed("\(fw.name) isn't in SHA256SUMS.") }
                    guard want == sha else { return update = .failed("The download is damaged (SHA-256 mismatch). Try again.") }
                }
                // ESP32 app images start with 0xE9.
                guard image.first == 0xE9, image.count > 100_000 else { return update = .failed("That file isn't a T-Embed firmware.") }
                logActivity("Updating T-Embed to \(rel.tag)")
                let started = Date()
                update = .sending(FirmwareSendProgress(sent: 0, total: image.count, resends: 0))
                try await link.sendFirmware(image, sha256: sha, version: rel.version?.description ?? rel.tag) { [weak self] p in
                    self?.update = .sending(p)
                }
                let secs = Int(Date().timeIntervalSince(started))
                update = .rebooting("Sent in \(secs / 60)m \(secs % 60)s. The T-Embed is restarting…")
                guard await waitForFirmware(rel.version) else {
                    return update = .failed("The T-Embed didn't come back on \(rel.tag). If it rolled back to the old firmware, try again over the cable or flash it over USB.")
                }
                logActivity("T-Embed is on \(rel.tag)")
            } catch {
                return update = .failed("Firmware update stopped: \(error). The T-Embed keeps its old firmware.")
            }
        }
        if plan.appNeeded, let ipa = rel.ipa {
            update = .installApp(SideStore.installURL(for: ipa.url) ?? ipa.url, rel.page)
        } else {
            update = .done(plan.firmwareNeeded ? "T-Embed updated to \(rel.tag)." : "Up to date.")
        }
    }

    /// After `ota.end` the T-Embed reboots, the link drops and comes back. Up to 2 minutes.
    private func waitForFirmware(_ want: SemVer?) async -> Bool {
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        for _ in 0..<120 {
            if isConnected, let v = deviceFirmwareVersion, want == nil || v == want! { return true }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return false
    }

    public func dismissUpdate() {
        if !update.busy { update = .idle }
    }

    // MARK: Find LilyGO

    /// Siren at full volume + flashing LED ring on the T-Embed until the knob or the app stops it.
    public func findDevice(_ on: Bool) {
        guard let link = requireLink() else { return }
        guard deviceInfo?.caps.contains("findme") ?? false else {
            return showToast("Update the T-Embed firmware for Find LilyGO")
        }
        link.send(Message("findme", id: link.makeID(), ["on": .bool(on)]))
        findingDevice = on
        if on { logActivity("Find LilyGO: ringing the T-Embed") }
    }

    func handleFindMeEvent(_ m: Message) {
        findingDevice = m.bool("on") ?? false
        if !findingDevice { logActivity("Find LilyGO stopped on the T-Embed") }
    }
}
