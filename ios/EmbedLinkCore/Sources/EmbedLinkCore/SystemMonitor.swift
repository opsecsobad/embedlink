import Foundation

/// Live system snapshot of the T-Embed for the task manager (PROTOCOL.md proposals, `sys`).
/// Firmware that predates `sys` answers `err unknown_type`; the app then builds a reduced snapshot
/// from the `meminfo` shell command (`SystemSnapshot.legacy`).
public struct SystemSnapshot: Equatable, Sendable {
    public struct TaskInfo: Equatable, Sendable, Identifiable {
        public var name: String
        /// nil = may run on either core.
        public var core: Int?
        public var priority: Int?
        /// R running, Y ready, B blocked, S suspended, D deleted, "" unknown.
        public var state: String
        /// Stack never used so far (bytes). Low = close to a stack overflow.
        public var stackFree: Int?
        /// % of one core since the previous snapshot; nil until there are two samples.
        public var cpu: Double?
        public var id: String { name + "#" + (core.map(String.init) ?? "*") }

        public init(name: String, core: Int? = nil, priority: Int? = nil, state: String = "", stackFree: Int? = nil, cpu: Double? = nil) {
            self.name = name
            self.core = core
            self.priority = priority
            self.state = state
            self.stackFree = stackFree
            self.cpu = cpu
        }

        public var stateLabel: String {
            switch state {
            case "R": return "running"
            case "Y": return "ready"
            case "B": return "waiting"
            case "S": return "suspended"
            case "D": return "ending"
            default: return ""
            }
        }

        /// Short explanation for well-known tasks.
        public var role: String? { Self.roles[name] ?? (name.hasPrefix("IDLE") ? "Idle (free CPU)" : nil) }

        static let roles: [String: String] = [
            "loopTask": "Bruce UI + menus",
            "embedlink": "Phone link worker",
            "embedlinkJob": "Phone commands",
            "embedlinkAncs": "Now playing + clock sync",
            "nimble_host": "Bluetooth host",
            "btController": "Bluetooth radio",
            "wifi": "Wi-Fi driver",
            "tiT": "TCP/IP stack",
            "sys_evt": "System events",
            "esp_timer": "Timers",
            "ipc0": "Inter-core calls",
            "ipc1": "Inter-core calls",
            "Tmr Svc": "Software timers",
            "async_tcp": "WebUI server",
            "serialcmds": "USB serial commands",
        ]
    }

    public struct Service: Equatable, Sendable, Identifiable {
        public var name: String
        public var on: Bool
        public var detail: String
        public var id: String { name }
        public init(name: String, on: Bool, detail: String = "") {
            self.name = name
            self.on = on
            self.detail = detail
        }
    }

    public struct Link: Equatable, Sendable {
        public var state: String = ""
        public var rssi: Int?
        public var mtu: Int?
        public var encrypted: Bool?
        public var connectedSeconds: Int?
        public var txBytes: Int?
        public var rxBytes: Int?
        public var txMessages: Int?
        public var rxMessages: Int?
        public var txFailures: Int?
        /// Link layer (dev firmware): connection interval in ms, peripheral latency, supervision timeout in ms.
        public var intervalMs: Double?
        public var latency: Int?
        public var supervisionMs: Int?
        /// PHY of the device's transmitter / receiver: 1 = 1M, 2 = 2M, 3 = coded.
        public var phyTx: Int?
        public var phyRx: Int?
        /// Link-layer payload octets per packet (27 without Data Length Extension, up to 251 with it).
        public var dataLengthTx: Int?
        public var dataLengthRx: Int?
        /// Largest receive backlog on the device in bytes (small = it keeps up with the phone's writes).
        public var rxBacklogMax: Int?
        public init() {}

        /// "15 ms · 2M PHY · DLE 251 B", nil on firmware that doesn't report it.
        public var radioSummary: String? {
            guard let iv = intervalMs else { return nil }
            var parts = [iv == iv.rounded() ? "\(Int(iv)) ms" : String(format: "%.2f ms", iv)]
            if let p = phyTx { parts.append(p == 2 ? "2M PHY" : p == 3 ? "Coded PHY" : "1M PHY") }
            if let d = dataLengthTx { parts.append(d > 27 ? "DLE \(d) B" : "no DLE") }
            return parts.joined(separator: " · ")
        }
    }

