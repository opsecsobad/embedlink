import Foundation
import Observation

/// UI-facing types.
public struct Toast: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public var text: String
}

public struct ActivityItem: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public var text: String
    public var date: Date
    public var timeText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

public struct AlarmOverlay: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var sound: AlarmSound
    /// Imported sound to play instead (Find Phone / test; the leash always talks).
    public var custom: String? = nil
    /// Started by the device (Find Phone) → stopping it notifies the device.
    public var fromDevice: Bool
}

public struct PendingSave: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public var capture: Capture
    public var name: String
    public var location: StorageLocation
}

public struct NFCCard: Equatable, Sendable {
    public var type: String
    public var uid: String
    public var atqa: String
    public var sak: String
}

public struct TermLine: Equatable, Identifiable, Sendable {
    public enum Style: Sendable { case normal, cmd, err, dim, acc }
    public let id = UUID()
    public var text: String
    public var style: Style
}

public struct LogLine: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public var dir: LogDirection
    public var text: String
}

/// All app state and actions. Views are thin renderings of this model.
/// Platform specifics come in through `PlatformServices`; the device through `DeviceLink`.
@MainActor
@Observable
public final class AppModel {
    public enum Tab: String, CaseIterable, Sendable { case home, remotes, finder, wardrive, terminal, agent }

    public enum LinkStatus: Equatable, Sendable {
        case disconnected, unavailable(String), scanning, connecting, handshaking, connected
        public var isConnected: Bool { self == .connected }
    }

    // MARK: dependencies
    @ObservationIgnored public let services: PlatformServices
    @ObservationIgnored public let store: FileStore
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored public internal(set) var link: DeviceLink?
    @ObservationIgnored var bleTransport: LinkTransport?
    @ObservationIgnored var hwTransport: DualTransport?
    /// The physical link in use while connected (Bluetooth or the USB cable).
    public internal(set) var linkMedium: LinkMedium?
    // v0.11 Phone Keyboard / payloads / Screen tab / look + lock (AppModel+Pixel.swift)
    public var kbdOS: KeyboardOS = .windows
    public var kbdLive = true
    public internal(set) var kbdTyped = ""
    public internal(set) var payloads: [String] = []
    public internal(set) var payloadRunning: String?
    public internal(set) var screenFrame: ScreenFrame?
    public internal(set) var screenFPS: Double = 0
    public internal(set) var screenError: String?
    /// v0.13.3: the device pushes screen changes (cable) instead of the phone polling.
    public internal(set) var screenPush = false
    @ObservationIgnored var screenFrames = 0
    @ObservationIgnored var screenSince = Date()
    @ObservationIgnored var screenSeq = 0
    @ObservationIgnored var screenShown = 0
    @ObservationIgnored var screenWatchers = 0
    @ObservationIgnored var screenDelta = ScreenDelta()
    @ObservationIgnored var screenNeedsKey = true
    @ObservationIgnored var mouseAcc: (dx: Double, dy: Double, w: Double) = (0, 0, 0)
    @ObservationIgnored var mouseFlushAt: Date = .distantPast
    @ObservationIgnored var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var userWantsConnection = false
    @ObservationIgnored var wasConnected = false
    @ObservationIgnored var analyzer = SpectrumAnalyzer()
    @ObservationIgnored var vizBeats = 0
    @ObservationIgnored var lastGPSSent = Date.distantPast
    @ObservationIgnored var lastRealFix: Date?
    @ObservationIgnored var remoteCache: [String: IRFile] = [:]
    @ObservationIgnored var termHistoryIndex = 0
    /// Short timings for tests.
    @ObservationIgnored public var timeScale: Double = 1

    // MARK: navigation / overlays
    public var tab: Tab = .home
    public internal(set) var toast: Toast?
    public internal(set) var alarm: AlarmOverlay?
    public var pendingSave: PendingSave?
    public var fallbackCall: String?

