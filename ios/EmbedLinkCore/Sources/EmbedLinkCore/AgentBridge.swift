import Foundation

// Agent tab: Claude Code runs inside the embedded LinuxKit Debian and drives the T-Embed through the `lilygo`
// command. `lilygo` talks HTTP to a loopback server in the app (127.0.0.1, random port, bearer token); the
// server hands each call to `AppModel.agentRun(_:)` below, which reuses the same AppModel features the tabs use.
// Nothing new goes over BLE: every command maps onto existing PROTOCOL.md messages.

/// Result of one `lilygo` call: text for stdout (or stderr when it failed) plus the exit code.
public struct AgentReply: Equatable, Sendable {
    public var code: Int
    public var text: String
    public init(_ code: Int, _ text: String) {
        self.code = code
        self.text = text.hasSuffix("\n") || text.isEmpty ? text : text + "\n"
    }
    public static func ok(_ t: String) -> AgentReply { AgentReply(0, t) }
    public static func fail(_ t: String) -> AgentReply { AgentReply(1, t) }
    public static func usage(_ t: String) -> AgentReply { AgentReply(2, "usage: " + t) }
    public static let notConnected = AgentReply(3, "T-Embed not connected. Run `lilygo connect`, or ask the user to tap Connect on the Home tab.")
}

/// One line in the Agent tab's "what the agent did" strip.
public struct AgentLogLine: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public var command: String
    public var ok: Bool
    public var date: Date
}

// MARK: - Agent daemon status (Documents/.agent/state.json)

public struct AgentDaemonStatus: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case stopped, starting, login, checking, running, error }
    public var state: Phase
    public var url: String
    public var message: String
    public var time: Double

    public init(state: Phase, url: String = "", message: String = "", time: Double = 0) {
        self.state = state; self.url = url; self.message = message; self.time = time
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = Phase(rawValue: try c.decode(String.self, forKey: .state)) ?? .error
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        message = (try? c.decode(String.self, forKey: .message)) ?? ""
        time = (try? c.decode(Double.self, forKey: .time)) ?? 0
    }

    /// The session link, if Remote Control printed one.
    public var link: URL? {
        let t = url.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("https://"), let u = URL(string: t) else { return nil }
        return u
    }
}

// MARK: - Workspace files shared with Debian (Documents is mounted at /mnt/iPhone)

public enum AgentWorkspace {
    /// Where the app's Documents folder appears inside Debian.
    public static let guestMount = "/mnt/iPhone"
    /// Visible in Files (On My iPhone › EmbedLink › Agent): CLAUDE.md and anything the agent wants to hand over.
    public static let folder = "Agent"
    /// Hidden: the bridge address and token for `lilygo`.
    public static let privateFolder = ".agent"

    public static func claudeMD(in docs: URL) -> URL { docs.appendingPathComponent(folder).appendingPathComponent("CLAUDE.md") }
    public static func bridgeEnv(in docs: URL) -> URL { docs.appendingPathComponent(privateFolder).appendingPathComponent("bridge.env") }
    public static func downloads(in docs: URL) -> URL { docs.appendingPathComponent(folder).appendingPathComponent("downloads") }

    /// Writes the default CLAUDE.md unless the user already has one (edited in the app or in Files).
    @discardableResult
    public static func installClaudeMD(in docs: URL, overwrite: Bool = false) -> URL {
        let url = claudeMD(in: docs)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if overwrite || !FileManager.default.fileExists(atPath: url.path) {
            try? Data(defaultClaudeMD.utf8).write(to: url, options: .atomic)
        }
        return url
    }

