import Foundation

// MARK: - Captures, save sheet, files

extension AppModel {
    func handleCapture(_ c: Capture) {
        switch c.kind {
        case .sub: subListening = false
        case .ir: irLearning = false
        case .nfc:
            nfcReading = false
            let f = NFCFile.parse(c.fileText)
            lastCard = NFCCard(type: c.tagType ?? f.deviceType ?? "NFC tag", uid: c.uid ?? f.uid ?? "?", atqa: c.atqa ?? f.atqa ?? "—", sak: c.sak ?? f.sak ?? "—")
        default: break
        }
        cancelTask("captureWatch")
        switch c.save {
        case .phone?, .both?:
            // The user already picked iPhone / LittleFS + iPhone on the device.
            let loc: StorageLocation = c.save == .both ? .both : .phone
            let name = store.uniqueName(FileStore.sanitize(c.name), kind: c.kind == .other ? nil : c.kind)
            do {
                try store.save(name: name, kind: c.kind == .other ? nil : c.kind, data: Data(c.fileText.utf8), location: loc, meta: c.meta.isEmpty ? nil : c.meta)
                reloadFiles()
                showToast("Saved \(name) → \(loc.displayName)")
                logActivity("Saved \(name)")
            } catch { report(error, "save failed") }
        case .none?:
            break
        case nil:
            let name = store.uniqueName(FileStore.sanitize(c.name), kind: c.kind == .other ? nil : c.kind)
            pendingSave = PendingSave(capture: c, name: name, location: storageDefault == .sd ? .device : storageDefault)
        }
    }

    /// Save sheet "Save".
    public func commitSave(name rawName: String, location: StorageLocation) {
        guard let p = pendingSave else { return }
        pendingSave = nil
        let c = p.capture
        let kind: FileKind? = c.kind == .other ? nil : c.kind
        var name = FileStore.sanitize(rawName.isEmpty ? p.name : rawName)
        // Keep a matching extension (".rfid" is a valid NFC one); otherwise add the folder's default.
        if let k = kind, [FileKind.ir, .sub, .nfc].contains(k), FileKind(fileName: name) != k {
            let orig = (p.name as NSString).pathExtension
            name += "." + (FileKind(fileName: p.name) == k && !orig.isEmpty ? orig : k.rawValue)
        }
        let data = Data(c.fileText.utf8)
        let meta = c.meta.isEmpty ? nil : c.meta
        Task {
            var loc = location
            if location.hasDeviceCopy {
                if let link = self.isConnected ? self.link : nil {
                    let k = kind ?? FileKind(fileName: name)
                    do {
                        try await link.putFile(path: "\(k.devicePath)/\(name)", data: data)
                    } catch {
                        self.report(error, "upload failed, kept on iPhone")
                        loc = .phone
                    }
                } else {
                    loc = .phone
                }
            }
            do {
                try self.store.save(name: name, kind: kind, data: data, location: loc, meta: meta)
                self.reloadFiles()
                self.showToast("Saved \(name) → \(loc.displayName)")
                self.logActivity("Saved \(name)")
            } catch { self.report(error, "save failed") }
        }
    }

    public func discardSave() { pendingSave = nil }

    /// Tap on a file badge: DEVICE → IPHONE → BOTH → DEVICE (emulator `cycleWhere`).
    public func cycleLocation(_ entry: FileEntry) {
        guard entry.location != .sd, let link = requireLink(), !busyFiles.contains(entry.id) else { return }
        let next = entry.location.next
        busyFiles.insert(entry.id)
        Task {
            defer { self.busyFiles.remove(entry.id) }
            do {
                switch (entry.location, next) {
                case (.device, .phone):
                    let data = try await link.getFile(path: entry.devicePath)
                    try self.store.save(name: entry.name, kind: entry.kind, data: data, location: .phone)
                    try await link.remove(path: entry.devicePath)
                case (.phone, .both):
                    guard let data = self.store.data(for: entry) else { throw LinkError.badReply("no phone copy") }
                    try await link.putFile(path: entry.devicePath, data: data)
                    self.store.setLocation(entry, to: .both)
                case (.both, .device):
                    self.store.setLocation(entry, to: .device)
                default: break
                }
                self.reloadFiles()
                self.showToast("\(entry.name) → \(next.displayName)")
            } catch {
                self.report(error, entry.name)
            }
        }
    }