    // MARK: link
    public internal(set) var linkStatus: LinkStatus = .disconnected
    public internal(set) var linkRSSI: Int?
    public internal(set) var battery: Int?
    public internal(set) var deviceScreen: String?
    public internal(set) var deviceInfo: DeviceInfo?
    /// v0.14 Update: progress of "Update" and the newest release seen.
    public internal(set) var update: UpdateStep = .idle
    public internal(set) var latestRelease: GitHubRelease?
    /// The app's own version (set by the app from its bundle; nil in tests).
    public var appVersion: SemVer?
    /// v0.14 Find LilyGO: the T-Embed is ringing.
    public internal(set) var findingDevice = false
    /// v0.14 RF Chat (history lives here while the app runs).
    public internal(set) var rfChat = RFChatState()
    /// v0.15 NFC business card, last card analyzer result, USB Drop, plugin store, device theme.
    public internal(set) var nfcCard = NFCCardState()
    public internal(set) var lastCardScan: NFCScan?
    public internal(set) var usbDrop = USBDropState()
    public internal(set) var installedScripts: [String] = []
    public internal(set) var deviceTheme = ""
    public var pluginSources: [PluginSource] = [] {
        didSet { defaults.set(try? JSONEncoder().encode(pluginSources), forKey: K.plugins) }
    }
    public internal(set) var activity: [ActivityItem] = []
    public internal(set) var linkLog: [LogLine] = []
    public internal(set) var mock: MockPeripheral?
    public internal(set) var useSimulator: Bool

    // MARK: settings (persisted)
    public internal(set) var storageDefault: StorageLocation
    public internal(set) var keepAlive: Bool
    public internal(set) var alarmSound: AlarmSound
    /// Imported alarm sound (file name in sounds/), used instead of `alarmSound` when set.
    public internal(set) var customSound: String?
    public internal(set) var customSounds: [String] = []
    public internal(set) var leashOn: Bool
    public internal(set) var leashMeters: Int
    public internal(set) var gpsFromPhone: Bool
    public var wigleToken: String { didSet { defaults.set(wigleToken, forKey: K.wigle) } }
    public var callName: String { didSet { defaults.set(callName, forKey: K.callName) } }
    public var nfcURL: String { didSet { defaults.set(nfcURL, forKey: K.nfcURL) } }
    public internal(set) var vizMode: VizMode
    public internal(set) var vizIRSync: Bool
    public internal(set) var knobMode: KnobMode = .volume

    // MARK: files
    public internal(set) var files: [FileEntry] = []
    public internal(set) var busyFiles: Set<String> = []

    // MARK: features
    public var subFreq = "433.92"
    public static let subFreqs = ["315.00", "433.92", "868.35", "915.00"]
    public internal(set) var subListening = false
    public internal(set) var nfcReading = false
    public internal(set) var nfcWriting = false
    public internal(set) var lastCard: NFCCard?
    public internal(set) var irLearning = false
    public var irSearch = ""
    public var acStates: [String: ACState] = [:]
    public internal(set) var vizOn = false
    public internal(set) var vizBands = [Float](repeating: 0, count: 16)
    public internal(set) var finderScanning = false
    public internal(set) var foundDevices: [FoundDevice] = []
    public internal(set) var tracking: TrackState?
    public internal(set) var wardrive = WardriveSession()
    public internal(set) var lastFix: GPSFix?
    public internal(set) var termLines: [TermLine] = []
    public internal(set) var termHistory: [String] = []
    /// `lilygo` commands the Agent ran (newest first).
    public internal(set) var agentLog: [AgentLogLine] = []
    public private(set) var agentAwake = false

    // MARK: Bruce remote / dim mode
    public internal(set) var bruceMenu: BruceMenu?
    public internal(set) var bruceBusy = false
    public internal(set) var screenOff = false
    /// Feature last started on the T-Embed with `runBruce` (label path), until stopped.
    public internal(set) var bruceRun: [String]?
    /// v0.13: text the running feature shows on the T-Embed (`scr.text`), top to bottom.
    public internal(set) var featureLines: [String] = []
    var featureCRC = 0
    /// v0.13.1: Bruce is waiting for typed text (its keyboard) while the phone drives it over the cable.
    public internal(set) var devicePrompt: DevicePrompt?