    /// `lilygo` sources this file (shell syntax). Rewritten every time the bridge starts.
    public static func writeBridgeEnv(in docs: URL, port: UInt16, token: String) throws {
        let url = bridgeEnv(in: docs)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = "# Written by EmbedLink when the Agent bridge starts. Do not share.\nEMBEDLINK_PORT=\(port)\nEMBEDLINK_TOKEN=\(token)\n"
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    public static func removeBridgeEnv(in docs: URL) {
        try? FileManager.default.removeItem(at: bridgeEnv(in: docs))
    }

    // MARK: Agent daemon (embedlink-agentd in Debian): it runs Claude Code as a Remote Control server.
    // App → daemon: `want` ("run <id>" / "stop <id>"), `login-code`. Daemon → app: `state.json`.

    public static func daemonFile(_ name: String, in docs: URL) -> URL {
        docs.appendingPathComponent(privateFolder).appendingPathComponent(name)
    }

    /// Asks the daemon to start (true) or stop (false) Claude. Each request gets a new id, so a repeat
    /// (Try again after an error) counts as new.
    public static func request(run: Bool, in docs: URL, id: String = UUID().uuidString) throws {
        let url = daemonFile("want", in: docs)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("\(run ? "run" : "stop") \(id)\n".utf8).write(to: url, options: .atomic)
    }

    /// The code from Claude's sign-in page (the daemon feeds it to `claude auth login`).
    public static func submitLoginCode(_ code: String, in docs: URL) throws {
        let clean = code.filter { !$0.isWhitespace }
        guard !clean.isEmpty else { return }
        let url = daemonFile("login-code", in: docs)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((clean + "\n").utf8).write(to: url, options: .atomic)
    }

    public static func readStatus(in docs: URL) -> AgentDaemonStatus? {
        guard let data = try? Data(contentsOf: daemonFile("state.json", in: docs)) else { return nil }
        return try? JSONDecoder().decode(AgentDaemonStatus.self, from: data)
    }

    /// Before booting Debian: forget the last app session's state and requests.
    public static func resetDaemonFiles(in docs: URL) {
        for name in ["state.json", "want", "login-code"] {
            try? FileManager.default.removeItem(at: daemonFile(name, in: docs))
        }
    }

    /// 32 random bytes as hex.
    public static func makeToken() -> String {
        var g = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &g)) }.joined()
    }

    /// Maps a Debian path under /mnt/iPhone to the real file in Documents. Rejects anything else and `..`.
    public static func hostURL(forGuestPath path: String, docs: URL) -> URL? {
        let prefix = guestMount + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let rel = String(path.dropFirst(prefix.count))
        let parts = rel.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        return parts.reduce(docs) { $0.appendingPathComponent($1) }
    }

    public static let defaultClaudeMD = """
        # EmbedLink Agent

        You are running inside **EmbedLink**, an iPhone app that controls a **LilyGO T-Embed CC1101 Plus**
        (ESP32-S3 running the Bruce firmware) over Bluetooth LE. You live in a small Debian (arm64) that runs
        *inside the app* on the phone — it is slow (interpreted, no JIT), so keep commands short and avoid heavy
        tools (no compiling, no big installs, no `find /`).

        You run as a **Remote Control** session: the user talks to you from the Claude app (or claude.ai/code),
        often while EmbedLink sits in the background. They type on a phone: keep answers short, friendly and
        skimmable. Tool approvals show up in their Claude app.

        ## How to use the T-Embed: the `lilygo` command

        Everything goes through `lilygo` (it talks to the EmbedLink app, which talks to the device).
        Run `lilygo help` to see every command. Exit codes: 0 ok, 1 failed, 2 bad usage, 3 T-Embed not connected,
        4 app bridge unreachable.

        Start every task with `lilygo status`. If the T-Embed isn't connected, run `lilygo connect`; if that fails,
        ask the user to wake the T-Embed and open the Home tab.

        Most useful commands:

        | Goal | Command |
        |---|---|
        | Link / battery / what's running | `lilygo status` |
        | Wardriving (phone GPS + T-Embed Wi-Fi) | `lilygo wardrive start [wifi\\|ble\\|both]`, `lilygo wardrive status [N]`, `lilygo wardrive stop` |
        | Nearby Wi-Fi access points | `lilygo wifi scan` |
        | Nearby Bluetooth devices | `lilygo bt scan` |
        | Open any Bruce feature by menu path | `lilygo run "RF\\|Spectrum"` (see `lilygo tree`) |
        | Stop whatever runs on the device | `lilygo stop` |
        | What's on the device screen | `lilygo menu` |
        | Press a key on the device | `lilygo nav up\\|down\\|sel\\|esc` |
        | IR remotes | `lilygo ir list`, `lilygo ir buttons <remote>`, `lilygo ir send <remote> <button>`, `lilygo ir learn [name]` |
        | Sub-GHz | `lilygo sub list`, `lilygo sub send <file>`, `lilygo sub record [name]` |
        | NFC / RFID | `lilygo nfc read [name]` |
        | LED ring / speaker | `lilygo led <RRGGBB\\|rainbow\\|off>`, `lilygo tone <hz> <ms>`, `lilygo say <text>` |
        | Device files (LittleFS) | `lilygo fs ls /littlefs`, `lilygo fs get <path>`, `lilygo fs put <local> <path>`, `lilygo fs rm <path>` |
        | CPU / RAM of the device | `lilygo sys` |
        | Raw Bruce shell (advanced) | `lilygo sh <line>` (e.g. `lilygo sh help`, `lilygo sh ls /littlefs`) |
        | Tell the user something on screen | `lilygo toast "<text>"` |

        ## Files

        - `~/workspace/lilygo-files` → the app's file library (the same files as in the Remotes / Sub-GHz / NFC
          screens): `ir/`, `sub/`, `nfc/`, `js/`, `badusb/`, `wd/` (wardrive CSVs in WiGLE format). Read them
          directly. New files the user should see in Files go to `~/workspace/lilygo-files/Agent/`.
        - `lilygo files` lists the library with where each file lives (iPhone, T-Embed or both).
        - `lilygo fs get` downloads a device file to `lilygo-files/Agent/downloads/`.

        ## Wardriving recipe

        1. `lilygo status` (connected? GPS fix?).
        2. `lilygo wardrive start wifi` — uses the iPhone's GPS; the T-Embed scans.
        3. While the user walks or drives, check now and then with `lilygo wardrive status 10` (don't poll faster
           than every 30 s; use `sleep 30`).
        4. `lilygo wardrive stop` saves a WiGLE CSV into `lilygo-files/wd/`. Summarize: count, open networks,
           strongest networks, anything interesting.

        ## Rules

        - Only do what the user asked. Jamming, deauth, spam and Evil Portal attacks are only OK on networks and
          devices the user owns or is explicitly authorized to test — ask if it isn't clear.
        - Long-running device features keep running until `lilygo stop`. Always stop what you started.
        - Never print or copy the bridge token from `lilygo-files/.agent/`.
        - If a command fails twice, tell the user what happened instead of retrying in a loop.
        """
}

