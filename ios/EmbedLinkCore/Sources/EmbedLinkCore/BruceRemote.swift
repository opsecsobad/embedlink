import Foundation

// MARK: - Bruce remote: the T-Embed's real menus, driven from the phone
//
// Uses Bruce's own CLI through `sh`: `menu` (EmbedLink: Bruce's optionsJSON + whether a menu is
// really on screen), `menusel N` (EmbedLink: select item N of the menu on screen, a safe `options N`)
// and `menunav up|down|sel|esc|…` (EmbedLink: Bruce's `nav` without its cross-thread options printout).
// Features run on the T-Embed itself; the phone shows the menu and acts as the knob.

/// The menu currently on the T-Embed's screen.
public struct BruceMenu: Equatable, Sendable {
    public enum Kind: String, Sendable { case main, sub, regular }
    public var kind: Kind
    public var title: String
    public var options: [String]
    public var active: Int
    /// A menu is actually being shown. False while a feature runs (Bruce's list then still holds the parent menu).
    public var live: Bool
    public var screen: String

    public init(kind: Kind, title: String, options: [String], active: Int = 0, live: Bool = true, screen: String = "") {
        self.kind = kind
        self.title = title
        self.options = options
        self.active = active
        self.live = live
        self.screen = screen
    }

    /// Parses the `menu` command output (`{"live":…,"screen":…,"m":{optionsJSON}}`) or plain `optionsJSON`.
    public static func parse(_ text: String) -> BruceMenu? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else { return nil }
        let body = String(text[start...end])
        if let v = try? JSONValue.parse(body) {
            if let m = v["m"] {
                guard var menu = fromOptionsJSON(m) else { return nil }
                menu.live = v["live"]?.boolValue ?? true
                menu.screen = v["screen"]?.stringValue ?? ""
                return menu
            }
            return fromOptionsJSON(v)
        }
        return lenient(body)
    }

    static func kind(_ s: String?) -> Kind {
        switch s {
        case "main_menu": return .main
        case "sub_menu": return .sub
        default: return .regular
        }
    }

    static func fromOptionsJSON(_ v: JSONValue) -> BruceMenu? {
        guard let opts = v["options"]?.arrayValue else { return nil }
        let labels = opts.compactMap { $0["label"]?.stringValue }
        return BruceMenu(kind: kind(v["menu"]?.stringValue), title: v["menu_title"]?.stringValue ?? "",
                         options: labels, active: v["active"]?.intValue ?? 0)
    }

    /// Bruce doesn't escape quotes in labels; recover what we can from broken JSON.
    static func lenient(_ s: String) -> BruceMenu? {
        func field(_ name: String) -> String? {
            guard let r = s.range(of: "\"\(name)\":\"") else { return nil }
            let rest = s[r.upperBound...]
            guard let e = rest.range(of: "\",") ?? rest.range(of: "\"}") else { return nil }
            return String(rest[..<e.lowerBound])
        }
        var labels: [String] = []
        var rest = Substring(s)
        while let r = rest.range(of: "\"label\":\"") {
            let after = rest[r.upperBound...]
            guard let e = after.range(of: "\"}") else { break }
            labels.append(String(after[..<e.lowerBound]))
            rest = after[e.upperBound...]
        }
        guard !labels.isEmpty else { return nil }
        var active = 0
        if let r = s.range(of: "\"active\":") {
            active = Int(s[r.upperBound...].prefix { $0.isNumber }) ?? 0
        }
        let live = !s.contains("\"live\":false")
        return BruceMenu(kind: kind(field("menu")), title: field("menu_title") ?? "", options: labels,
                         active: active, live: live, screen: field("screen") ?? "")
    }

    /// Index of an option by label: exact, then case-insensitive, then prefix/contains.
    public func index(of label: String) -> Int? {
        let l = label.lowercased()
        return options.firstIndex(of: label)
            ?? options.firstIndex { $0.lowercased() == l }
            ?? options.firstIndex { $0.lowercased().hasPrefix(l) }
            ?? options.firstIndex { $0.lowercased().contains(l) }
    }

    /// Bruce's navigation rows ("Back", "Main Menu") that the app shows separately.
    public static func isNavigation(_ label: String) -> Bool {
        let l = label.lowercased()
        return l == "back" || l == "main menu" || l == "< back" || l == "exit"
    }
}

/// Bruce `nav` keys. On the T-Embed the knob sends prev/next; menus and most features read those.
public enum BruceNav: String, Sendable {
    case up, down, sel, esc, next, prev
    case nextPage = "nextpage", prevPage = "prevpage"
}

/// One Bruce main-menu entry as a Home tile.
public struct BruceApp: Identifiable, Equatable, Sendable {
    /// Exact Bruce main-menu label.
    public let name: String
    public let title: String
    public let symbol: String
    public let colorHex: String
    public var subtitle: String
    public var id: String { name }

