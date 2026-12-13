import Foundation

/// The computer's system for the Phone Keyboard. All three type the English (US) layout; the system only picks
/// the special key and the shortcut chips.
public enum KeyboardOS: String, CaseIterable, Sendable {
    case windows = "win", mac, linux

    public var name: String {
        switch self {
        case .windows: return "Windows"
        case .mac: return "macOS"
        case .linux: return "Linux"
        }
    }
    /// Name of the special key as sent to the device (`win`, `cmd`, `super` all press GUI).
    public var superKey: String {
        switch self {
        case .windows: return "win"
        case .mac: return "cmd"
        case .linux: return "super"
        }
    }
    public var next: KeyboardOS {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
    /// Shortcut chips: (keys, what it does).
    public var shortcuts: [([String], String)] {
        switch self {
        case .windows:
            return [(["win"], "Start menu"), (["win", "r"], "Run"), (["win", "d"], "Desktop"), (["win", "l"], "Lock"),
                    (["win", "e"], "Files"), (["ctrl", "alt", "del"], "Security"), (["ctrl", "shift", "esc"], "Task Manager"),
                    (["alt", "tab"], "Switch"), (["alt", "f4"], "Close"), (["ctrl", "c"], "Copy"), (["ctrl", "v"], "Paste")]
        case .mac:
            return [(["cmd", "space"], "Spotlight"), (["cmd", "tab"], "Switch"), (["cmd", "q"], "Quit"), (["ctrl", "cmd", "q"], "Lock"),
                    (["shift", "cmd", "3"], "Screenshot"), (["option", "cmd", "esc"], "Force quit"), (["cmd", "w"], "Close"),
                    (["cmd", "c"], "Copy"), (["cmd", "v"], "Paste")]
        case .linux:
            return [(["super"], "Activities"), (["ctrl", "alt", "t"], "Terminal"), (["alt", "f2"], "Run"), (["super", "l"], "Lock"),
                    (["alt", "tab"], "Switch"), (["ctrl", "alt", "f3"], "TTY"), (["prtsc"], "Screenshot"),
                    (["ctrl", "shift", "c"], "Copy"), (["ctrl", "shift", "v"], "Paste")]
        }
    }
}

/// v0.11: Phone Keyboard (USB HID on the device), payloads, Scroll Wheel, Screen tab, look and lock.
extension AppModel {

    // MARK: keyboard and mouse

    /// Opens Phone Keyboard on the T-Embed (it turns the USB port into a keyboard + mouse for the computer).
    public func openPhoneKeyboard() {
        guard let link = requireLink() else { return }
        Task {
            _ = try? await link.shell("menurun iPhone|Phone Keyboard", timeout: 8) { _ in }
            link.send(Message("hid", ["os": .string(kbdOS.rawValue)]))
        }
    }

    public func setKeyboardOS(_ os: KeyboardOS) {
        kbdOS = os
        link?.send(Message("hid", ["os": .string(os.rawValue)]))
    }

    /// Types text on the computer (English (US) layout).
    public func kbdType(_ text: String) {
        guard !text.isEmpty else { return }
        link?.send(Message("hid", ["s": .string(text)]))
        kbdTyped = String((kbdTyped + text).suffix(80))
    }

    /// Presses keys together (`["ctrl","alt","del"]`) or one special key (`["enter"]`).
    public func kbdCombo(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        link?.send(Message("hid", ["k": .array(keys.map { .string($0) })]))
        if keys == ["bksp"] { if !kbdTyped.isEmpty { kbdTyped.removeLast() } } else if keys == ["enter"] { kbdTyped += "⏎" } else {
            kbdTyped = String((kbdTyped + "[" + keys.joined(separator: "+") + "]").suffix(80))
        }
    }

    /// Trackpad drag. Moves are batched to ~40 messages a second.
    public func mouseMove(dx: Double, dy: Double) {
        mouseAcc.dx += dx
        mouseAcc.dy += dy
        flushMouse()
    }

    public func mouseScroll(_ lines: Double) {
        mouseAcc.w += lines
        flushMouse()
    }

    func flushMouse(force: Bool = false) {
        guard force || Date().timeIntervalSince(mouseFlushAt) > 0.025 else { return }
        let dx = Int(mouseAcc.dx.rounded(.towardZero)), dy = Int(mouseAcc.dy.rounded(.towardZero)), w = Int(mouseAcc.w.rounded(.towardZero))
        guard dx != 0 || dy != 0 || w != 0 else { return }
        mouseAcc.dx -= Double(dx)
        mouseAcc.dy -= Double(dy)
        mouseAcc.w -= Double(w)
        mouseFlushAt = Date()
        var f: [String: JSONValue] = ["m": .array([.int(dx), .int(dy)])]
        if w != 0 { f["w"] = .int(w) }
        link?.send(Message("hid", f))
    }