    // MARK: v0.6 remote control (custom portal HTML, custom lists)
    /// Active Evil Portal template file name under /littlefs/portals ("" = Bruce default).
    public internal(set) var portalTemplate: String = ""
    /// Portal template files on the device (from fs.ls of /littlefs/portals).
    public internal(set) var portalTemplates: [String] = []
    /// Beacon-SPAM custom SSID list (one per line) staged in the app; uploaded to the device.
    public var beaconSSIDs: String = ""
    public internal(set) var beaconListOnDevice = false
    /// BLE-spam custom names by NVS namespace ("bs_sp", "bs_bn"), as read from the device.
    public internal(set) var blespamNames: [String: [String]] = [:]
    public internal(set) var ctrlBusy = false

    // MARK: v0.6 direct commands (headless CLI, "like IR")
    public internal(set) var directConsole: [String] = []
    public internal(set) var directTitle: String = ""
    public internal(set) var directRunning = false

    // MARK: v0.6 device file manager
    public internal(set) var fsPath: String = AppModel.fsRoot
    public internal(set) var fsEntries: [RemoteFileInfo] = []
    public internal(set) var fsLoading = false
    public internal(set) var fsError: String?

    // MARK: v0.6 wardrive import (plot past/local drives)
    public internal(set) var wardriveImporting = false
    public internal(set) var wardriveLoaded = false

    // MARK: v0.6 headless Wi-Fi scan (list nearby APs)
    public internal(set) var wifiScanResults: [ScannedAP] = []
    public internal(set) var wifiScanning = false

    // MARK: v0.6.6 Evil Portal (set AP name from phone, see captured creds live)
    public internal(set) var portalOn = false
    public internal(set) var portalStarting = false
    public internal(set) var portalSSID = ""
    public internal(set) var portalIP = ""
    public internal(set) var portalCredsFile: String?
    public internal(set) var portalCreds: [PortalCred] = []
    /// v0.7: the T-Embed kept the BLE link up but limited it to STOP (Wi-Fi low on RAM during the portal).
    public internal(set) var linkLimited = false
    /// v0.7.1: the T-Embed dropped the BLE link to give the Evil Portal all of its RAM. The portal keeps running
    /// on the device; the phone reconnects automatically once it is stopped there. The banner stays up meanwhile.
    public internal(set) var portalReleased = false

    // MARK: system monitor (task manager)
    public internal(set) var sysSnapshot: SystemSnapshot?
    /// Last ~2 minutes for the charts.
    public internal(set) var sysHistory: [SystemSample] = []
    public internal(set) var sysError: String?
    /// The firmware has no `sys` message: reduced view from `meminfo`.
    public internal(set) var sysLegacy = false
    public var sysTaskSort: SystemSnapshot.TaskSort = .cpu
    /// Heap from the last `status` message.
    public internal(set) var deviceHeap: Int?

    enum K {
        static let storage = "el.storage", keep = "el.keepAlive", sound = "el.alarmSound", customSound = "el.customSound", leash = "el.leash", leashM = "el.leashM"
        static let gps = "el.gpsPhone", wigle = "el.wigleToken", callName = "el.callName", nfcURL = "el.nfcURL", vizMode = "el.vizMode"
        static let vizIR = "el.vizIR", sim = "el.simulator", seeded = "el.seeded", xp = "el.wdXP", ach = "el.wdAch"
        static let auto = "el.auto"
        static let plugins = "el.pluginSources"
    }

