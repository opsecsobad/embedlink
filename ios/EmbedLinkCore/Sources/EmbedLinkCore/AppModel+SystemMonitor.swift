import Foundation

/// System monitor (task manager): polls the device while the monitor screen is open.
extension AppModel {
    public static let sysHistoryLength = 120

    /// Call when the monitor appears. Polls every second (every 3 s on firmware without `sys`).
    public func startSystemMonitor() {
        guard tasks["sysmon"] == nil else { return }
        tasks["sysmon"] = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollSystem()
                let every = self.sysLegacy ? 3.0 : 1.0
                try? await Task.sleep(nanoseconds: UInt64(every * self.timeScale * 1_000_000_000))
            }
        }
    }

    /// Call when the monitor disappears.
    public func stopSystemMonitor() { cancelTask("sysmon") }

    public var systemMonitorRunning: Bool { tasks["sysmon"] != nil }

    func pollSystem() async {
        guard isConnected, let link else {
            sysError = "T-Embed not connected"
            return
        }
        if !sysLegacy {
            do {
                applySystem(try await link.systemInfo(tasks: true))
                return
            } catch LinkError.remote(let code, _) where code == "unknown_type" {
                sysLegacy = true  // firmware before the dev build: fall through to meminfo
            } catch {
                sysError = "\(error)"
                return
            }
        }
        var text = ""
        do {
            _ = try await link.shell("meminfo", timeout: 4) { text += $0 }
        } catch {
            sysError = "\(error)"
            return
        }
        applySystem(.legacy(meminfo: text, info: deviceInfo, battery: battery, screen: deviceScreen, heap: deviceHeap))
    }

    func applySystem(_ s: SystemSnapshot) {
        sysError = nil
        sysSnapshot = s
        if let b = s.battery { battery = b }
        sysHistory.append(SystemSample(s))
        if sysHistory.count > Self.sysHistoryLength { sysHistory.removeFirst(sysHistory.count - Self.sysHistoryLength) }
    }
}