    /// "Sync favorites to device": every phone-only IR/Sub-GHz file → LittleFS.
    public func syncFavorites() {
        guard let link = requireLink() else { return }
        let todo = files.filter { $0.location == .phone && ($0.kind == .ir || $0.kind == .sub) }
        guard !todo.isEmpty else { return showToast("Everything already on device") }
        Task {
            var n = 0
            for e in todo {
                guard let d = self.store.data(for: e) else { continue }
                do {
                    try await link.putFile(path: e.devicePath, data: d)
                    self.store.setLocation(e, to: .both)
                    n += 1
                } catch {
                    self.report(error, e.name)
                    break
                }
            }
            self.reloadFiles()
            self.showToast("Synced \(n) favorites to device")
        }
    }

    public func deleteFile(_ entry: FileEntry) {
        if entry.location.hasDeviceCopy, entry.location != .sd, isConnected, let link {
            Task { try? await link.remove(path: entry.devicePath) }
        }
        store.remove(entry)
        reloadFiles()
    }

    /// `fs.ls` each LittleFS folder and reconcile badges.
    public func refreshDeviceFiles() async {
        guard let link, link.isReady else { return }
        for kind in [FileKind.ir, .sub, .nfc, .js, .badusb, .wd] {
            do {
                let list = try await link.list(path: kind.devicePath)
                store.reconcileDevice(kind: kind, deviceFiles: list)
            } catch LinkError.remote(let code, _) where code == "no_file" {
                store.reconcileDevice(kind: kind, deviceFiles: [])
            } catch {
                appendLog(.note, "fs.ls \(kind.devicePath): \(error)")
                if !link.isReady { return }
            }
        }
        reloadFiles()
    }

    /// LittleFS usage for the Settings meter (MB used, MB total).
    public var littlefsUsage: (used: Double, total: Double) {
        if let u = deviceInfo?.littlefsUsed, let t = deviceInfo?.littlefsTotal, t > 0 {
            return (Double(u) / 1_048_576, Double(t) / 1_048_576)
        }
        let dev = files.filter { $0.location.hasDeviceCopy && $0.location != .sd }.reduce(0) { $0 + max($1.size, 800) }
        return (1.1 + Double(dev) / 1_048_576, 4.0)
    }
}

// MARK: - PhoneFileServer (device browsing iphone:)

extension AppModel: PhoneFileServer {
    public func list(path: String) -> [RemoteFileInfo]? { store.phoneListing(path: path) }

    public func read(path: String) -> Data? {
        guard let (k, n) = FileStore.resolvePhonePath(path), let e = store.entry(kind: k, name: n) else { return nil }
        return store.data(for: e)
    }

    public func write(path: String, data: Data) -> Bool {
        guard let (k, n) = FileStore.resolvePhonePath(path) else { return false }
        let existing = store.entry(kind: k, name: n)
        let loc: StorageLocation = existing?.location.hasDeviceCopy == true ? .both : .phone
        guard (try? store.save(name: n, kind: k, data: data, location: loc)) != nil else { return false }
        reloadFiles()
        showToast("Saved \(n) → iPhone")
        logActivity("T-Embed saved \(n) to iPhone")
        return true
    }

    public func remove(path: String) -> Bool {
        guard let (k, n) = FileStore.resolvePhonePath(path), let e = store.entry(kind: k, name: n), e.location.hasPhoneCopy else { return false }
        if e.location == .both { store.setLocation(e, to: .device) } else { store.remove(e) }
        reloadFiles()
        return true
    }

    public func irSignal(file: String, button: String) -> IRSignal? {
        let name = (file as NSString).lastPathComponent
        let cands = [name, name + ".ir"]
        guard let e = files.first(where: { $0.kind == .ir && cands.contains($0.name) && $0.location.hasPhoneCopy }),
            let text = store.text(for: e)
        else { return nil }
        let sig = IRFile.parse(text).signal(named: button)
        if sig != nil { logActivity("T-Embed fetched \(e.name) › \(button)") }
        return sig
    }
}

// MARK: - Remotes / IR

extension AppModel {
    public var remoteFiles: [FileEntry] { files.filter { $0.kind == .ir } }

    public var irSearchResults: [IRDatabaseEntry] { IRDatabase.search(irSearch) }

    /// Parsed file for a remote (phone copy, cache, or fetched from the device).
    public func loadRemote(_ entry: FileEntry) async -> IRFile? {
        if let t = store.text(for: entry) { return IRFile.parse(t) }
        if let c = remoteCache[entry.id] { return c }
        guard isConnected, let link else { return nil }
        guard let d = try? await link.getFile(path: entry.devicePath) else { return nil }
        let f = IRFile.parse(String(decoding: d, as: UTF8.self))
        remoteCache[entry.id] = f
        return f
    }