    public var uptime: Int?
    public var screen: String?
    public var battery: Int?
    public var cpuMHz: Int?
    /// Per-core load in %, nil while unknown.
    public var coreLoad: [Double?] = []
    public var temperature: Double?
    public var internalFree: Int?
    public var internalTotal: Int?
    public var internalMinFree: Int?
    public var internalLargestBlock: Int?
    public var dmaLargestBlock: Int?
    public var psramFree: Int?
    public var psramTotal: Int?
    /// NimBLE host bytes the firmware placed in PSRAM (dev optimization), nil on older firmware.
    public var blePsram: Int?
    public var littlefsUsed: Int?
    public var littlefsTotal: Int?
    public var sdUsed: Int?
    public var sdTotal: Int?
    public var link = Link()
    public var tasks: [TaskInfo] = []
    public var services: [Service] = []
    /// Built from `meminfo` because the firmware has no `sys` (fewer fields, no CPU figures).
    public var legacy = false
    public var date = Date()

    public init() {}

    /// From the `ok` reply to `{"t":"sys"}`.
    public init(sysReply m: Message, date: Date = Date()) {
        self.date = date
        uptime = m.int("up")
        screen = m.string("screen")
        battery = m.int("batt").flatMap { $0 >= 0 && $0 <= 100 ? $0 : nil }
        if let c = m["cpu"] {
            cpuMHz = c["mhz"]?.intValue
            coreLoad = (c["load"]?.arrayValue ?? []).map { v in v.doubleValue.flatMap { $0 < 0 ? nil : $0 } }
            temperature = c["temp"]?.doubleValue
        }
        if let r = m["ram"] {
            (internalFree, internalTotal) = Self.pair(r["int"])
            internalMinFree = r["intMin"]?.intValue
            internalLargestBlock = r["intBlk"]?.intValue
            dmaLargestBlock = r["dma"]?.intValue
            (psramFree, psramTotal) = Self.pair(r["ps"])
            blePsram = r["blePs"]?.intValue
        }
        if let f = m["fs"] {
            (littlefsUsed, littlefsTotal) = Self.pair(f["littlefs"])
            (sdUsed, sdTotal) = Self.pair(f["sd"])
        }
        if let l = m["link"] {
            link.state = l["state"]?.stringValue ?? ""
            link.rssi = l["rssi"]?.intValue.flatMap { $0 == 0 ? nil : $0 }
            link.mtu = l["mtu"]?.intValue
            link.encrypted = l["enc"]?.boolValue
            link.connectedSeconds = l["secs"]?.intValue
            link.txBytes = l["tx"]?.intValue
            link.rxBytes = l["rx"]?.intValue
            link.txMessages = l["txMsgs"]?.intValue
            link.rxMessages = l["rxMsgs"]?.intValue
            link.txFailures = l["txFail"]?.intValue
            link.intervalMs = l["itvl"]?.doubleValue
            link.latency = l["lat"]?.intValue
            link.supervisionMs = l["to"]?.intValue
            link.phyTx = l["phy"]?.arrayValue?.first?.intValue
            link.phyRx = l["phy"]?.arrayValue?.dropFirst().first?.intValue
            link.dataLengthTx = l["dl"]?.arrayValue?.first?.intValue
            link.dataLengthRx = l["dl"]?.arrayValue?.dropFirst().first?.intValue
            link.rxBacklogMax = l["rxq"]?.intValue
        }
        tasks = (m["tasks"]?.arrayValue ?? []).compactMap { t in
            guard let name = t["n"]?.stringValue else { return nil }
            let core = t["c"]?.intValue
            return TaskInfo(
                name: name,
                core: core.flatMap { $0 < 0 ? nil : $0 },
                priority: t["p"]?.intValue,
                state: t["s"]?.stringValue ?? "",
                stackFree: t["st"]?.intValue,
                cpu: t["cpu"]?.doubleValue.flatMap { $0 < 0 ? nil : $0 }
            )
        }
        services = (m["svc"]?.arrayValue ?? []).compactMap { s in
            guard let name = s["n"]?.stringValue else { return nil }
            return Service(name: name, on: s["on"]?.boolValue ?? false, detail: s["d"]?.stringValue ?? "")
        }
    }

    /// Older firmware: `meminfo` text, e.g.
    /// `internal free 56320, largest DMA block 29696, min ever 3120, psram free 8380000`
    /// `stack headroom: loopTask=2100 embedlink=3300 …`
    public static func legacy(meminfo: String, info: DeviceInfo?, battery: Int?, screen: String?, heap: Int?, date: Date = Date()) -> SystemSnapshot {
        var s = SystemSnapshot()
        s.legacy = true
        s.date = date
        s.battery = battery
        s.screen = screen
        s.littlefsUsed = info?.littlefsUsed
        s.littlefsTotal = info?.littlefsTotal
        s.sdUsed = info?.sdUsed
        s.sdTotal = info?.sdTotal
        s.internalFree = number(after: "internal free", in: meminfo) ?? heap
        s.dmaLargestBlock = number(after: "largest DMA block", in: meminfo)
        s.internalLargestBlock = s.dmaLargestBlock
        s.internalMinFree = number(after: "min ever", in: meminfo)
        s.psramFree = number(after: "psram free", in: meminfo)
        if let r = meminfo.range(of: "stack headroom:") {
            let rest = meminfo[r.upperBound...].split(whereSeparator: { $0 == " " || $0 == "\n" })
            for part in rest {
                let kv = part.split(separator: "=", maxSplits: 1)
                guard kv.count == 2, let v = Int(kv[1]) else { continue }
                s.tasks.append(TaskInfo(name: String(kv[0]), stackFree: v))
            }
        }
        return s
    }