    public init(services: PlatformServices, storeRoot: URL, defaults: UserDefaults = .standard, seedSamples: Bool = true) {
        self.services = services
        self.defaults = defaults
        store = FileStore(root: storeRoot)
        storageDefault = StorageLocation(rawValue: defaults.string(forKey: K.storage) ?? "") ?? .both
        keepAlive = defaults.object(forKey: K.keep) as? Bool ?? true
        alarmSound = AlarmSound(rawValue: defaults.string(forKey: K.sound) ?? "") ?? .siren
        customSound = defaults.string(forKey: K.customSound)
        leashOn = defaults.bool(forKey: K.leash)
        leashMeters = defaults.object(forKey: K.leashM) as? Int ?? 8
        gpsFromPhone = defaults.object(forKey: K.gps) as? Bool ?? true
        wigleToken = defaults.string(forKey: K.wigle) ?? ""
        callName = defaults.string(forKey: K.callName) ?? "Mom"
        nfcURL = defaults.string(forKey: K.nfcURL) ?? "instagram.com/yourhandle"
        vizMode = VizMode(rawValue: defaults.string(forKey: K.vizMode) ?? "") ?? .pulse
        vizIRSync = defaults.bool(forKey: K.vizIR)
        useSimulator = defaults.bool(forKey: K.sim)
        wardrive.xp = defaults.integer(forKey: K.xp)
        wardrive.achievements = (defaults.stringArray(forKey: K.ach) ?? []).compactMap(Achievement.init(rawValue:))
        pluginSources = (defaults.data(forKey: K.plugins)).flatMap { try? JSONDecoder().decode([PluginSource].self, from: $0) }
            ?? [PluginSource.bruceOfficial]

        if seedSamples && !defaults.bool(forKey: K.seeded) {
            for s in IRDatabase.sampleFiles() where s.location.hasPhoneCopy {
                _ = try? store.save(name: s.name, data: Data(s.text.utf8), location: .phone)
            }
            defaults.set(true, forKey: K.seeded)
        }
        store.rescan()
        reloadSounds()
        files = store.entries
        termLines = [
            TermLine(text: "EmbedLink terminal · talks to bruce@t-embed over BLE", style: .dim),
            TermLine(text: "type 'help' — or tap a chip above", style: .dim),
        ]
    }

    // MARK: - helpers

    public var isConnected: Bool { linkStatus.isConnected }

    public func showToast(_ text: String) {
        let t = Toast(text: text)
        toast = t
        after(2.2, key: "toast") { [weak self] in
            if self?.toast?.id == t.id { self?.toast = nil }
        }
    }

    public func logActivity(_ text: String) {
        activity.insert(ActivityItem(text: text, date: Date()), at: 0)
        if activity.count > 6 { activity.removeLast(activity.count - 6) }
    }

    func requireLink() -> DeviceLink? {
        guard isConnected, let link else {
            showToast("⚠️ T-Embed not connected")
            return nil
        }
        return link
    }

    func after(_ seconds: Double, key: String? = nil, _ body: @escaping @MainActor () -> Void) {
        let ns = UInt64(max(0, seconds * timeScale) * 1_000_000_000)
        let t = Task { @MainActor in
            try? await Task.sleep(nanoseconds: ns)
            if !Task.isCancelled { body() }
        }
        if let key {
            tasks[key]?.cancel()
            tasks[key] = t
        }
    }

    func cancelTask(_ key: String) {
        tasks[key]?.cancel()
        tasks[key] = nil
    }

    func reloadFiles() { files = store.entries }

    func report(_ error: Error, _ what: String) {
        showToast("⚠️ \(what): \(error)")
    }

    // MARK: - connection

    /// Home card "Connect" / "Disconnect".
    public func toggleConnection() {
        if userWantsConnection { disconnect() } else { connect() }
    }

    public func connect() {
        tearDownLink()
        let transport: LinkTransport
        if useSimulator {
            let m = mock ?? MockPeripheral(timeScale: timeScale)
            mock = m
            transport = m
        } else if let b = bleTransport ?? services.makeBLETransport() {
            bleTransport = b
            if let d = hwTransport {
                transport = d
            } else if let u = services.makeUSBTransport() {
                // v0.10: the USB cable (camera adapter) beside Bluetooth; the cable wins when plugged in.
                let d = DualTransport(ble: b, usb: u)
                d.onMediumChange = { [weak self] m in self?.mediumChanged(m) }
                hwTransport = d
                transport = d
            } else {
                transport = b
            }
        } else {
            showToast("Bluetooth is not available here — try the simulated T-Embed in Settings")
            return
        }
        let l = DeviceLink(transport: transport)
        l.phoneFiles = self
        l.onEvent = { [weak self] e in self?.handle(e) }
        l.onState = { [weak self] s in self?.transportChanged(s) }
        l.onLog = { [weak self] d, t in self?.appendLog(d, t) }
        link = l
        userWantsConnection = true
        defaults.set(true, forKey: K.auto)
        updateKeepAlive()
        l.start()
        transportChanged(transport.state)
    }