    /// Bruce's BLE apps need the T-Embed's Bluetooth radio and its Wi-Fi apps need the RAM the link uses,
    /// so the device drops the phone link while those menus are open and the phone reconnects afterwards.
    public var pausesLink: Bool { Self.linkPausing.contains(name) }
    public static let linkPausing: Set<String> = ["BLE", "WiFi"]
    /// BLE features that run on the link's own stack with firmware v0.5+ (`radioshare` cap): the link stays up.
    public static let bleSharing: Set<String> = ["BLE Scan", "iBeacon", "BLE Spam"]

    /// Does running this label path from the main menu drop the link? Firmware before v0.5 drops it as soon as the
    /// WiFi or BLE menu opens. With `radioshare` Wi-Fi keeps it, and so do BLE Scan / iBeacon / BLE Spam; other
    /// BLE features drop it when they start.
    public static func pausesLink(_ path: [String], radioShare: Bool) -> Bool {
        guard let first = path.first else { return false }
        guard radioShare else { return linkPausing.contains(first) }
        return first == "BLE" && path.count > 1 && !bleSharing.contains(path[1]) && path[1] != "Main Menu"
    }

    /// Bruce's main menu (lilygo-t-embed-cc1101, non-LITE) in device order. iPhone has its own tiles above.
    public static let catalog: [BruceApp] = {
        let base: [(String, String, String, String)] = [
            ("WiFi", "WiFi", "wifi", "#0a84ff"),
            ("BLE", "Bluetooth", "antenna.radiowaves.left.and.right", "#5e5ce6"),
            ("RF", "RF", "wave.3.right", "#d4a900"),
            ("NRF24", "NRF24", "dot.radiowaves.up.forward", "#ff9f0a"),
            ("LoRa", "LoRa", "antenna.radiowaves.left.and.right.circle", "#64d2ff"),
            ("FM", "FM", "radio", "#ff375f"),
            ("IR", "Infrared", "av.remote.fill", "#bf5af2"),
            ("Ethernet", "Ethernet", "network", "#8e8e93"),
            ("GPS", "GPS", "location.fill", "#30d158"),
            ("RFID", "RFID", "wave.3.forward.circle.fill", "#28b14c"),
            ("Files", "Files", "folder.fill", "#ffb300"),
            ("JS Interpreter", "Scripts", "chevron.left.forwardslash.chevron.right", "#ff7a1a"),
            ("Clock", "Clock", "clock.fill", "#64d2ff"),
            ("Others", "Others", "square.grid.2x2.fill", "#ac8e68"),
            ("Wire Tools", "Wire Tools", "cable.connector", "#a2845e"),
            ("Config", "Config", "gearshape.fill", "#636366"),
        ]
        let tree = BruceTreeNode.root
        return base.map { name, title, symbol, color in
            let kids = tree?.child(named: name)?.kids.map(\.name).filter { !BruceMenu.isNavigation($0) } ?? []
            let sub = kids.isEmpty ? "Run on T-Embed" : kids.prefix(3).joined(separator: " · ")
            return BruceApp(name: name, title: title, symbol: symbol, colorHex: color, subtitle: sub)
        }
    }()
}

/// Static Bruce menu tree (mirrors the firmware's menus): the app shows it instantly and only sends
/// `menurun` when a feature is picked. The simulator uses it as its device.
public struct BruceTreeNode: Sendable, Identifiable {
    public var name: String
    public var kids: [BruceTreeNode]
    public var isLeaf: Bool { kids.isEmpty }
    public var id: String { name }

    public func child(named n: String) -> BruceTreeNode? { kids.first { $0.name == n } }

    /// Node at a label path from the main menu.
    public static func node(at path: [String]) -> BruceTreeNode? {
        var n = root
        for p in path { n = n?.child(named: p) }
        return n
    }

    /// Items to show (navigation entries like "Main Menu"/"Back" are the app's own back button).
    public var items: [BruceTreeNode] { kids.filter { !BruceMenu.isNavigation($0.name) } }

    public static let root: BruceTreeNode? = {
        guard let v = try? JSONValue.parse(BruceMenuTree.json) else { return nil }
        func build(_ v: JSONValue) -> BruceTreeNode {
            BruceTreeNode(name: v["n"]?.stringValue ?? "?", kids: v["kids"]?.arrayValue?.map(build) ?? [])
        }
        var r = build(v)
        // The emulator models the JS Interpreter as one screen; real Bruce lists script folders.
        if let i = r.kids.firstIndex(where: { $0.name == "JS Interpreter" }), r.kids[i].kids.isEmpty {
            r.kids[i].kids = [
                BruceTreeNode(name: "Tools", kids: [BruceTreeNode(name: "App Store", kids: []), BruceTreeNode(name: "Back", kids: [])]),
                BruceTreeNode(name: "Load...", kids: []),
                BruceTreeNode(name: "Main Menu", kids: []),
            ]
        }
        return r
    }()
}

// MARK: - AppModel

extension AppModel {
    /// Runs one Bruce CLI line and returns its output.
    func bruceShell(_ line: String, timeout: TimeInterval = 6) async -> String? {
        guard isConnected, let link else { return nil }
        var out = ""
        do {
            _ = try await link.shell(line, timeout: timeout) { out += $0 }
            return out
        } catch {
            appendLog(.note, "sh \(line): \(error)")
            return nil
        }
    }