    /// Cached synchronous variant for list rows.
    public func cachedRemote(_ entry: FileEntry) -> IRFile? {
        if let c = remoteCache[entry.id] { return c }
        guard let t = store.text(for: entry) else { return nil }
        let f = IRFile.parse(t)
        remoteCache[entry.id] = f
        return f
    }

    /// Sends exactly one signal (~12 bytes for parsed protocols), never the whole file.
    public func sendIR(remote: FileEntry, signal: IRSignal) {
        guard let link = requireLink() else { return }
        services.tap()
        let rname = RemoteLayout.displayName(fileName: remote.name)
        acStates[remote.id, default: ACState()].apply(ButtonRole.of(signal.name))
        Task {
            do {
                try await link.request(Outgoing.irTx(id: link.makeID(), signal: signal))
                self.logActivity("IR \(rname) › \(signal.name)")
            } catch { self.report(error, "IR") }
        }
    }

    /// "Learn from a real remote".
    public func learnIR() {
        guard let link = requireLink(), !irLearning else { return }
        irLearning = true
        showToast("Point the remote at the T-Embed and press a button")
        startCapture(link, Outgoing.irRx(id: link.makeID(), timeout: 10), timeout: 15) { [weak self] in self?.irLearning = false }
    }

    /// Generic phone-initiated capture: request, then wait for `cap` (handled in `handleCapture`).
    func startCapture(_ link: DeviceLink, _ m: Message, timeout: Double, onFail: @escaping @MainActor () -> Void) {
        Task {
            do {
                try await link.request(m, terminal: ["ok", "cap"], timeout: timeout)
            } catch {
                onFail()
                self.report(error, m.type)
                return
            }
        }
        after(timeout + 20, key: "captureWatch") { onFail() }
    }

    /// IR DB "Add".
    public func addFromDatabase(_ e: IRDatabaseEntry) {
        let name = store.uniqueName(e.fileName, kind: .ir)
        let data = Data(e.file.serialized().utf8)
        let want = storageDefault == .sd ? StorageLocation.device : storageDefault
        irSearch = ""
        Task {
            var loc = want
            if want.hasDeviceCopy {
                if self.isConnected, let link = self.link {
                    do { try await link.putFile(path: "\(FileKind.ir.devicePath)/\(name)", data: data) } catch {
                        self.report(error, "upload failed, kept on iPhone")
                        loc = .phone
                    }
                } else {
                    loc = .phone
                }
            }
            if !want.hasPhoneCopy && loc == .device {
                self.remoteCache["ir/\(name)"] = e.file
            }
            do {
                try self.store.save(name: name, kind: .ir, data: data, location: loc)
                self.reloadFiles()
                self.showToast("Added \(e.title)")
            } catch { self.report(error, "save failed") }
        }
    }
}

// MARK: - Sub-GHz, NFC

extension AppModel {
    public var subFiles: [FileEntry] { files.filter { $0.kind == .sub } }

    public func recordSub() {
        guard let link = requireLink(), !subListening else { return }
        subListening = true
        let f = Double(subFreq) ?? 433.92
        startCapture(link, Outgoing.subRx(id: link.makeID(), freqMHz: f), timeout: 40) { [weak self] in self?.subListening = false }
    }

    /// Device copy → `sub.tx` its path; phone-only → upload to `psram:` first (never stream live).
    public func sendSub(_ entry: FileEntry) {
        guard let link = requireLink(), !busyFiles.contains(entry.id) else { return }
        busyFiles.insert(entry.id)
        Task {
            defer { self.busyFiles.remove(entry.id) }
            do {
                var path = entry.devicePath
                if !entry.location.hasDeviceCopy || entry.location == .sd {
                    guard let d = self.store.data(for: entry) else { throw LinkError.badReply("no phone copy") }
                    try await link.putFile(path: EmbedLinkProtocol.psramPath, data: d)
                    path = EmbedLinkProtocol.psramPath
                }
                if entry.location == .sd { path = "/sd/\(entry.kind.folder)/\(entry.name)" }
                try await link.request(Outgoing.subTx(id: link.makeID(), path: path, repeats: 3), timeout: 15)
                self.logActivity("Sub-GHz TX \(entry.name)")
                self.showToast("📡 Sent \(entry.name)")
            } catch { self.report(error, "Sub-GHz TX") }
        }
    }