    /// App launch: reconnect if the user was connected last time.
    public func autoConnectIfNeeded() {
        guard !userWantsConnection, defaults.bool(forKey: K.auto) else { return }
        connect()
    }

    /// Picks up files dropped into Documents/<kind>/ via the Files app.
    public func refreshLocalFiles() {
        store.rescan()
        reloadFiles()
    }

    /// `.fileImporter` / "Open in EmbedLink": stores a phone copy and returns the entry.
    @discardableResult
    public func importFile(name: String, data: Data) -> FileEntry? {
        let r = importFiles([(name, data)])
        return r.first
    }

    /// The "+" buttons: imports files, optionally only the kinds a screen works with.
    /// Each file gets a phone copy; with Default save = Device/Both it's also uploaded to the T-Embed (if connected).
    @discardableResult
    public func importFiles(_ files: [(name: String, data: Data)], accept: Set<FileKind>? = nil) -> [FileEntry] {
        var added: [FileEntry] = []
        var rejected: [String] = []
        for (name, data) in files {
            let kind = FileKind(fileName: name)
            guard kind != .other, accept?.contains(kind) ?? true else {
                rejected.append(name)
                continue
            }
            let unique = store.uniqueName(FileStore.sanitize(name), kind: kind)
            do {
                let e = try store.save(name: unique, kind: kind, data: data, location: .phone)
                remoteCache[e.id] = nil
                added.append(e)
                logActivity("Imported \(e.name)")
            } catch {
                report(error, "Import failed")
            }
        }
        reloadFiles()
        if !rejected.isEmpty {
            let want = accept.map { $0.map(\.extensionsText).sorted().joined(separator: ", ") } ?? "ir, sub, nfc, rfid, js, txt, csv"
            showToast("⚠️ Skipped \(rejected.count == 1 ? rejected[0] : "\(rejected.count) files") — expected \(want)")
        } else if added.count == 1 {
            showToast("📥 Imported \(added[0].name)")
        } else if added.count > 1 {
            showToast("📥 Imported \(added.count) files")
        }
        if storageDefault.hasDeviceCopy, storageDefault != .sd, isConnected, let link, !added.isEmpty {
            let todo = added
            Task {
                for e in todo {
                    guard let d = self.store.data(for: e), d.count <= EmbedLinkProtocol.maxFileBytes else { continue }
                    do {
                        try await link.putFile(path: e.devicePath, data: d)
                        self.store.setLocation(e, to: .both)
                    } catch {
                        self.report(error, "\(e.name) kept on iPhone")
                        break
                    }
                }
                self.reloadFiles()
            }
        }
        return added
    }

    public func disconnect() {
        let was = isConnected
        userWantsConnection = false
        defaults.set(false, forKey: K.auto)
        tearDownLink()
        linkStatus = .disconnected
        linkLimited = false
        portalReleased = false
        updateKeepAlive()
        if was { logActivity("Disconnected from T-Embed") }
    }

    func tearDownLink() {
        if let l = link {
            l.onEvent = nil
            l.onState = nil
            l.stop()
        }
        link = nil
        for k in ["rssi", "timesync", "gpsSim", "vizLoop"] { cancelTask(k) }
        resetLinkScopedState()
    }

    func resetLinkScopedState() {
        linkRSSI = nil
        subListening = false
        nfcReading = false
        nfcWriting = false
        irLearning = false
        finderScanning = false
        tracking = nil
        bruceMenu = nil
        bruceBusy = false
        screenOff = false  // the device turns its screen back on when the link drops
        sysLegacy = false  // the next device may have a different firmware
        sysSnapshot = nil
        sysHistory = []
        if vizOn { stopViz(notify: false) }
        if wardrive.running { finishWardrive() }
        services.stopLocation()
        wasConnected = false
    }