    func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds * timeScale) * 1_000_000_000))
    }

    /// Reads the menu on the T-Embed's screen.
    @discardableResult
    public func refreshBruceMenu() async -> BruceMenu? {
        guard let out = await bruceShell("menu"), let m = BruceMenu.parse(out) else { return nil }
        bruceMenu = m
        return m
    }

    /// Waits until the device shows something different from `old` (or gives up).
    func awaitMenuChange(from old: BruceMenu?, tries: Int = 8) async -> BruceMenu? {
        var m: BruceMenu?
        for _ in 0..<tries {
            await pause(0.25)
            m = await refreshBruceMenu()
            if m != old { break }
        }
        return m
    }

    /// Returns the T-Embed to Bruce's main menu.
    func bruceGoToMain() async -> BruceMenu? {
        var m = await refreshBruceMenu()
        for _ in 0..<10 {
            guard let cur = m else { return nil }
            if cur.live && cur.kind == .main { return cur }
            if cur.live, let i = cur.options.firstIndex(where: { $0.lowercased() == "main menu" }) {
                _ = await bruceShell("menusel \(i)")
            } else {
                _ = await bruceShell("menunav esc")
            }
            m = await awaitMenuChange(from: cur, tries: 4)
        }
        return m?.kind == .main && m?.live == true ? m : nil
    }

    /// Home tile: open a Bruce main-menu entry on the T-Embed.
    @discardableResult
    public func openBruceApp(_ name: String) async -> Bool {
        guard requireLink() != nil, !bruceBusy else { return false }
        bruceBusy = true
        defer { bruceBusy = false }
        guard let main = await bruceGoToMain() else {
            showToast("⚠️ Couldn't reach Bruce's main menu")
            return false
        }
        guard let i = main.index(of: name) else {
            showToast("\(name) isn't in this firmware's main menu")
            return false
        }
        if deviceInfo?.has("radioshare") != true, BruceApp.catalog.first(where: { $0.name == name })?.pausesLink == true {
            // No reply is coming: the device drops the link to free its radio.
            _ = await bruceShell("menusel \(i)")
            bruceMenu = nil
            logActivity("T-Embed › \(name) (link paused)")
            showToast("🔵 \(name) is open on the T-Embed — the link reconnects when you leave it")
            return true
        }
        _ = await bruceShell("menusel \(i)")
        _ = await awaitMenuChange(from: main)
        logActivity("T-Embed › \(name)")
        return true
    }

    /// Follows a path of labels from the main menu. Stops (and leaves that menu open) at the first miss.
    @discardableResult
    public func runBrucePath(_ path: [String]) async -> Int {
        guard let first = path.first, await openBruceApp(first) else { return 0 }
        bruceBusy = true
        defer { bruceBusy = false }
        var done = 1
        for label in path.dropFirst() {
            guard let cur = bruceMenu, cur.live, let i = cur.index(of: label) else { break }
            _ = await bruceShell("menusel \(i)")
            _ = await awaitMenuChange(from: cur)
            done += 1
        }
        return done
    }

    /// Tap on a menu row.
    public func selectBruceOption(_ index: Int) {
        guard requireLink() != nil, !bruceBusy else { return }
        services.tap()
        bruceBusy = true
        Task {
            defer { self.bruceBusy = false }
            let old = self.bruceMenu
            _ = await self.bruceShell("menusel \(index)")
            _ = await self.awaitMenuChange(from: old)
        }
    }

    /// Remote knob: ▲ ▼ OK Back (and page keys).
    public func bruceNav(_ n: BruceNav) {
        guard requireLink() != nil else { return }
        services.tap()
        Task {
            let old = self.bruceMenu
            _ = await self.bruceShell("menunav \(n.rawValue)")
            _ = await self.awaitMenuChange(from: old, tries: 3)
        }
    }

    /// Bruce's App Store (a JS app in /BruceJS/Tools). If it isn't installed, opens Config where
    /// Bruce offers "Install App Store" (needs the T-Embed on Wi-Fi).
    public func openAppStore() {
        Task {
            let reached = await self.runBrucePath(["JS Interpreter", "Tools", "App Store"])
            if reached == 3 { return }
            if reached > 0 {
                let ok = await self.runBrucePath(["Config"])
                if ok > 0 {
                    if self.bruceMenu?.index(of: "Install App Store") != nil {
                        self.showToast("App Store isn't installed yet — tap “Install App Store” (T-Embed needs Wi-Fi)")
                    } else {
                        self.showToast("App Store not found in JS Interpreter › Tools")
                    }
                }
            }
        }
    }

    /// Dim mode: T-Embed backlight off while it keeps working (PROTOCOL.md proposals, `screen.off`).
    public func setScreenOff(_ on: Bool) {
        guard let link = requireLink() else { return }
        screenOff = on
        Task {
            do {
                try await link.request(Outgoing.cfgSet(id: link.makeID(), key: "screen.off", value: .bool(on)))
                self.logActivity(on ? "T-Embed screen off (dim mode)" : "T-Embed screen on")
            } catch {
                self.screenOff = !on
                self.report(error, "Dim mode")
            }
        }
    }
}