    public func readNFC() {
        guard let link = requireLink(), !nfcReading else { return }
        nfcReading = true
        startCapture(link, Outgoing.nfcRead(id: link.makeID()), timeout: 30) { [weak self] in self?.nfcReading = false }
    }

    public func writeNFC() {
        guard let link = requireLink(), !nfcWriting else { return }
        let raw = nfcURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return showToast("Enter a link first") }
        let uri = raw.contains("://") ? raw : "https://" + raw
        nfcWriting = true
        Task {
            defer { self.nfcWriting = false }
            do {
                try await link.request(Outgoing.nfcWriteURI(id: link.makeID(), uri: uri), timeout: 30)
                self.showToast("✅ NFC sticker written")
                self.logActivity("Wrote NFC card: \(raw)")
            } catch { self.report(error, "NFC write") }
        }
    }
}

// MARK: - Visualizer

extension AppModel {
    public func toggleViz() {
        if vizOn { stopViz(notify: true) } else {
            guard requireLink() != nil else { return }
            startViz(notify: true)
        }
    }

    func startViz(notify: Bool) {
        let ok = services.startMicrophone { [weak self] samples, rate in
            guard let self else { return }
            if Int(self.analyzer.sampleRate) != Int(rate) { self.analyzer = SpectrumAnalyzer(sampleRate: rate) }
            self.analyzer.push(samples)
        }
        guard ok else { return showToast("Microphone not available — allow it in Settings") }
        vizOn = true
        vizBeats = 0
        logActivity("Visualizer on (mic)")
        if notify { link?.send(Outgoing.viz(on: true)) }
        tasks["vizLoop"]?.cancel()
        tasks["vizLoop"] = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(50_000_000 * (self?.timeScale ?? 1)))  // 20 Hz
                guard let self, self.vizOn else { return }
                self.vizTick()
            }
        }
    }

    func vizTick() {
        let f = analyzer.analyze()
        vizBands = f.bands
        guard isConnected, let link else { return }
        link.send(Outgoing.vizFrame(levels: f.leds, beat: f.beat))
        if f.beat {
            vizBeats += 1
            if vizIRSync && vizBeats % 4 == 0 { sendRandomStripColor() }
        }
    }

    /// "Sync IR LED strip": a color change every 4 beats via the first LED-strip remote.
    func sendRandomStripColor() {
        guard let link else { return }
        for e in remoteFiles {
            guard let f = cachedRemote(e) ?? remoteCache[e.id] else { continue }
            let layout = RemoteLayout(file: f, fileName: e.name)
            guard layout.kind == .led, let (sig, _) = layout.ledColorSignals.randomElement() else { continue }
            link.send(Outgoing.irTx(id: link.makeID(), signal: sig))
            return
        }
    }

    func stopViz(notify: Bool) {
        vizOn = false
        cancelTask("vizLoop")
        services.stopMicrophone()
        vizBands = [Float](repeating: 0, count: 16)
        if notify, isConnected { link?.send(Outgoing.viz(on: false)) }
    }
}

// MARK: - Fake call

extension AppModel {
    /// "Ring now" / "In 5 sec".
    public func fakeCall(delay: Int) {
        scheduleCall(name: callName.isEmpty ? "Mom" : callName, delay: delay, fromDevice: false)
    }

    func scheduleCall(name: String, delay: Int, fromDevice: Bool) {
        if !fromDevice {
            showToast(delay > 0 ? "📞 \(name) will call in \(delay)s — lock your phone" : "📞 Ringing…")
        }
        logActivity("Fake call: \(name)")
        after(Double(delay), key: "call") { [weak self] in
            guard let self else { return }
            if !self.services.reportIncomingCall(name: name) { self.fallbackCall = name }
        }
    }

    public func endFallbackCall() { fallbackCall = nil }
}

// MARK: - Finder

extension AppModel {
    public func scanBluetooth() {
        guard let link = requireLink(), !finderScanning else { return }
        stopTracking()
        finderScanning = true
        foundDevices = []
        Task {
            defer { self.finderScanning = false }
            do { try await link.request(Outgoing.btScan(id: link.makeID(), duration: 4), timeout: 12) } catch {
                if case LinkError.timeout = error { return }  // keep whatever was found
                self.report(error, "scan")
            }
        }
    }