    /// Settings › "Simulated T-Embed (demo)".
    public func setUseSimulator(_ on: Bool) {
        guard on != useSimulator else { return }
        let reconnect = userWantsConnection
        disconnect()
        useSimulator = on
        defaults.set(on, forKey: K.sim)
        if !on { mock = nil }
        if reconnect || on { connect() }
    }

    func mediumChanged(_ m: LinkMedium?) {
        let old = linkMedium
        linkMedium = m
        if let m, old != nil, old != m { logActivity("Link moved to \(m.rawValue)") }
    }

    func transportChanged(_ s: TransportState) {
        switch s {
        case .idle: linkStatus = userWantsConnection ? .scanning : .disconnected
        case .unavailable(let why): linkStatus = .unavailable(why)
        case .scanning: linkStatus = .scanning
        case .connecting: linkStatus = .connecting
        case .ready:
            if linkStatus != .handshaking && linkStatus != .connected {
                linkStatus = .handshaking
                Task { await self.handshake() }
            }
        }
        if !s.isReady && wasConnected {
            // The reason tells which side gave up: "timed out" = the phone stopped hearing the device.
            if let why = link?.transport.lastDropReason { logActivity("Link lost (\(why)) — reconnecting…") }
            else { logActivity("Link lost — reconnecting…") }
            resetLinkScopedState()
        }
    }

    func handshake() async {
        guard let link else { return }
        do {
            deviceInfo = try await link.hello()
        } catch {
            // Older firmware without EmbedLink hello: keep going with defaults.
            appendLog(.note, "hello failed: \(error)")
            deviceInfo = DeviceInfo(firmware: "Bruce (no EmbedLink reply)", board: "T-Embed")
        }
        guard self.link === link, link.isReady else { return }
        linkStatus = .connected
        wasConnected = true
        logActivity("Connected to T-Embed")
        link.send(Outgoing.timeSync())
        sendCfg("storage.default", .string(storageDefault == .sd ? "device" : storageDefault.rawValue))
        sendCfg("gps.source", .string(gpsFromPhone ? "iphone" : "module"))
        sendCfg("viz.mode", .string(vizMode.rawValue))
        if leashOn { sendCfg("leash", ["on": true, "m": .int(leashMeters)]) }
        startLinkTimers()
        await refreshDeviceFiles()
    }

