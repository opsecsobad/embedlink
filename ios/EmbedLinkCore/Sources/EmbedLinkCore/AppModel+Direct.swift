import Foundation

// "Maximize direct commands": run Bruce operations headlessly through its own CLI over the `sh` bridge,
// exactly like IR's ir.tx — no on-device menu navigation. Bruce's serial interpreter already exposes
// rf / subghz / rfid / nfc / led / tone / play / wifi / scan / sniffer, and the firmware runs them from
// any screen. This layer gives the app a console + running state + STOP around those commands.
extension AppModel {
    /// Fire a Bruce CLI line directly (headless). Output streams into `directConsole`; `directRunning`
    /// is true while it runs so the UI can show a STOP. Returns the exit text.
    @discardableResult
    public func runDirect(_ line: String, title: String, timeout: TimeInterval = 20) async -> String {
        guard let link = requireLink() else { return "" }
        directTitle = title
        directConsole = ["$ \(line)"]
        directRunning = true
        bruceRun = nil
        defer { directRunning = false }
        var out = ""
        do {
            _ = try await link.shell(line, timeout: timeout) { chunk in
                out += chunk
                for l in chunk.split(separator: "\n", omittingEmptySubsequences: false) where !l.isEmpty {
                    self.directConsole.append(String(l))
                }
            }
        } catch {
            directConsole.append("⚠️ \(error)")
        }
        logActivity("T-Embed · \(title)")
        return out
    }

    /// Stop a running direct command (Bruce `stop` = keep pressing Back until a menu is live again).
    public func stopDirect() {
        Task { await self.stopFeature() }
    }

    public func clearDirectConsole() { directConsole = []; directTitle = "" }

    // MARK: - Convenience builders for the common direct operations

    /// Sub-GHz / RF: scan a band for activity (rf scan, MHz → Hz).
    public func rfScan(fromMHz: Double, toMHz: Double) {
        Task { await runDirect("rf scan \(Int(fromMHz * 1_000_000)) \(Int(toMHz * 1_000_000))", title: "RF scan \(fromMHz)–\(toMHz) MHz", timeout: 14) }
    }

    /// Sub-GHz / RF: listen and capture a signal (rf rx [freq] [raw]).
    public func rfRead(freqMHz: Double, raw: Bool) {
        let hz = Int(freqMHz * 1_000_000)
        Task { await runDirect("rf rx \(hz)\(raw ? " -raw" : "")", title: "RF read \(freqMHz) MHz", timeout: 30) }
    }

    /// Replay a saved .sub file by path (rf tx_from_file).
    public func rfReplayFile(_ path: String) {
        Task { await runDirect("rf tx_from_file \(path)", title: "RF replay \((path as NSString).lastPathComponent)") }
    }

    /// RFID / NFC: read a tag (rfid read [timeout ms]).
    public func rfidRead(timeoutMs: Int = 5000) {
        Task { await runDirect("rfid read \(timeoutMs)", title: "RFID read", timeout: Double(timeoutMs) / 1000 + 4) }
    }

    public func rfidClone(timeoutMs: Int = 5000) {
        Task { await runDirect("rfid clone \(timeoutMs)", title: "RFID clone", timeout: Double(timeoutMs) / 1000 + 4) }
    }

    public func rfidErase() { Task { await runDirect("rfid erase", title: "RFID erase") } }

    public func rfidLoadFile(_ path: String) {
        Task { await runDirect("rfid loadfile \(path)", title: "RFID write \((path as NSString).lastPathComponent)") }
    }

    /// LED ring: solid colour (hex like RRGGBB), effect, or off — all via `led`.
    public func ledHex(_ hex: String) { Task { await runDirect("led hex \(hex.replacingOccurrences(of: "#", with: ""))", title: "LED \(hex)", timeout: 6) } }
    public func ledEffect(_ name: String) { Task { await runDirect("led effect \(name)", title: "LED \(name)", timeout: 6) } }
    public func ledOff() { Task { await runDirect("led off", title: "LED off", timeout: 6) } }

    /// Speaker: a tone (Hz, ms) or TTS.
    public func tone(hz: Int, ms: Int) { Task { await runDirect("tone \(hz) \(ms)", title: "Tone \(hz) Hz", timeout: 6) } }
    public func say(_ text: String) { Task { await runDirect("tts \(text)", title: "Say", timeout: 10) } }

    /// Wi-Fi: scan nearby access points and list them (firmware `wifi.scan`; Bruce's `wifi` CLI only
    /// connects, it does not scan). Results land in `wifiScanResults`.
    public func wifiScan() {
        guard let link = requireLink() else { return }
        guard deviceInfo?.has("wifiscan") == true else {
            showToast("⚠️ This firmware can't scan Wi-Fi headlessly — update the T-Embed firmware")
            return
        }
        wifiScanning = true
        Task {
            defer { wifiScanning = false }
            do {
                let reply = try await link.request(Outgoing.wifiScan(id: link.makeID()), timeout: 12)
                let aps = (reply["aps"]?.arrayValue ?? []).enumerated().compactMap { i, v -> ScannedAP? in
                    guard let bssid = v["bssid"]?.stringValue else { return nil }
                    let enc = v["enc"]?.stringValue ?? "WPA2"
                    return ScannedAP(index: i, ssid: v["ssid"]?.stringValue ?? "", rssi: v["rssi"]?.intValue,
                                     security: enc, channel: v["ch"]?.intValue, locked: enc.uppercased() != "OPEN")
                }
                wifiScanResults = aps.sorted { ($0.rssi ?? -100) > ($1.rssi ?? -100) }
                logActivity("Wi-Fi scan: \(aps.count) networks")
                if aps.isEmpty { showToast("No Wi-Fi networks found") }
            } catch {
                showToast("⚠️ Wi-Fi scan failed: \(error)")
            }
        }
    }
    /// Passive 802.11 sniffer (runs until STOP).
    public func wifiSniffer() { Task { await runDirect("sniffer", title: "Wi-Fi sniffer", timeout: 3600) } }
}