    /// `l`, `r`, `m`, or `ll` for a double click.
    public func mouseClick(_ button: String = "l") {
        flushMouse(force: true)
        link?.send(Message("hid", ["c": .string(button)]))
    }

    // MARK: payloads (Ducky scripts, run by Bruce's own BadUSB runner)

    var payloadDir: URL { store.root.appendingPathComponent("payloads", isDirectory: true) }

    public func refreshPayloads() {
        try? FileManager.default.createDirectory(at: payloadDir, withIntermediateDirectories: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: payloadDir.path)) ?? []
        payloads = names.filter { !$0.hasPrefix(".") }.sorted()
    }

    public func importPayload(name: String, data: Data) {
        try? FileManager.default.createDirectory(at: payloadDir, withIntermediateDirectories: true)
        let clean = name.replacingOccurrences(of: "/", with: "_")
        try? data.write(to: payloadDir.appendingPathComponent(clean))
        refreshPayloads()
        showToast("Imported \(clean)")
    }

    public func deletePayload(_ name: String) {
        try? FileManager.default.removeItem(at: payloadDir.appendingPathComponent(name))
        refreshPayloads()
    }

    public func payloadText(_ name: String) -> String {
        (try? String(contentsOf: payloadDir.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    /// Uploads the script to `/payloads/<name>` and runs it on the computer the T-Embed is plugged into.
    public func runPayload(_ name: String) {
        guard let link = requireLink() else { return }
        guard let data = try? Data(contentsOf: payloadDir.appendingPathComponent(name)) else { return }
        let path = "/payloads/" + name
        payloadRunning = name
        Task {
            defer { self.payloadRunning = nil }
            do {
                try await link.putFile(path: path, data: data)
                do {
                    try await link.request(Message("hid.run", id: link.makeID(), ["path": .string(path)]), timeout: 600)
                } catch LinkError.remote(let code, _) where code == "hid_off" {
                    // Phone Keyboard isn't open on the T-Embed: open it, then try once more.
                    _ = try? await link.shell("menurun iPhone|Phone Keyboard", timeout: 8) { _ in }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    try await link.request(Message("hid.run", id: link.makeID(), ["path": .string(path)]), timeout: 600)
                }
                showToast("Finished \(name)")
            } catch LinkError.remote(let code, _) where code == "hid_off" {
                showToast("Open Phone Keyboard first")
            } catch {
                showToast("⚠️ \(name): \(error)")
            }
        }
    }

    public func stopPayload() { link?.send(Message("hid.stop")) }

    // MARK: Scroll Wheel

    /// `auto`, `cable` or `ble`, then opens Scroll Wheel on the T-Embed.
    public func openScrollWheel(via: String) {
        guard let link = requireLink() else { return }
        sendCfg("wheel.via", .string(via))
        Task { _ = try? await link.shell("menurun iPhone|Scroll Wheel", timeout: 8) { _ in } }
    }

    // MARK: Screen tab

    public var screenOnCable: Bool { linkMedium == .usb }

    /// Shows the device screen. Over the cable with v0.13.3 firmware the device pushes every change (`scr.sub`,
    /// renewed every 2 s; frames arrive as `scr.f`). Otherwise it polls `scr` with the last CRC (unchanged → tiny
    /// reply) and fetches the base64 log in slices. Decoding and drawing run off the main thread.
    public func startScreen() {
        guard tasks["screen"] == nil else { return }
        tasks["screen"] = Task { @MainActor [weak self] in
            var crc = 0
            while !Task.isCancelled {
                guard let self else { return }
                guard self.isConnected, let link = self.link else {
                    self.screenPush = false
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                do {
                    // v0.13.4: change-only frames, on the cable and over Bluetooth
                    if self.deviceInfo?.has("scrdelta") == true {
                        let reset = self.screenNeedsKey
                        self.screenNeedsKey = false
                        _ = try await link.request(Message("scr.sub", id: link.makeID(), [
                            "on": .bool(true), "delta": .bool(true), "reset": .bool(reset),
                            "ms": .int(self.screenOnCable ? 40 : 90),
                        ]), timeout: 4, quiet: true)
                        self.screenPush = true
                        self.screenError = nil
                        // renew every 2 s, sooner when a keyframe is needed
                        for _ in 0..<20 where !self.screenNeedsKey && !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: 100_000_000)
                        }
                        continue
                    }
                    if self.screenOnCable, self.deviceInfo?.has("scrpush") == true {
                        _ = try await link.request(Message("scr.sub", id: link.makeID(), ["on": .bool(true), "ms": .int(50)]),
                                                   timeout: 4, quiet: true)
                        self.screenPush = true
                        self.screenError = nil
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        continue
                    }
                    self.screenPush = false
                    let first = try await link.request(Message("scr", id: link.makeID(), ["off": .int(0), "crc": .int(crc)]),
                                                       timeout: 4, quiet: true)
                    if first.bool("same") != true {
                        var b64 = first.string("b") ?? ""
                        let total = first.int("n") ?? b64.count
                        while b64.count < total, !Task.isCancelled {
                            let r = try await link.request(Message("scr", id: link.makeID(), ["off": .int(b64.count)]),
                                                           timeout: 4, quiet: true)
                            guard let part = r.string("b"), !part.isEmpty else { break }
                            b64 += part
                        }
                        crc = first.int("crc") ?? 0
                        self.showScreen(base64: b64, width: first.int("w") ?? 320, height: first.int("h") ?? 170)
                    }
                    self.screenError = nil
                } catch LinkError.remote(let code, _) where code == "unknown_type" {
                    self.screenError = "Update the T-Embed firmware to see its screen"
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                } catch {
                    self.screenError = "\(error)"
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                try? await Task.sleep(nanoseconds: self.screenOnCable ? 120_000_000 : 350_000_000)
            }
        }
    }

    /// Screen panels call this on appear/disappear; the screen runs while at least one is visible (a pushed page
    /// can appear before the page under it disappears).
    public func watchScreen(_ on: Bool) {
        screenWatchers = max(0, screenWatchers + (on ? 1 : -1))
        if screenWatchers > 0 { startScreen() } else { stopScreen() }
    }

    public func stopScreen() {
        cancelTask("screen")
        screenNeedsKey = true
        screenDelta.reset()
        guard screenPush, isConnected, let link else { screenPush = false; return }
        screenPush = false
        Task { _ = try? await link.request(Message("scr.sub", id: link.makeID(), ["on": .bool(false)]), timeout: 3, quiet: true) }
    }

    func handleScreenPush(_ m: Message) {
        guard let b64 = m.string("b") else { return }
        showScreen(base64: b64, width: m.int("w") ?? 320, height: m.int("h") ?? 170)
    }

    /// `scr.d`: applied here in arrival order (cheap), drawn off the main thread.
    func handleScreenDelta(_ m: Message) {
        guard tasks["screen"] != nil, let b64 = m.string("b"), let ops = Data(base64Encoded: b64) else { return }
        guard let log = screenDelta.apply([UInt8](ops), key: m.int("k") == 1) else {
            screenDelta.reset()
            screenNeedsKey = true  // the screen task re-subscribes with reset at once
            return
        }
        showScreen(log: log, width: m.int("w") ?? 320, height: m.int("h") ?? 170)
    }

    /// Decodes + draws off the main thread; a newer frame always wins over a slower older one.
    func showScreen(base64: String, width: Int, height: Int) {
        guard let data = Data(base64Encoded: base64) else { return }
        showScreen(log: [UInt8](data), width: width, height: height)
    }

    func showScreen(log: [UInt8], width: Int, height: Int) {
        screenSeq += 1
        let seq = screenSeq
        Task.detached(priority: .userInitiated) { [weak self] in
            let frame = ScreenMirror.render(log: log, width: width, height: height)
            let lines = ScreenMirror.textLines(log: log)
            await MainActor.run { [weak self] in
                guard let self, seq > self.screenShown else { return }
                self.screenShown = seq
                self.screenFrame = frame
                if self.featureLines != lines { self.featureLines = lines }
                self.screenFrames += 1
                let dt = Date().timeIntervalSince(self.screenSince)
                if dt > 2 {
                    self.screenFPS = Double(self.screenFrames) / dt
                    self.screenFrames = 0
                    self.screenSince = Date()
                }
            }
        }
    }

    /// One knob press on the device: next, prev, sel, esc.
    public func screenPress(_ key: String) {
        guard let link = requireLink() else { return }
        Task { _ = try? await link.shell("menunav \(key)", timeout: 4) { _ in } }
    }

    // MARK: look and lock

    public func setDeviceLook(pixel: Bool) { sendCfg("look", .string(pixel ? "pixel" : "stock")) }
    public func setLockCode(_ code: String) { sendCfg("lock.code", .string(code)) }
    public func turnLockOff() { sendCfg("lock.on", .bool(false)) }
    public func unlockDevice() { sendCfg("lock.open", .bool(true)) }
}