    public func track(_ d: FoundDevice) {
        guard let link = requireLink() else { return }
        tracking = TrackState(mac: d.mac, rssi: d.rssi)
        logActivity("Tracking \(d.name)")
        Task {
            do { try await link.request(Outgoing.btTrack(id: link.makeID(), mac: d.mac)) } catch {
                self.tracking = nil
                self.report(error, "track")
            }
        }
    }

    public func stopTracking() {
        guard let t = tracking else { return }
        tracking = nil
        if isConnected { link?.send(Outgoing.btTrackStop()) }
        if t.heat > 0.86, let d = foundDevices.first(where: { $0.mac == t.mac }) { logActivity("Found \(d.name) 🎉") }
    }

    public var trackedDevice: FoundDevice? {
        guard let t = tracking else { return nil }
        return foundDevices.first { $0.mac == t.mac } ?? FoundDevice(mac: t.mac, name: t.mac, rssi: t.rssi)
    }
}

// MARK: - Wardrive / GPS

extension AppModel {
    public func toggleWardrive() {
        if wardrive.running {
            Task { await self.stopWardrive() }
            return
        }
        guard requireLink() != nil else { return }
        Task {
            if let err = await self.startWardrive(mode: "WiFi") { self.showToast(err) }
        }
    }

    /// Starts Bruce's wardriving on the T-Embed fed by the phone's GPS. `mode`: WiFi, BLE or WiFi+BLE.
    /// Returns nil on success, else a message for the user.
    public func startWardrive(mode: String) async -> String? {
        guard isConnected, let link else { return "⚠️ T-Embed not connected" }
        if wardrive.running { return nil }
        if !gpsFromPhone { setGPSFromPhone(true) }
        do {
            try await link.request(Outgoing.wdStart(id: link.makeID(), mode: mode), timeout: 8)
            if !wardrive.running {
                wardrive.running = true
                wardrive.networks = []
                wardrive.trail = []
                wardrive.mode = mode
                logActivity("Wardrive started (\(mode))")
            }
            return nil
        } catch LinkError.remote(let code, _) where code == "denied" {
            // Firmware starts wardriving on the device only (PROTOCOL.md proposals, firmware item 10).
            return "Start it on the T-Embed: GPS › Wardriving (GPS Source: iPhone)"
        } catch {
            return "⚠️ wardrive: \(error)"
        }
    }

    /// Stops wardriving on the device and saves the log.
    public func stopWardrive() async {
        guard wardrive.running else { return }
        if let link {
            do { try await link.request(Outgoing.wdStop(id: link.makeID())) } catch { appendLog(.note, "wd.stop: \(error)") }
        }
        finishWardrive()
    }

    func finishWardrive() {
        guard wardrive.running else { return }
        wardrive.running = false
        let n = wardrive.networks.count
        if n > 0 {
            let name = store.uniqueName(WigleCSV.fileName(count: n), kind: .wd)
            if storageDefault.hasPhoneCopy {
                let csv = WigleCSV.csv(wardrive.networks)
                _ = try? store.save(name: name, kind: .wd, data: Data(csv.utf8), location: storageDefault == .both ? .both : .phone)
                reloadFiles()
            }
            showToast("Log saved → \((storageDefault == .sd ? .device : storageDefault).displayName)")
            logActivity("Wardrive saved (\(n))")
        }
        persistWardriveProgress()
    }

    func addNetwork(_ n: WardriveNetwork) {
        var net = n
        if net.lat == nil, let f = lastFix {
            net.lat = f.lat
            net.lon = f.lon
        }
        let r = wardrive.add(net)
        for a in r.newAchievements { showToast("🏆 " + a.toast) }
        if let l = r.leveledUpTo { showToast("⬆️ Level \(l)!") }
        if r.isNew && wardrive.networks.count % 10 == 0 { persistWardriveProgress() }
    }

    func persistWardriveProgress() {
        defaults.set(wardrive.xp, forKey: K.xp)
        defaults.set(wardrive.achievements.map(\.rawValue), forKey: K.ach)
    }