    static func pair(_ v: JSONValue?) -> (Int?, Int?) {
        guard let a = v?.arrayValue, a.count == 2 else { return (nil, nil) }
        return (a[0].intValue, a[1].intValue)
    }

    static func number(after key: String, in text: String) -> Int? {
        guard let r = text.range(of: key) else { return nil }
        let digits = text[r.upperBound...].drop(while: { $0 == " " || $0 == ":" || $0 == "=" }).prefix(while: \.isNumber)
        return Int(digits)
    }

    // MARK: derived

    public var internalUsedFraction: Double? { Self.fraction(used: internalTotal.flatMap { t in internalFree.map { t - $0 } }, total: internalTotal) }
    public var psramUsedFraction: Double? { Self.fraction(used: psramTotal.flatMap { t in psramFree.map { t - $0 } }, total: psramTotal) }
    public var littlefsFraction: Double? { Self.fraction(used: littlefsUsed, total: littlefsTotal) }
    public var sdFraction: Double? { Self.fraction(used: sdUsed, total: sdTotal) }

    /// Mean of the known core loads.
    public var cpuLoad: Double? {
        let known = coreLoad.compactMap { $0 }
        return known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
    }

    /// Internal RAM is what runs out first on the T-Embed (Wi-Fi + Bluetooth). Below these the device gets sluggish.
    public var memoryPressure: Pressure {
        guard let free = internalFree else { return .unknown }
        if free < 16 * 1024 || (internalLargestBlock ?? .max) < 4 * 1024 { return .critical }
        if free < 40 * 1024 { return .high }
        return .ok
    }

    public enum Pressure: String, Sendable { case ok, high, critical, unknown }

    static func fraction(used: Int?, total: Int?) -> Double? {
        guard let used, let total, total > 0 else { return nil }
        return min(1, max(0, Double(used) / Double(total)))
    }

    public enum TaskSort: String, CaseIterable, Sendable {
        case cpu = "CPU", stack = "Stack", name = "Name", core = "Core"
    }

    public func sortedTasks(_ by: TaskSort) -> [TaskInfo] {
        tasks.sorted { a, b in
            switch by {
            case .cpu:
                if (a.cpu ?? -1) != (b.cpu ?? -1) { return (a.cpu ?? -1) > (b.cpu ?? -1) }
            case .stack:
                if (a.stackFree ?? .max) != (b.stackFree ?? .max) { return (a.stackFree ?? .max) < (b.stackFree ?? .max) }
            case .core:
                if (a.core ?? 9) != (b.core ?? 9) { return (a.core ?? 9) < (b.core ?? 9) }
            case .name: break
            }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

/// One point of the monitor's charts.
public struct SystemSample: Equatable, Sendable, Identifiable {
    public var date: Date
    public var cpu: Double?
    public var core0: Double?
    public var core1: Double?
    public var internalFree: Int?
    public var psramFree: Int?
    public var id: Date { date }

    public init(_ s: SystemSnapshot) {
        date = s.date
        cpu = s.cpuLoad
        core0 = s.coreLoad.first ?? nil
        core1 = s.coreLoad.count > 1 ? s.coreLoad[1] : nil
        internalFree = s.internalFree
        psramFree = s.psramFree
    }
}

public enum SysFormat {
    /// 1536 → "1.5 KB", 8_388_608 → "8.0 MB".
    public static func bytes(_ b: Int?) -> String {
        guard let b else { return "–" }
        let d = Double(b)
        if d >= 1_048_576 { return String(format: "%.1f MB", d / 1_048_576) }
        if d >= 1024 { return String(format: "%.1f KB", d / 1024) }
        return "\(b) B"
    }

    /// 3725 → "1h 02m", 59 → "59s", 90061 → "1d 01h".
    public static func uptime(_ s: Int?) -> String {
        guard let s else { return "–" }
        if s < 60 { return "\(s)s" }
        if s < 3600 { return String(format: "%dm %02ds", s / 60, s % 60) }
        if s < 86400 { return String(format: "%dh %02dm", s / 3600, (s / 60) % 60) }
        return String(format: "%dd %02dh", s / 86400, (s / 3600) % 24)
    }

    public static func percent(_ v: Double?) -> String {
        guard let v else { return "–" }
        return v < 10 ? String(format: "%.1f%%", v) : String(format: "%.0f%%", v)
    }
}
