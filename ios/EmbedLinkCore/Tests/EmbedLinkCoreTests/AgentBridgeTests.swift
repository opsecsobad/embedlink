import Foundation
import XCTest

@testable import EmbedLinkCore

/// The Agent tab's `lilygo` bridge: HTTP framing, auth, and commands against the simulated T-Embed.
final class AgentBridgeTests: XCTestCase {
    @MainActor
    func makeModel(connect: Bool = true) async -> (AppModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-agent-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "el-agent-\(UUID().uuidString)")!
        defaults.set(true, forKey: "el.simulator")
        let model = AppModel(services: NullServices(), storeRoot: dir, defaults: defaults)
        model.timeScale = 0.01
        if connect {
            model.connect()
            await waitUntil(5) { model.isConnected }
        }
        return (model, dir)
    }

    func testHTTPParseWaitsForBodyAndSplitsArguments() throws {
        let body = Data("ir\0send\0LG TV\0power\0".utf8)
        let head = "POST /v1/run HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer abc\r\nContent-Length: \(body.count)\r\n\r\n"
        let full = Data(head.utf8) + body
        XCTAssertNil(try AgentHTTPRequest.parse(Data(head.utf8)))
        XCTAssertNil(try AgentHTTPRequest.parse(full.prefix(full.count - 3)))
        let r = try XCTUnwrap(AgentHTTPRequest.parse(full))
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.path, "/v1/run")
        XCTAssertEqual(r.headers["authorization"], "Bearer abc")
        XCTAssertEqual(r.arguments, ["ir", "send", "LG TV", "power"])
        XCTAssertThrowsError(try AgentHTTPRequest.parse(Data("POST /v1/run HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)))
        XCTAssertThrowsError(try AgentHTTPRequest.parse(Data("garbage\r\n\r\n".utf8)))
    }

    @MainActor
    func testHandleChecksTokenAndRoutes() async throws {
        let token = AgentWorkspace.makeToken()
        XCTAssertEqual(token.count, 64)
        func req(_ auth: String?, _ path: String = "/v1/run", _ body: String = "ping\0") -> AgentHTTPRequest {
            var h: [String: String] = [:]
            if let auth { h["authorization"] = auth }
            return AgentHTTPRequest(method: path == "/v1/ping" ? "GET" : "POST", path: path, headers: h, body: Data(body.utf8))
        }
        let run: ([String]) async -> AgentReply = { _ in .ok("pong") }
        var out = String(decoding: await AgentHTTP.handle(req(nil), token: token, run: run), as: UTF8.self)
        XCTAssertTrue(out.hasPrefix("HTTP/1.1 401"))
        out = String(decoding: await AgentHTTP.handle(req("Bearer " + String(token.reversed())), token: token, run: run), as: UTF8.self)
        XCTAssertTrue(out.hasPrefix("HTTP/1.1 401"))
        out = String(decoding: await AgentHTTP.handle(req("Bearer " + token), token: token, run: run), as: UTF8.self)
        XCTAssertTrue(out.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(out.hasSuffix("\r\n\r\npong\n"))
        out = String(decoding: await AgentHTTP.handle(req("Bearer " + token, "/nope"), token: token, run: run), as: UTF8.self)
        XCTAssertTrue(out.hasPrefix("HTTP/1.1 404"))
        XCTAssertEqual(AgentHTTP.status(for: 3), 503)
        XCTAssertEqual(AgentHTTP.status(for: 2), 400)
        XCTAssertEqual(AgentHTTP.status(for: 1), 422)
    }

    func testWorkspaceFilesAndGuestPaths() throws {
        let docs = FileManager.default.temporaryDirectory.appendingPathComponent("el-ws-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: docs) }
        let md = AgentWorkspace.installClaudeMD(in: docs)
        XCTAssertTrue(try String(contentsOf: md, encoding: .utf8).contains("lilygo status"))
        try Data("mine".utf8).write(to: md)
        AgentWorkspace.installClaudeMD(in: docs)
        XCTAssertEqual(try String(contentsOf: md, encoding: .utf8), "mine")  // user edits survive
        AgentWorkspace.installClaudeMD(in: docs, overwrite: true)
        XCTAssertNotEqual(try String(contentsOf: md, encoding: .utf8), "mine")

        try AgentWorkspace.writeBridgeEnv(in: docs, port: 4321, token: "t0k")
        let env = try String(contentsOf: AgentWorkspace.bridgeEnv(in: docs), encoding: .utf8)
        XCTAssertTrue(env.contains("EMBEDLINK_PORT=4321\n"))
        XCTAssertTrue(env.contains("EMBEDLINK_TOKEN=t0k\n"))

        XCTAssertEqual(AgentWorkspace.hostURL(forGuestPath: "/mnt/iPhone/ir/a.ir", docs: docs), docs.appendingPathComponent("ir").appendingPathComponent("a.ir"))
        XCTAssertNil(AgentWorkspace.hostURL(forGuestPath: "/mnt/iPhone/../etc/passwd", docs: docs))
        XCTAssertNil(AgentWorkspace.hostURL(forGuestPath: "/etc/passwd", docs: docs))
        XCTAssertNil(AgentWorkspace.hostURL(forGuestPath: "/mnt/iPhone/", docs: docs))
    }

    @MainActor
    func testNotConnectedAndUsage() async {
        let (m, dir) = await makeModel(connect: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = await m.agentRun(["status"])
        XCTAssertEqual(s.code, 0)
        XCTAssertTrue(s.text.contains("T-Embed: not connected"))
        do { let r = await m.agentRun(["sh", "ls"]); XCTAssertEqual(r.code, 3, r.text) }
        do { let r = await m.agentRun(["wardrive", "start"]); XCTAssertEqual(r.code, 3, r.text) }
        do { let r = await m.agentRun(["bogus"]); XCTAssertEqual(r.code, 2, r.text) }
        do { let r = await m.agentRun(["wardrive", "start", "lte"]); XCTAssertEqual(r.code, 2, r.text) }
        do { let r = await m.agentRun([]); XCTAssertTrue(r.text.contains("lilygo — drive"), r.text) }
        XCTAssertEqual(m.agentLog.first?.command, "wardrive start lte")
        XCTAssertEqual(m.agentLog.first?.ok, false)
    }

    @MainActor
    func testConnectStatusShellAndMenus() async {
        let (m, dir) = await makeModel(connect: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = await m.agentRun(["connect"])
        XCTAssertEqual(c.code, 0, c.text)
        XCTAssertTrue(c.text.contains("T-Embed: connected · T-Embed CC1101"), c.text)
        XCTAssertTrue(c.text.contains("simulated"))

        let sh = await m.agentRun(["sh", "ls", "/littlefs"])
        XCTAssertEqual(sh.code, 0, sh.text)
        XCTAssertFalse(sh.text.isEmpty)
        do { let r = await m.agentRun(["sh", "definitely-not-a-command"]); XCTAssertNotEqual(r.code, 0, r.text) }

        let menu = await m.agentRun(["menu"])
        XCTAssertEqual(menu.code, 0, menu.text)
        XCTAssertTrue(menu.text.contains("0: "), menu.text)

        XCTAssertEqual(AppModel.agentResolve(AppModel.agentPath(["rf | spec"])), ["RF", "Spectrum"])
        XCTAssertEqual(AppModel.agentResolve(AppModel.agentPath(["WiFi › Evil Portal"])), ["WiFi", "Evil Portal"])
        XCTAssertNil(AppModel.agentResolve(["Nope"]))
        let tree = await m.agentRun(["tree", "rf"])
        XCTAssertTrue(tree.text.contains("Spectrum"), tree.text)
        XCTAssertFalse(tree.text.contains("Main Menu"))

        let run = await m.agentRun(["run", "rf|spectrum"])
        XCTAssertEqual(run.code, 0, run.text)
        XCTAssertTrue(run.text.contains("RF › Spectrum"))
        XCTAssertEqual(m.bruceRun, ["RF", "Spectrum"])
        do { let r = await m.agentRun(["stop"]); XCTAssertEqual(r.code, 0, r.text) }
        XCTAssertNil(m.bruceRun)
        do { let r = await m.agentRun(["nav", "down"]); XCTAssertEqual(r.code, 0, r.text) }
        do { let r = await m.agentRun(["nav", "sideways"]); XCTAssertEqual(r.code, 2, r.text) }
    }

    @MainActor
    func testWardriveStartStatusStop() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let start = await m.agentRun(["wardrive", "start", "both"])
        XCTAssertEqual(start.code, 0, start.text)
        XCTAssertTrue(m.wardrive.running)
        XCTAssertEqual(m.wardrive.mode, "WiFi+BLE")
        await waitUntil(8) { m.wardrive.networks.count >= 3 }
        let st = await m.agentRun(["wardrive", "status", "2"])
        XCTAssertTrue(st.text.contains("running"), st.text)
        XCTAssertTrue(st.text.contains("strongest:"), st.text)
        do { let r = await m.agentRun(["status"]); XCTAssertTrue(r.text.contains("wardrive: running ("), r.text) }
        let stop = await m.agentRun(["wardrive", "stop"])
        XCTAssertEqual(stop.code, 0, stop.text)
        XCTAssertFalse(m.wardrive.running)
        XCTAssertTrue(stop.text.contains("saved: /mnt/iPhone/wd/"), stop.text)
        do { let r = await m.agentRun(["gps"]); XCTAssertEqual(r.code, 0, r.text) }
    }

    @MainActor
    func testIRFilesAndCaptures() async {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        await waitUntil { m.files.contains { $0.name == "LG_TV.ir" } }
        let list = await m.agentRun(["ir", "list"])
        XCTAssertTrue(list.text.contains("LG_TV.ir"), list.text)
        let buttons = await m.agentRun(["ir", "buttons", "lg_tv"])
        XCTAssertEqual(buttons.code, 0, buttons.text)
        let first = buttons.text.split(separator: "\n").first.map(String.init) ?? ""
        XCTAssertFalse(first.isEmpty)
        let sent = await m.agentRun(["ir", "send", "LG_TV", first])
        XCTAssertEqual(sent.code, 0, sent.text)
        await waitUntil { m.activity.contains { $0.text.hasPrefix("IR ") } }
        do { let r = await m.agentRun(["ir", "send", "LG_TV", "no such button"]); XCTAssertEqual(r.code, 1, r.text) }
        do { let r = await m.agentRun(["ir", "send", "nothing", "power"]); XCTAssertEqual(r.code, 1, r.text) }

        let learned = await m.agentRun(["ir", "learn", "agent_remote"])
        XCTAssertEqual(learned.code, 0, learned.text)
        XCTAssertTrue(learned.text.contains("agent_remote"), learned.text)
        await waitUntil { m.files.contains { $0.kind == .ir && $0.name.hasPrefix("agent_remote") } }

        let files = await m.agentRun(["files", "ir"])
        XCTAssertTrue(files.text.contains("/mnt/iPhone/ir/"), files.text)
        do { let r = await m.agentRun(["files", "bogus"]); XCTAssertEqual(r.code, 2, r.text) }
    }

    @MainActor
    func testDeviceFilesScansAndToast() async throws {
        let (m, dir) = await makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ls = await m.agentRun(["fs", "ls", "/littlefs"])
        XCTAssertEqual(ls.code, 0, ls.text)

        let src = dir.appendingPathComponent("Agent").appendingPathComponent("note.txt")
        try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: src)
        let put = await m.agentRun(["fs", "put", "/mnt/iPhone/Agent/note.txt", "/littlefs/note.txt"])
        XCTAssertEqual(put.code, 0, put.text)
        do { let r = await m.agentRun(["fs", "put", "/etc/passwd", "/littlefs/x"]); XCTAssertEqual(r.code, 1, r.text) }
        let get = await m.agentRun(["fs", "get", "/littlefs/note.txt"])
        XCTAssertEqual(get.code, 0, get.text)
        XCTAssertEqual(try String(contentsOf: AgentWorkspace.downloads(in: dir).appendingPathComponent("note.txt"), encoding: .utf8), "hello")
        do { let r = await m.agentRun(["fs", "rm", "/littlefs/note.txt"]); XCTAssertEqual(r.code, 0, r.text) }

        let bt = await m.agentRun(["bt", "scan"])
        XCTAssertEqual(bt.code, 0, bt.text)
        XCTAssertTrue(bt.text.contains("devices:"), bt.text)

        do { let r = await m.agentRun(["toast", "hi", "there"]); XCTAssertEqual(r.code, 0, r.text) }
        XCTAssertEqual(m.toast?.text, "🤖 hi there")
        do { let r = await m.agentRun(["sys"]); XCTAssertEqual(r.code, 0, r.text) }
        do { let r = await m.agentRun(["led", "ff7a1a"]); XCTAssertEqual(r.code, 0, r.text) }
        do { let r = await m.agentRun(["tone", "440", "abc"]); XCTAssertEqual(r.code, 2, r.text) }
    }
}

final class AgentDaemonFilesTests: XCTestCase {
    func testRequestsStatusAndLoginCode() throws {
        let docs = FileManager.default.temporaryDirectory.appendingPathComponent("agentd-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: docs) }
        XCTAssertNil(AgentWorkspace.readStatus(in: docs))

        try AgentWorkspace.request(run: true, in: docs, id: "a1")
        XCTAssertEqual(try String(contentsOf: AgentWorkspace.daemonFile("want", in: docs), encoding: .utf8), "run a1\n")
        try AgentWorkspace.request(run: false, in: docs, id: "a2")
        XCTAssertEqual(try String(contentsOf: AgentWorkspace.daemonFile("want", in: docs), encoding: .utf8), "stop a2\n")

        try AgentWorkspace.submitLoginCode("  abc#def \n", in: docs)
        XCTAssertEqual(try String(contentsOf: AgentWorkspace.daemonFile("login-code", in: docs), encoding: .utf8), "abc#def\n")
        try AgentWorkspace.submitLoginCode("   ", in: docs) // blank: ignored, the old code stays
        XCTAssertEqual(try String(contentsOf: AgentWorkspace.daemonFile("login-code", in: docs), encoding: .utf8), "abc#def\n")

        // What embedlink-agentd writes (jq output, pretty-printed).
        let json = """
        {
          "state": "running",
          "url": "https://claude.ai/code/session_abc123",
          "message": "",
          "time": 1796945635
        }
        """
        try Data(json.utf8).write(to: AgentWorkspace.daemonFile("state.json", in: docs))
        let st = try XCTUnwrap(AgentWorkspace.readStatus(in: docs))
        XCTAssertEqual(st.state, .running)
        XCTAssertEqual(st.link?.absoluteString, "https://claude.ai/code/session_abc123")

        try Data(#"{"state":"running","url":" ","message":"","time":1}"#.utf8).write(to: AgentWorkspace.daemonFile("state.json", in: docs))
        XCTAssertNil(AgentWorkspace.readStatus(in: docs)?.link)
        try Data(#"{"state":"weird"}"#.utf8).write(to: AgentWorkspace.daemonFile("state.json", in: docs))
        XCTAssertEqual(AgentWorkspace.readStatus(in: docs)?.state, .error)

        AgentWorkspace.resetDaemonFiles(in: docs)
        XCTAssertNil(AgentWorkspace.readStatus(in: docs))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AgentWorkspace.daemonFile("want", in: docs).path))
    }

    @MainActor
    func testAgentAwakeKeepsAudioAlive() {
        let services = NullServices()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("el-awake-\(UUID().uuidString)")
        let m = AppModel(services: services, storeRoot: dir, defaults: UserDefaults(suiteName: "el-awake-\(UUID().uuidString)")!)
        XCTAssertFalse(services.keepAlive) // not connecting, agent asleep
        m.setAgentAwake(true)
        XCTAssertTrue(m.agentAwake)
        XCTAssertTrue(services.keepAlive)
        m.setAgentAwake(false)
        XCTAssertFalse(services.keepAlive)
    }
}