    func startLinkTimers() {
        tasks["rssi"]?.cancel()
        tasks["rssi"] = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.linkRSSI = self.link?.transport.linkRSSI
                try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 * self.timeScale))
            }
        }
        tasks["timesync"]?.cancel()
        tasks["timesync"] = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
                self?.link?.send(Outgoing.timeSync())
            }
        }
    }

    func sendCfg(_ key: String, _ value: JSONValue) {
        guard let link, isConnected || linkStatus == .handshaking else { return }
        Task {
            do { try await link.request(Outgoing.cfgSet(id: link.makeID(), key: key, value: value)) } catch {
                self.appendLog(.note, "cfg.set \(key) failed: \(error)")
            }
        }
    }

    func updateKeepAlive() {
        // The Agent keeps the app alive in the background on its own (Claude runs inside the app).
        services.setKeepAlive((keepAlive && userWantsConnection) || agentAwake)
    }

    /// The Agent (Claude Code in Debian) is running: keep the app alive in the background.
    public func setAgentAwake(_ on: Bool) {
        guard agentAwake != on else { return }
        agentAwake = on
        updateKeepAlive()
    }

    func appendLog(_ d: LogDirection, _ t: String) {
        linkLog.append(LogLine(dir: d, text: t))
        if linkLog.count > 300 { linkLog.removeFirst(linkLog.count - 300) }
    }

    /// Estimated phone ↔ T-Embed distance from link RSSI.
    public var linkDistance: Double? {
        linkRSSI.map { pow(10, Double(-42 - $0) / 21) }
    }

    // MARK: - device events

    func handle(_ e: DeviceEvent) {
        switch e {
        case .status(let batt, let heap, let screen):
            if let heap { deviceHeap = heap }
            if let batt { battery = batt }
            if let screen { deviceScreen = screen }
        case .capture(let c):
            handleCapture(c)
        case .adv(let mac, let name, let rssi):
            let d = FoundDevice(mac: mac, name: name.isEmpty ? mac : name, rssi: rssi)
            if let i = foundDevices.firstIndex(where: { $0.mac == mac }) { foundDevices[i] = d } else { foundDevices.append(d) }
            foundDevices.sort { $0.rssi > $1.rssi }
        case .rssi(let mac, let rssi):
            if tracking?.mac == mac || (tracking != nil && mac.isEmpty) {
                tracking?.update(rssi: rssi)
                if let i = foundDevices.firstIndex(where: { $0.mac == mac }) { foundDevices[i].rssi = rssi }
            }
        case .alarm(let on, _):
            if on {
                logActivity("Find-my-phone alarm")
                startAlarm(AlarmOverlay(title: "FIND MY PHONE", subtitle: "Triggered from T-Embed", sound: alarmSound, custom: customSound, fromDevice: true))
            } else if alarm?.fromDevice == true {
                stopAlarm(notifyDevice: false)
            }
        case .leash(let rssi):
            guard leashOn else { return }
            let m = pow(10, Double(-42 - rssi) / 21)
            logActivity("Leash alarm triggered")
            startAlarm(AlarmOverlay(title: "PUT ME DOWN!", subtitle: String(format: "Leash: you are ~%.0fm from the T-Embed", m), sound: .voice, fromDevice: true))
        case .fakeCall(let name, let delay):
            scheduleCall(name: name, delay: delay, fromDevice: true)
        case .viz(let on):
            if on && !vizOn { startViz(notify: false) } else if !on && vizOn { stopViz(notify: false) }
        case .gpsWant(let on):
            setGPSStreaming(on)
        case .wdNet(let n):
            addNetwork(n)
        case .wdState(let on, let mode, let count):
            if let mode { wardrive.mode = mode }
            wardrive.deviceCount = count
            if on && !wardrive.running {
                wardrive.running = true
                wardrive.networks = []
                wardrive.trail = []
                logActivity("Wardrive started (\(wardrive.mode))")
            } else if !on && wardrive.running {
                finishWardrive()
            }
        case .portalCred(let c):
            onPortalCred(c)
        case .portalState(let on, let ssid, let ip, let file, let released):
            onPortalState(on: on, ssid: ssid, ip: ip, file: file, released: released)
            if !on { linkLimited = false }
        case .linkLimited(let on):
            linkLimited = on
            logActivity(on ? "Link limited to STOP (Wi-Fi low on RAM)" : "Link back to full control")
        case .cfg(let key, let value):
            if key == "storage.default", let s = value.stringValue.flatMap(StorageLocation.init(rawValue:)) {
                storageDefault = s
                defaults.set(s.rawValue, forKey: K.storage)
            }
            if key == "gps.source", let s = value.stringValue {
                gpsFromPhone = s == "iphone"
                defaults.set(gpsFromPhone, forKey: K.gps)
            }
        case .other(let m):
            if m.type == "findme" { handleFindMeEvent(m) }
            else if m.type == "rfchat" { handleRFChatEvent(m) }
            else if m.type == "nfcx" { handleNFCXEvent(m) }
            else if m.type == "prompt" { handlePromptEvent(m.fields) }
            else if m.type == "scr.f" { handleScreenPush(m) }
            else if m.type == "scr.d" { handleScreenDelta(m) }
        }
    }

    // MARK: - alarm

    func startAlarm(_ a: AlarmOverlay) {
        alarm = a
        services.startAlarm(a.sound, custom: a.custom.map { soundsDir.appendingPathComponent($0) })
    }

    /// "I found it — stop".
    public func stopAlarm(notifyDevice: Bool = true) {
        let a = alarm
        alarm = nil
        services.stopAlarm()
        if notifyDevice, a?.fromDevice == true, isConnected { link?.send(Outgoing.alarm(on: false)) }
    }

    public func testAlarm() {
        startAlarm(AlarmOverlay(title: "TEST", subtitle: "Alarm preview", sound: alarmSound, custom: customSound, fromDevice: false))
    }

    // MARK: - settings setters

    public func setStorageDefault(_ s: StorageLocation) {
        storageDefault = s
        defaults.set(s.rawValue, forKey: K.storage)
        sendCfg("storage.default", .string(s.rawValue))
    }

    public func setKeepAlive(_ on: Bool) {
        keepAlive = on
        defaults.set(on, forKey: K.keep)
        updateKeepAlive()
    }

    public func setAlarmSound(_ s: AlarmSound) {
        alarmSound = s
        defaults.set(s.rawValue, forKey: K.sound)
        setCustomSound(nil)
    }

    // MARK: - custom alarm sounds (Documents/sounds)

    public static let soundExtensions: Set<String> = ["mp3", "m4a", "wav", "caf", "aif", "aiff", "aac"]
    var soundsDir: URL { store.root.appendingPathComponent("sounds", isDirectory: true) }

    public func reloadSounds() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: soundsDir.path)) ?? []
        customSounds = names.filter { Self.soundExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
        if let c = customSound, !customSounds.contains(c) { setCustomSound(nil) }
    }

    /// Imports an audio file and selects it as the alarm. Returns false for non-audio or oversized files.
    @discardableResult
    public func importSound(name: String, data: Data) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard Self.soundExtensions.contains(ext) else {
            showToast("⚠️ \(name) isn't a sound (mp3, m4a, wav, caf, aiff)")
            return false
        }
        guard data.count <= 20_000_000 else {
            showToast("⚠️ \(name) is too big (max 20 MB)")
            return false
        }
        try? FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
        var unique = FileStore.sanitize(name)
        let base = (unique as NSString).deletingPathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: soundsDir.appendingPathComponent(unique).path) {
            unique = "\(base) \(n).\(ext)"
            n += 1
        }
        do {
            try data.write(to: soundsDir.appendingPathComponent(unique), options: .atomic)
        } catch {
            report(error, "Import failed")
            return false
        }
        reloadSounds()
        setCustomSound(unique)
        showToast("🎵 Alarm sound: \(unique)")
        return true
    }

    public func setCustomSound(_ name: String?) {
        customSound = name
        defaults.set(name, forKey: K.customSound)
    }

    public func deleteSound(_ name: String) {
        try? FileManager.default.removeItem(at: soundsDir.appendingPathComponent(name))
        reloadSounds()
    }

    public func setLeash(_ on: Bool, meters: Int? = nil) {
        leashOn = on
        if let meters { leashMeters = max(2, min(30, meters)) }
        defaults.set(on, forKey: K.leash)
        defaults.set(leashMeters, forKey: K.leashM)
        sendCfg("leash", ["on": .bool(on), "m": .int(leashMeters)])
    }

    public func setGPSFromPhone(_ on: Bool) {
        gpsFromPhone = on
        defaults.set(on, forKey: K.gps)
        sendCfg("gps.source", .string(on ? "iphone" : "module"))
    }

    public func setVizMode(_ m: VizMode) {
        vizMode = m
        defaults.set(m.rawValue, forKey: K.vizMode)
        sendCfg("viz.mode", .string(m.rawValue))
    }

    public func setVizIRSync(_ on: Bool) {
        vizIRSync = on
        defaults.set(on, forKey: K.vizIR)
    }

    /// Knob page segment. Volume/shutter are pure HID on the device; this only tells the
    /// device which mode to open (`cfg.set knob.mode`, see PROTOCOL.md proposals; ignored if unsupported).
    public func setKnobMode(_ m: KnobMode) {
        knobMode = m
        sendCfg("knob.mode", .string(m.rawValue))
    }
}