    /// gps.want on/off from the device: stream phone GPS at 1 Hz.
    func setGPSStreaming(_ on: Bool) {
        if on {
            services.startLocation { [weak self] fix in self?.handleFix(fix, real: true) }
            if useSimulator {
                // Simulated walk when the phone has no fix (no permission, indoors, demo).
                var pos = lastFix ?? GPSFix(lat: 52.3702, lon: 4.8952, alt: 4, acc: 4)
                var dir = Double.random(in: 0..<(2 * .pi))
                tasks["gpsSim"]?.cancel()
                tasks["gpsSim"] = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 * (self?.timeScale ?? 1)))
                        guard let self else { return }
                        if let r = self.lastRealFix, Date().timeIntervalSince(r) < 5 { continue }
                        dir += Double.random(in: -0.5...0.5)
                        pos.lat += sin(dir) * 0.00008
                        pos.lon += cos(dir) * 0.00012
                        pos.timestamp = Date()
                        pos.speed = 1.3
                        self.handleFix(pos, real: false)
                    }
                }
            }
        } else {
            services.stopLocation()
            cancelTask("gpsSim")
        }
    }

    func handleFix(_ fix: GPSFix, real: Bool) {
        if real { lastRealFix = Date() }
        lastFix = fix
        if wardrive.running { wardrive.addFix(fix) }
        guard isConnected, let link else { return }
        let now = Date()
        if now.timeIntervalSince(lastGPSSent) >= 0.95 * timeScale {
            lastGPSSent = now
            link.send(Outgoing.gps(fix))
        }
    }

    /// CSV for export/upload: the running/last session, or the newest saved log.
    public func latestWardriveCSV() -> (name: String, data: Data)? {
        if !wardrive.networks.isEmpty {
            return (WigleCSV.fileName(count: wardrive.networks.count), Data(WigleCSV.csv(wardrive.networks).utf8))
        }
        guard let e = files.filter({ $0.kind == .wd && $0.location.hasPhoneCopy }).max(by: { $0.modified < $1.modified }),
            let d = store.data(for: e)
        else { return nil }
        return (e.name, d)
    }

    public func uploadToWigle() {
        let token = wigleToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return showToast("Add your WiGLE API token in Settings first") }
        guard let (name, data) = latestWardriveCSV() else { return showToast("No wardrive log yet") }
        let n = max(0, String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).count - 2)
        Task {
            do {
                _ = try await self.services.uploadToWigle(csv: data, fileName: name, token: token)
                self.showToast("☁️ Uploaded \(n) networks to WiGLE")
            } catch { self.report(error, "WiGLE upload") }
        }
    }
}

// MARK: - Terminal

extension AppModel {
    public static let terminalChips = ["help", "ls", "df", "top", "neofetch", "ir tx lg power", "led rainbow", "bt scan"]

    static let helpText = """
        commands:
          ls [/littlefs|/iphone]   list files          cat <file>   show a file
          df                       storage usage       storage [device|iphone|both]
          ir tx <remote> <button>  send IR             ir rx        capture IR
          subghz rx [freq]         record sub-GHz      nfc read     read a card
          bt scan                  find BLE devices    led <color|rainbow|off>
          wardrive [start|stop]    neofetch  uptime  free  whoami  reboot  clear
        """

    func termPrint(_ text: String, _ style: TermLine.Style = .normal) {
        for l in text.split(separator: "\n", omittingEmptySubsequences: false) {
            termLines.append(TermLine(text: String(l), style: style))
        }
        if termLines.count > 400 { termLines.removeFirst(termLines.count - 400) }
    }

    public func runTerminal(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        termHistory.append(line)
        termHistoryIndex = termHistory.count
        termPrint("bruce@t-embed:~$ " + line, .cmd)
        let cmd = line.split(separator: " ").first.map(String.init) ?? ""
        if cmd == "clear" {
            termLines = []
            return
        }
        if cmd == "help" {
            termPrint(Self.helpText, .dim)
            return
        }
        guard isConnected, let link else {
            termPrint("error: not connected to T-Embed (tap Connect on Home)", .err)
            return
        }
        let firstOutput = termLines.endIndex
        Task {
            do {
                let code = try await link.shell(line) { data in
                    var d = data
                    if d.hasSuffix("\n") { d.removeLast() }
                    self.termPrint(d)
                }
                if code != 0 {
                    let from = max(0, min(firstOutput, self.termLines.count))
                    for i in from..<self.termLines.count where self.termLines[i].style == .normal { self.termLines[i].style = .err }
                }
            } catch {
                self.termPrint("error: \(error)", .err)
            }
        }
    }

    /// History navigation (↑ / ↓ buttons).
    public func termHistory(step: Int) -> String {
        guard !termHistory.isEmpty else { return "" }
        termHistoryIndex = max(0, min(termHistory.count, termHistoryIndex + step))
        return termHistoryIndex < termHistory.count ? termHistory[termHistoryIndex] : ""
    }
}