// MARK: - Minimal HTTP/1.1 for the loopback bridge

public struct AgentHTTPRequest: Equatable, Sendable {
    public var method: String
    public var path: String
    public var headers: [String: String]  // lower-cased names
    public var body: Data

    /// Parses one request. Returns nil while more bytes are needed; throws on garbage.
    public static func parse(_ data: Data, maxBody: Int = 1 << 20) throws -> AgentHTTPRequest? {
        let sep = Data("\r\n\r\n".utf8)
        guard let r = data.range(of: sep) else {
            if data.count > 16 * 1024 { throw AgentHTTPError.tooLarge }
            return nil
        }
        let head = String(decoding: data[data.startIndex..<r.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count >= 2 else { throw AgentHTTPError.malformed }
        var headers: [String: String] = [:]
        for l in lines {
            guard let c = l.firstIndex(of: ":") else { continue }
            headers[l[..<c].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0 else { throw AgentHTTPError.malformed }
        guard length <= maxBody else { throw AgentHTTPError.tooLarge }
        let bodyStart = r.upperBound
        guard data.count - (bodyStart - data.startIndex) >= length else { return nil }
        let body = data.subdata(in: bodyStart..<(bodyStart + length))
        return AgentHTTPRequest(method: String(start[0]), path: String(start[1]), headers: headers, body: body)
    }

    /// `lilygo` sends its arguments NUL-separated (so they may contain spaces and newlines).
    public var arguments: [String] {
        var parts = body.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if parts.last == "" { parts.removeLast() }
        return parts
    }
}

public enum AgentHTTPError: Error, Equatable { case malformed, tooLarge }

public enum AgentHTTP {
    /// HTTP status for an exit code; `lilygo` maps it back.
    public static func status(for code: Int) -> Int {
        switch code {
        case 0: return 200
        case 2: return 400
        case 3: return 503
        default: return 422
        }
    }

    public static func response(status: Int, text: String) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 413: reason = "Payload Too Large"
        case 503: reason = "Service Unavailable"
        default: reason = "Unprocessable Entity"
        }
        let body = Data(text.utf8)
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }

    /// Constant-time token comparison.
    public static func authorized(_ req: AgentHTTPRequest, token: String) -> Bool {
        guard let h = req.headers["authorization"], h.hasPrefix("Bearer ") else { return false }
        let a = Array(h.dropFirst(7).utf8), b = Array(token.utf8)
        guard a.count == b.count, !b.isEmpty else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// Whole request → response, with auth and routing. `run` executes the `lilygo` arguments.
    @MainActor
    public static func handle(_ req: AgentHTTPRequest, token: String, run: ([String]) async -> AgentReply) async -> Data {
        guard authorized(req, token: token) else { return response(status: 401, text: "lilygo: bad bridge token (restart the Agent tab)\n") }
        switch (req.method, req.path) {
        case ("GET", "/v1/ping"): return response(status: 200, text: "pong\n")
        case ("POST", "/v1/run"):
            let r = await run(req.arguments)
            return response(status: status(for: r.code), text: r.text)
        default: return response(status: 404, text: "unknown endpoint\n")
        }
    }
}

// MARK: - Commands

extension AppModel {
    public static let agentHelp = """
        lilygo — drive the LilyGO T-Embed through the EmbedLink app

          status                         link, battery, screen, running feature, wardrive, GPS
          connect | disconnect           BLE link to the T-Embed
          sh [-t SECS] <line…>           raw T-Embed shell (Bruce CLI + EmbedLink aliases; try: sh help)
          menu                           what the T-Embed screen shows now
          tree [A|B]                     Bruce's menu tree (the paths `run` accepts)
          run "A|B|C"                    open a Bruce feature by menu path, e.g. run "RF|Spectrum"
          stop                           stop whatever runs on the T-Embed (Back until a menu)
          nav up|down|sel|esc|next|prev  press a key on the T-Embed
          wardrive start [wifi|ble|both] | stop | status [N]
          gps                            the iPhone's GPS fix
          wifi scan                      nearby Wi-Fi access points
          bt scan                        nearby Bluetooth LE devices
          ir list | buttons <remote> | send <remote> <button> | learn [name]
          sub list | send <file> | record [name] [MHz]
          nfc read [name]
          led <RRGGBB|rainbow|breathe|chase|off>    tone <hz> <ms>    say <text…>
          files [ir|sub|nfc|js|badusb|wd]  the app's file library (also at ~/workspace/lilygo-files)
          fs ls <path> | get <path> | put </mnt/iPhone/…> <path> | rm <path>    T-Embed files
          sys                            T-Embed CPU / RAM / storage
          toast <text…>                  show a message in the app
          log                            recent activity in the app
        """

    /// Runs one `lilygo` command line (already split into arguments).
    public func agentRun(_ args: [String]) async -> AgentReply {
        let reply = await agentDispatch(args)
        let line = args.joined(separator: " ")
        if !line.isEmpty && args.first != "help" {
            agentLog.insert(AgentLogLine(command: line, ok: reply.code == 0, date: Date()), at: 0)
            if agentLog.count > 30 { agentLog.removeLast(agentLog.count - 30) }
        }
        return reply
    }

    private func agentDispatch(_ args: [String]) async -> AgentReply {
        guard let cmd = args.first?.lowercased() else { return .ok(Self.agentHelp) }
        let rest = Array(args.dropFirst())
        switch cmd {
        case "help", "-h", "--help": return .ok(Self.agentHelp)
        case "ping": return .ok("pong")
        case "status": return .ok(agentStatus())
        case "connect": return await agentConnect()
        case "disconnect":
            disconnect()
            return .ok("disconnected")
        case "sh": return await agentShell(rest)
        case "menu": return await agentMenu()
        case "tree": return agentTree(rest)
        case "run": return await agentRunBruce(rest)
        case "stop":
            guard isConnected else { return .notConnected }
            return await stopFeature() ? .ok("stopped") : .fail("stop: the T-Embed didn't confirm (check `lilygo menu`)")
        case "nav": return await agentNav(rest)
        case "wardrive", "wd": return await agentWardrive(rest)
        case "gps": return agentGPS()
        case "wifi": return await agentWifi(rest)
        case "bt", "ble": return await agentBT(rest)
        case "ir": return await agentIR(rest)
        case "sub", "subghz": return await agentSub(rest)
        case "nfc", "rfid": return await agentNFC(rest)
        case "led": return await agentLED(rest)
        case "tone": return await agentTone(rest)
        case "say":
            guard isConnected else { return .notConnected }
            guard !rest.isEmpty else { return .usage("say <text…>") }
            return .ok(await runDirect("tts \(rest.joined(separator: " "))", title: "Say", timeout: 15))
        case "files": return agentFiles(rest)
        case "fs": return await agentFS(rest)
        case "sys", "top": return await agentSys()
        case "toast":
            guard !rest.isEmpty else { return .usage("toast <text…>") }
            showToast("🤖 " + rest.joined(separator: " "))
            return .ok("shown")
        case "log": return .ok(activity.isEmpty ? "(no activity yet)" : activity.map { "\($0.timeText)  \($0.text)" }.joined(separator: "\n"))
        default: return AgentReply(2, "lilygo: unknown command '\(cmd)'\n\n" + Self.agentHelp)
        }
    }

    /// Polls `cond` every 50 ms until it holds or `seconds` (scaled for tests) pass.
    @discardableResult
    func agentWait(_ seconds: Double, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds * max(timeScale, 0.05))
        while Date() < end {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return cond()
    }

    // MARK: status / link

    func agentStatus() -> String {
        var l: [String] = []
        switch linkStatus {
        case .connected:
            var s = "T-Embed: connected"
            if let d = deviceInfo { s += " · \(d.board) · \(d.firmware)" }
            if let b = battery { s += " · battery \(b)%" }
            if let r = linkRSSI { s += " · RSSI \(r) dBm" }
            l.append(s)
        case .unavailable(let why): l.append("T-Embed: Bluetooth unavailable (\(why))")
        case .scanning, .connecting, .handshaking: l.append("T-Embed: connecting…")
        case .disconnected: l.append("T-Embed: not connected")
        }
        if useSimulator { l.append("mode: simulated T-Embed (demo, no real radio)") }
        if let s = deviceScreen, isConnected { l.append("screen: \(s)") }
        if let p = bruceRun { l.append("running: \(p.joined(separator: " › "))") }
        if directRunning { l.append("running: \(directTitle)") }
        if portalOn || portalReleased { l.append("evil portal: on \(portalSSID)\(portalReleased ? " (link released)" : "")") }
        let w = wardrive
        if w.running {
            l.append("wardrive: running (\(w.mode)) · \(w.networks.count) networks · \(w.openCount) open · level \(w.level) (\(w.xp) XP)")
        } else {
            l.append("wardrive: stopped · level \(w.level) (\(w.xp) XP)")
        }
        l.append("gps: " + gpsLine())
        l.append("storage default: \(storageDefault.displayName)")
        return l.joined(separator: "\n")
    }

    func gpsLine() -> String {
        guard let f = lastFix else { return gpsFromPhone ? "no fix yet (starts with wardriving / GPS)" : "off (GPS Source: Module)" }
        let age = Int(Date().timeIntervalSince(f.timestamp))
        return String(format: "%.6f, %.6f ±%.0f m · %d s ago", f.lat, f.lon, f.acc, max(0, age))
    }

    func agentConnect() async -> AgentReply {
        if isConnected { return .ok(agentStatus()) }
        connect()
        if await agentWait(25, { self.isConnected }) { return .ok(agentStatus()) }
        if case .unavailable(let why) = linkStatus { return .fail("Bluetooth unavailable: \(why)") }
        return AgentReply(3, "couldn't connect within 25 s — is the T-Embed on and nearby? (status: \(linkStatus))")
    }

    // MARK: shell / menus

    func agentShell(_ a: [String]) async -> AgentReply {
        var args = a
        var timeout: TimeInterval = 20
        if args.first == "-t", args.count >= 2, let t = TimeInterval(args[1]) {
            timeout = min(max(t, 1), 600)
            args.removeFirst(2)
        }
        guard !args.isEmpty else { return .usage("sh [-t SECS] <line…>") }
        guard isConnected, let link else { return .notConnected }
        var out = ""
        do {
            let code = try await link.shell(args.joined(separator: " "), timeout: timeout) { out += $0 }
            return AgentReply(code == 0 ? 0 : 1, out)
        } catch {
            return .fail(out + "sh: \(error)")
        }
    }

    func agentMenu() async -> AgentReply {
        guard isConnected else { return .notConnected }
        guard let m = await refreshBruceMenu() else { return .fail("menu: no answer from the T-Embed") }
        var l = ["\(m.title.isEmpty ? "(untitled)" : m.title) · \(m.live ? "menu on screen" : "a feature is running (menu below is its parent)")"]
        for (i, o) in m.options.enumerated() { l.append("\(i == m.active ? ">" : " ") \(i): \(o)") }
        return .ok(l.joined(separator: "\n"))
    }

    static func agentPath(_ args: [String]) -> [String] {
        let joined = args.joined(separator: " ")
        let seps = CharacterSet(charactersIn: "|›>/")
        return joined.components(separatedBy: seps).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Fixes case and prefixes against the menu tree ("rf|spec" → ["RF", "Spectrum"]).
    static func agentResolve(_ path: [String]) -> [String]? {
        var node = BruceTreeNode.root
        var out: [String] = []
        for p in path {
            guard let n = node else { return nil }
            let lp = p.lowercased()
            let hit = n.kids.first { $0.name.lowercased() == lp } ?? n.kids.first { $0.name.lowercased().hasPrefix(lp) }
            guard let h = hit else { return nil }
            out.append(h.name)
            node = h
        }
        return out
    }

    func agentTree(_ a: [String]) -> AgentReply {
        let path = Self.agentPath(a)
        guard let resolved = Self.agentResolve(path), let node = BruceTreeNode.node(at: resolved) else {
            return .fail("tree: no menu at '\(path.joined(separator: "|"))'")
        }
        var l: [String] = []
        func walk(_ n: BruceTreeNode, _ depth: Int) {
            for k in n.kids where !BruceMenu.isNavigation(k.name) {
                l.append(String(repeating: "  ", count: depth) + k.name + (k.isLeaf ? "" : " ›"))
                if depth < (resolved.isEmpty ? 1 : 3) { walk(k, depth + 1) }
            }
        }
        walk(node, 0)
        let head = resolved.isEmpty ? "Main menu (use: lilygo tree WiFi)" : resolved.joined(separator: "|")
        return .ok(head + "\n" + l.joined(separator: "\n"))
    }

    func agentRunBruce(_ a: [String]) async -> AgentReply {
        let path = Self.agentPath(a)
        guard !path.isEmpty else { return .usage("run \"A|B|C\"  (see lilygo tree)") }
        guard isConnected else { return .notConnected }
        let resolved = Self.agentResolve(path) ?? path
        let before = toast?.id
        if await runBruce(resolved) {
            var s = "started: \(resolved.joined(separator: " › "))"
            if BruceNative.match(resolved) != nil { s += "\n(result comes back to the app; for captures use `lilygo ir learn` / `sub record` / `nfc read`)" }
            if BruceApp.pausesLink(resolved, radioShare: deviceInfo?.has("radioshare") == true) {
                s += "\nthe BLE link pauses while this runs; it comes back when the feature ends on the device"
            }
            return .ok(s)
        }
        let why = toast?.id != before ? (toast?.text ?? "") : ""
        return .fail("run: \(resolved.joined(separator: " › ")) failed\(why.isEmpty ? "" : " — \(why)")")
    }

    func agentNav(_ a: [String]) async -> AgentReply {
        let aliases = ["ok": "sel", "select": "sel", "enter": "sel", "back": "esc"]
        guard let raw = a.first?.lowercased(), let key = BruceNav(rawValue: aliases[raw] ?? raw) else {
            return .usage("nav up|down|sel|esc|next|prev|nextpage|prevpage")
        }
        guard isConnected else { return .notConnected }
        _ = await bruceShell("menunav \(key.rawValue)")
        try? await Task.sleep(nanoseconds: 300_000_000)
        return await agentMenu()
    }

    // MARK: wardrive / GPS

    func agentWardrive(_ a: [String]) async -> AgentReply {
        switch a.first?.lowercased() ?? "status" {
        case "start":
            let mode: String
            switch a.dropFirst().first?.lowercased() ?? "wifi" {
            case "wifi", "wi-fi": mode = "WiFi"
            case "ble", "bt": mode = "BLE"
            case "both", "all", "wifi+ble": mode = "WiFi+BLE"
            default: return .usage("wardrive start [wifi|ble|both]")
            }
            if wardrive.running { return .ok("already running (\(wardrive.mode))\n" + wardriveSummary(10)) }
            guard isConnected else { return .notConnected }
            if let err = await startWardrive(mode: mode) { return .fail("wardrive: \(err)") }
            return .ok("wardrive started (\(mode)) — phone GPS feeds the T-Embed. Check with `lilygo wardrive status`.")
        case "stop":
            guard wardrive.running else { return .ok("not running\n" + wardriveSummary(0)) }
            let n = wardrive.networks.count
            await stopWardrive()
            let saved = files.filter { $0.kind == .wd }.max { $0.modified < $1.modified }
            var s = "wardrive stopped · \(n) networks"
            if n > 0, let f = saved, f.location.hasPhoneCopy { s += "\nsaved: \(AgentWorkspace.guestMount)/wd/\(f.name)" }
            return .ok(s)
        case "status", "list":
            let n = a.dropFirst().first.flatMap { Int($0) } ?? 10
            return .ok(wardriveSummary(max(0, min(n, 200))))
        default: return .usage("wardrive start [wifi|ble|both] | stop | status [N]")
        }
    }

    func wardriveSummary(_ top: Int) -> String {
        let w = wardrive
        var l = ["\(w.running ? "running" : "stopped") · mode \(w.mode) · \(w.networks.count) networks · \(w.openCount) open · \(w.wpa3Count) WPA3 · level \(w.level) (\(w.xp) XP)"]
        if !w.achievements.isEmpty { l.append("achievements: " + w.achievements.map(\.title).joined(separator: ", ")) }
        l.append("gps: " + gpsLine())
        let nets = w.networks.sorted { $0.rssi > $1.rssi }.prefix(top)
        if !nets.isEmpty {
            l.append("strongest:")
            for n in nets {
                l.append("  \(n.rssi) dBm  ch\(n.channel)  \(n.security.padding(toLength: 5, withPad: " ", startingAt: 0))  \(n.ssid.isEmpty ? "(hidden)" : n.ssid)  \(n.bssid)")
            }
        }
        return l.joined(separator: "\n")
    }

    func agentGPS() -> AgentReply {
        guard let f = lastFix else { return .fail("gps: " + gpsLine()) }
        return .ok(String(format: "lat %.6f\nlon %.6f\nalt %.0f m\naccuracy %.0f m\nspeed %.1f m/s\nage %d s",
                          f.lat, f.lon, f.alt, f.acc, f.speed, Int(Date().timeIntervalSince(f.timestamp))))
    }

    // MARK: scans

    func agentWifi(_ a: [String]) async -> AgentReply {
        guard a.first?.lowercased() ?? "scan" == "scan" else { return .usage("wifi scan") }
        guard isConnected else { return .notConnected }
        guard deviceInfo?.has("wifiscan") == true else { return .fail("this firmware can't scan Wi-Fi headlessly (update the T-Embed), or use: lilygo run \"WiFi|Wifi Atks\"") }
        wifiScan()
        await agentWait(20) { !self.wifiScanning }
        let aps = wifiScanResults
        guard !aps.isEmpty else { return .ok("no Wi-Fi networks found") }
        var l = ["\(aps.count) networks:"]
        for ap in aps {
            l.append("  \(ap.rssi.map { "\($0)" } ?? "?") dBm  ch\(ap.channel.map { "\($0)" } ?? "?")  \((ap.security ?? "?").padding(toLength: 5, withPad: " ", startingAt: 0))  \(ap.ssid.isEmpty ? "(hidden)" : ap.ssid)")
        }
        return .ok(l.joined(separator: "\n"))
    }

    func agentBT(_ a: [String]) async -> AgentReply {
        guard a.first?.lowercased() ?? "scan" == "scan" else { return .usage("bt scan") }
        guard isConnected else { return .notConnected }
        scanBluetooth()
        await agentWait(1) { self.finderScanning }
        await agentWait(15) { !self.finderScanning }
        let ds = foundDevices.sorted { $0.rssi > $1.rssi }
        guard !ds.isEmpty else { return .ok("no Bluetooth devices found") }
        return .ok((["\(ds.count) devices:"] + ds.map { "  \($0.rssi) dBm  \($0.mac)  \($0.name)" }).joined(separator: "\n"))
    }

    // MARK: captures (IR / Sub-GHz / NFC)

    /// Waits for the capture's save sheet and saves it with the default location (or `name`).
    func agentAwaitCapture(_ kind: FileKind, name: String?, running: () -> Bool, seconds: Double) async -> AgentReply {
        await agentWait(seconds) { self.pendingSave != nil || !running() }
        if let p = pendingSave, p.capture.kind == kind || kind == .other {
            let final = (name?.isEmpty == false ? name! : p.name)
            commitSave(name: final, location: p.location)
            await agentWait(10) { self.files.contains { $0.kind == kind && $0.name.hasPrefix((final as NSString).deletingPathExtension) } }
            let saved = files.filter { $0.kind == kind }.max { $0.modified < $1.modified }
            var s = "captured: \(p.capture.meta.isEmpty ? p.name : p.capture.meta)"
            if let f = saved {
                s += "\nsaved as \(f.name) → \(f.location.displayName)"
                if f.location.hasPhoneCopy { s += "\nfile: \(AgentWorkspace.guestMount)/\(kind.folder)/\(f.name)" }
            }
            return .ok(s)
        }
        if running() { return .fail("nothing captured in time") }
        // Saved by the device's own dialog (iPhone / LittleFS + iPhone), or cancelled.
        if let f = files.filter({ $0.kind == kind }).max(by: { $0.modified < $1.modified }), Date().timeIntervalSince(f.modified) < 60 {
            return .ok("captured and saved as \(f.name) → \(f.location.displayName)")
        }
        return .fail("nothing captured")
    }

    func agentIR(_ a: [String]) async -> AgentReply {
        let sub = a.first?.lowercased() ?? "list"
        switch sub {
        case "list":
            let rs = remoteFiles
            return .ok(rs.isEmpty ? "no IR remotes yet" : rs.map { "\($0.name)  [\($0.location.badge)]\($0.meta.isEmpty ? "" : "  \($0.meta)")" }.joined(separator: "\n"))
        case "buttons", "send":
            guard a.count >= 2 else { return .usage("ir buttons <remote> | ir send <remote> <button>") }
            guard let e = findFile(a[1], kind: .ir) else { return .fail("ir: no remote named '\(a[1])' (see lilygo ir list)") }
            guard let f = await loadRemote(e) else { return .fail("ir: couldn't read \(e.name)") }
            if sub == "buttons" { return .ok(f.signals.map(\.name).joined(separator: "\n")) }
            guard a.count >= 3 else { return .usage("ir send <remote> <button>") }
            let button = a[2...].joined(separator: " ")
            guard let sig = f.signal(named: button) else {
                return .fail("ir: no button '\(button)' in \(e.name). Buttons: \(f.signals.map(\.name).joined(separator: ", "))")
            }
            guard isConnected else { return .notConnected }
            sendIR(remote: e, signal: sig)
            return .ok("sent \(e.name) › \(sig.name)")
        case "learn":
            guard isConnected else { return .notConnected }
            learnIR()
            return await agentAwaitCapture(.ir, name: a.dropFirst().first, running: { self.irLearning }, seconds: 30)
        default: return .usage("ir list | buttons <remote> | send <remote> <button> | learn [name]")
        }
    }

    func agentSub(_ a: [String]) async -> AgentReply {
        switch a.first?.lowercased() ?? "list" {
        case "list":
            let fs = subFiles
            return .ok(fs.isEmpty ? "no Sub-GHz files yet" : fs.map { "\($0.name)  [\($0.location.badge)]\($0.meta.isEmpty ? "" : "  \($0.meta)")" }.joined(separator: "\n"))
        case "send":
            guard a.count >= 2 else { return .usage("sub send <file>") }
            guard let e = findFile(a[1], kind: .sub) else { return .fail("sub: no file named '\(a[1])' (see lilygo sub list)") }
            guard isConnected else { return .notConnected }
            sendSub(e)
            await agentWait(1) { self.busyFiles.contains(e.id) }
            await agentWait(30) { !self.busyFiles.contains(e.id) }
            return .ok("sent \(e.name)")
        case "record":
            guard isConnected else { return .notConnected }
            if a.count >= 3, let f = Double(a[2]) { subFreq = String(format: "%.2f", f) }
            recordSub()
            return await agentAwaitCapture(.sub, name: a.dropFirst().first, running: { self.subListening }, seconds: 60)
        default: return .usage("sub list | send <file> | record [name] [MHz]")
        }
    }

    func agentNFC(_ a: [String]) async -> AgentReply {
        guard a.first?.lowercased() ?? "read" == "read" else { return .usage("nfc read [name]") }
        guard isConnected else { return .notConnected }
        readNFC()
        let r = await agentAwaitCapture(.nfc, name: a.dropFirst().first, running: { self.nfcReading }, seconds: 30)
        guard r.code == 0, let c = lastCard else { return r }
        return .ok("\(c.type) · UID \(c.uid) · ATQA \(c.atqa) · SAK \(c.sak)\n" + r.text)
    }

    func findFile(_ raw: String, kind: FileKind) -> FileEntry? {
        let n = (raw as NSString).lastPathComponent.lowercased()
        let pool = files.filter { $0.kind == kind }
        return pool.first { $0.name.lowercased() == n }
            ?? pool.first { ($0.name as NSString).deletingPathExtension.lowercased() == n }
            ?? pool.first { RemoteLayout.displayName(fileName: $0.name).lowercased() == n }
            ?? pool.first { $0.name.lowercased().hasPrefix(n) }
    }

    // MARK: LED / speaker

    func agentLED(_ a: [String]) async -> AgentReply {
        guard let v = a.first?.lowercased() else { return .usage("led <RRGGBB|rainbow|breathe|chase|off>") }
        guard isConnected else { return .notConnected }
        let hex = v.replacingOccurrences(of: "#", with: "")
        let line: String
        if v == "off" {
            line = "led off"
        } else if hex.count == 6, hex.allSatisfy(\.isHexDigit) {
            line = "led hex \(hex)"
        } else if let c = ["red": "ff0000", "green": "00ff00", "blue": "0000ff", "white": "ffffff", "orange": "ff7a1a", "purple": "8000ff", "pink": "ff5ac8", "cyan": "5ac8fa", "yellow": "ffd60a"][v] {
            line = "led hex \(c)"
        } else {
            line = "led effect \(v)"
        }
        return .ok(await runDirect(line, title: "LED \(v)", timeout: 6).nilIfBlank ?? "ok")
    }

    func agentTone(_ a: [String]) async -> AgentReply {
        guard a.count >= 2, let hz = Int(a[0]), let ms = Int(a[1]), (20...20000).contains(hz), (1...10000).contains(ms) else {
            return .usage("tone <hz 20-20000> <ms 1-10000>")
        }
        guard isConnected else { return .notConnected }
        return .ok(await runDirect("tone \(hz) \(ms)", title: "Tone \(hz) Hz", timeout: Double(ms) / 1000 + 5).nilIfBlank ?? "ok")
    }

    // MARK: files

    func agentFiles(_ a: [String]) -> AgentReply {
        let kind = a.first.flatMap { FileKind(rawValue: $0.lowercased()) }
        if let k = a.first, kind == nil { return .usage("files [\(FileKind.allCases.map(\.rawValue).joined(separator: "|"))] (got '\(k)')") }
        let list = files.filter { kind == nil || $0.kind == kind }.sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) }
        guard !list.isEmpty else { return .ok("no files") }
        return .ok(list.map { e in
            var s = "\(e.kind.label.padding(toLength: 4, withPad: " ", startingAt: 0)) \(e.name)  [\(e.location.badge)]  \(e.size) B"
            if !e.meta.isEmpty { s += "  \(e.meta)" }
            if e.location.hasPhoneCopy { s += "\n     \(AgentWorkspace.guestMount)/\(e.kind.folder)/\(e.name)" }
            return s
        }.joined(separator: "\n"))
    }

    func agentFS(_ a: [String]) async -> AgentReply {
        guard let sub = a.first?.lowercased() else { return .usage("fs ls <path> | get <path> | put </mnt/iPhone/…> <path> | rm <path>") }
        guard isConnected, let link else { return .notConnected }
        func devPath(_ p: String) -> String { p.hasPrefix("/") ? p : EmbedLinkProtocol.littlefsRoot + "/" + p }
        do {
            switch sub {
            case "ls":
                let p = devPath(a.dropFirst().first ?? EmbedLinkProtocol.littlefsRoot)
                let items = try await link.list(path: p)
                return .ok(items.isEmpty ? "(empty) \(p)" : items.map { $0.isDir ? "\($0.name)/" : "\($0.name)  \($0.size) B" }.joined(separator: "\n"))
            case "get":
                guard a.count >= 2 else { return .usage("fs get <device path>") }
                let p = devPath(a[1])
                let data = try await link.getFile(path: p)
                let dir = AgentWorkspace.downloads(in: store.root)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let name = FileStore.sanitize((p as NSString).lastPathComponent)
                try data.write(to: dir.appendingPathComponent(name), options: .atomic)
                return .ok("\(data.count) B → \(AgentWorkspace.guestMount)/\(AgentWorkspace.folder)/downloads/\(name)")
            case "put":
                guard a.count >= 3 else { return .usage("fs put </mnt/iPhone/…> <device path>") }
                guard let url = AgentWorkspace.hostURL(forGuestPath: a[1], docs: store.root) else {
                    return .fail("fs put: the source must be under \(AgentWorkspace.guestMount)/ (copy it to ~/workspace/lilygo-files/Agent/ first)")
                }
                let data = try Data(contentsOf: url)
                guard data.count <= 1_000_000 else { return .fail("fs put: \(data.count) B is over the 1 MB BLE limit") }
                let p = devPath(a[2].hasSuffix("/") ? a[2] + url.lastPathComponent : a[2])
                try await link.putFile(path: p, data: data)
                return .ok("\(data.count) B → \(p)")
            case "rm":
                guard a.count >= 2 else { return .usage("fs rm <device path>") }
                try await link.remove(path: devPath(a[1]))
                return .ok("removed \(devPath(a[1]))")
            default: return .usage("fs ls <path> | get <path> | put </mnt/iPhone/…> <path> | rm <path>")
            }
        } catch {
            return .fail("fs \(sub): \(error)")
        }
    }

    func agentSys() async -> AgentReply {
        guard isConnected, let link else { return .notConnected }
        guard let s = try? await link.systemInfo(tasks: false) else {
            return await agentShell(["meminfo"])
        }
        func kb(_ v: Int?) -> String { v.map { "\($0 / 1024) KB" } ?? "?" }
        var l: [String] = []
        if let u = s.uptime { l.append("uptime \(u / 3600)h \(u / 60 % 60)m") }
        if let b = s.battery { l.append("battery \(b)%") }
        if let m = s.cpuMHz {
            let loads = s.coreLoad.map { $0.map { String(format: "%.0f%%", $0) } ?? "?" }.joined(separator: " / ")
            l.append("cpu \(m) MHz · load \(loads)" + (s.temperature.map { String(format: " · %.0f °C", $0) } ?? ""))
        }
        l.append("internal RAM free \(kb(s.internalFree)) of \(kb(s.internalTotal)) · min \(kb(s.internalMinFree))")
        l.append("PSRAM free \(kb(s.psramFree)) of \(kb(s.psramTotal))")
        if let u = s.littlefsUsed, let t = s.littlefsTotal { l.append("LittleFS \(kb(u)) used of \(kb(t))") }
        if let sc = s.screen { l.append("screen \(sc)") }
        let on = s.services.filter(\.on).map(\.name)
        if !on.isEmpty { l.append("services on: " + on.joined(separator: ", ")) }
        return .ok(l.joined(separator: "\n"))
    }
}

extension String {
    var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}
