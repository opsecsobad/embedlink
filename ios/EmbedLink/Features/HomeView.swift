import SwiftUI
import EmbedLinkCore

enum HomeRoute: Hashable {
    case settings, findPhone, subGhz, nfc, viz, knob, call, system, files, evilPortal
    case bruce(String), appStore
    case keyboard, payloads, wheel, lockLook
}

/// Home tab (emulator `pgHome`).
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReboot = false

    var body: some View {
        Page(title: "EmbedLink") {
            deviceCard
            if model.portalOn { portalBanner }
            Rows {
                listRow(.keyboard, "Keyboard and mouse", "Control a computer", "#5ac8fa", "keyboard")
                RowDivider()
                listRow(.wheel, "Scroll wheel", "Scroll TikTok with the knob", "#74f0b8", "dial.medium")
                RowDivider()
                listRow(.findPhone, "Find Phone", "Alarm and leash", "#ff8aa8", "iphone.radiowaves.left.and.right")
                RowDivider()
                listRow(.subGhz, "Sub-GHz", "Record and replay", "#ffd60a", "wave.3.right")
                RowDivider()
                listRow(.nfc, "NFC", "Read and write tags", "#74f0b8", "wave.3.forward.circle")
                RowDivider()
                listRow(.viz, "Visualizer", "LED ring and strips", "#bf5af2", "waveform")
                RowDivider()
                listRow(.knob, "Knob", "Volume and shutter", "#5ac8fa", "dial.low")
                RowDivider()
                listRow(.call, "Fake Call", "Escape button", "#74f0b8", "phone.fill")
                RowDivider()
                listRow(.evilPortal, "Evil Portal", "Capture creds", "#ff8aa8", "wifi.router")
            }
            SectionHeader("T-Embed, Bruce")
            Rows {
                NavigationLink(value: HomeRoute.appStore) {
                    PixListRowLabel(title: "App Store", subtitle: "Bruce apps for the T-Embed", symbol: "bag.fill", color: .elBlue)
                }
                .buttonStyle(.plain)
                ForEach(BruceApp.catalog) { app in
                    RowDivider()
                    NavigationLink(value: HomeRoute.bruce(app.name)) {
                        PixListRowLabel(title: app.title, subtitle: app.subtitle, symbol: app.symbol, color: Color(hex: app.colorHex))
                    }
                    .buttonStyle(.plain)
                }
            }
            Footnote("Bruce's own apps run on the T-Embed. Here you get their live menus and a remote knob.")
            Rows {
                NavigationLink(value: HomeRoute.system) {
                    HStack(spacing: 12) {
                        IconSquare(symbol: "gauge.with.dots.needle.67percent", color: Color(hex: "#5ac8fa"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("System Monitor")
                            Text(systemSubtitle).font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.elMute).font(Pix.font(14, .bold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                RowDivider()
                NavigationLink(value: HomeRoute.files) {
                    HStack(spacing: 12) {
                        IconSquare(symbol: "folder.fill", color: Color(hex: "#ffb300"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Device Files")
                            Text("Browse · view · edit · download · upload").font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.elMute).font(Pix.font(14, .bold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                RowDivider()
                listRow(.lockLook, "Lock and look", "Safe code and the T-Embed's look", "#ff7a1a", "lock.fill")
                RowDivider()
                NavigationLink(value: HomeRoute.settings) {
                    HStack(spacing: 12) {
                        IconSquare(symbol: "gearshape.fill", color: Color(hex: "#636366"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Storage & Settings")
                            Text("Default save: \(model.storageDefault.defaultLabel)").font(Pix.font(14)).foregroundStyle(Color.elMute)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.elMute).font(Pix.font(14, .bold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            versionFooter
        }
        .confirmationDialog("Reboot the T-Embed?", isPresented: $confirmReboot, titleVisibility: .visible) {
            Button("Reboot now", role: .destructive) { model.rebootDevice() }
        } message: {
            Text("Whatever it's doing stops. It reconnects by itself in a few seconds.")
        }
        .navigationDestination(for: HomeRoute.self) { r in
            switch r {
            case .settings: SettingsView()
            case .findPhone: FindPhoneView()
            case .subGhz: SubGhzView()
            case .nfc: NFCView()
            case .viz: VisualizerView()
            case .knob: KnobView()
            case .call: FakeCallView()
            case .system: SystemMonitorView()
            case .files: DeviceFilesView()
            case .evilPortal: EvilPortalView()
            case .bruce(let name): BruceAppView(app: BruceApp.catalog.first { $0.name == name })
            case .appStore: BruceAppView(app: nil, appStore: true)
            case .keyboard: KeyboardMouseView()
            case .payloads: PayloadsView()
            case .wheel: ScrollWheelView()
            case .lockLook: LockLookView()
            }
        }
    }

    private var systemSubtitle: String {
        guard let s = model.sysSnapshot, model.isConnected else { return "RAM, CPU, storage, tasks · live" }
        var p = ["RAM \(SysFormat.bytes(s.internalFree)) free"]
        if let c = s.cpuLoad { p.append("CPU \(SysFormat.percent(c))") }
        return p.joined(separator: " · ")
    }

    private var statusText: String {
        switch model.linkStatus {
        case .connected:
            var parts = [model.linkMedium == .usb ? "Connected · USB cable" : "Connected"]
            if let r = model.linkRSSI { parts.append("\(r) dBm") }
            if let b = model.battery { parts.append("🔋 \(b)%") }
            return parts.joined(separator: " · ")
        case .disconnected: return "Disconnected"
        case .unavailable(let why): return why
        case .scanning: return "Searching…"
        case .connecting: return "Connecting…"
        case .handshaking: return "Pairing…"
        }
    }

    private var statusColor: Color {
        switch model.linkStatus {
        case .connected: return .elGreen
        case .scanning, .connecting, .handshaking: return .elYellow
        default: return .elRed
        }
    }

    private var deviceCard: some View {
        VStack(spacing: 0) {
        HStack(spacing: 12) {
            PixelFrame(step: 3)
                .fill(LinearGradient(colors: [Color(hex: "#3a3a3c"), Color(hex: "#1c1c1e")], startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 52)
                .overlay(Circle().stroke(Color.elAccent, lineWidth: 3).frame(width: 26, height: 26))
            VStack(alignment: .leading, spacing: 3) {
                Text("T-Embed CC1101 Plus").font(Pix.font(17, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(1).minimumScaleFactor(0.7)
                }
                if model.useSimulator {
                    Text("Simulated device").font(Pix.font(11)).foregroundStyle(Color.elAccent)
                }
            }
            Spacer(minLength: 4)
            PillButton(title: model.isConnected || model.linkStatus != .disconnected ? "Disconnect" : "Connect",
                       accent: model.linkStatus == .disconnected) {
                model.toggleConnection()
            }
            .layoutPriority(1)
        }
        .padding(14)
        if model.isConnected {
            Rectangle().fill(Color.elCard2).frame(height: 0.5).padding(.leading, 14)
            HStack(spacing: 12) {
                Image(systemName: model.screenOff ? "moon.fill" : "moon")
                    .foregroundStyle(model.screenOff ? Color.elPurple : Color.elMute)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dim mode")
                    Text(model.screenOff ? "T-Embed screen off · still working" : "Turn the T-Embed screen off, keep using it")
                        .font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.screenOff }, set: { model.setScreenOff($0) })).labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Rectangle().fill(Color.elCard2).frame(height: 0.5).padding(.leading, 14)
            HStack(spacing: 12) {
                Image(systemName: "power").foregroundStyle(Color.elRed).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Killswitch")
                    Text("Frozen? Reboot the T-Embed from here").font(Pix.font(14)).foregroundStyle(Color.elMute)
                }
                Spacer()
                PillButton(title: "Reboot") { confirmReboot = true }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        }
        .background(Color.elCard, in: PixelFrame(step: 3))
    }

    // Shown whenever Evil Portal is running, so it's always reachable and stoppable even after you
    // navigate away from the Evil Portal screen (the link stays up, restricted to STOP).
    private var portalBanner: some View {
        HStack(spacing: 12) {
            IconSquare(symbol: "wifi.router", color: .elRed)
            VStack(alignment: .leading, spacing: 2) {
                Text("Evil Portal running")
                Text(portalBannerSubtitle)
                    .font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(2)
            }
            Spacer()
            if model.portalReleased {
                // Link dropped to free RAM for the AP — the phone can't send Stop; it reconnects when the
                // portal is stopped on the T-Embed.
                Text("Stop on device").font(Pix.font(14, .semibold)).foregroundStyle(Color.elMute)
            } else {
                NavigationLink(value: HomeRoute.evilPortal) {
                    Text("Open").font(Pix.font(14, .semibold)).foregroundStyle(Color.elAccent)
                }
                PillButton(title: "Stop", accent: true) { model.stopEvilPortal() }
            }
        }
        .padding(14)
        .background(Color.elRed.opacity(0.12), in: PixelFrame(step: 3))
        .overlay(PixelFrame(step: 3).stroke(Color.elRed.opacity(0.3), lineWidth: 1))
    }

    private var portalBannerSubtitle: String {
        if model.portalReleased {
            return "\(model.portalSSID) · BLE released for RAM — stop it on the T-Embed; the app reconnects when it stops"
        }
        return "\(model.portalSSID)\(model.portalCreds.isEmpty ? "" : " · \(model.portalCreds.count) captured")"
    }

    private var versionFooter: some View {
        VStack(spacing: 2) {
            Text("EmbedLink \(EmbedLinkProtocol.appVersion)")
                .font(Pix.font(14, .medium)).foregroundStyle(Color.elMute)
            if let fw = model.deviceInfo?.firmware, !fw.isEmpty, model.isConnected {
                Text(fw).font(Pix.font(11)).foregroundStyle(Color.elMute.opacity(0.7))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    private func listRow(_ route: HomeRoute, _ title: String, _ sub: String, _ hex: String, _ symbol: String) -> some View {
        NavigationLink(value: route) {
            PixListRowLabel(title: title, subtitle: sub, symbol: symbol, color: Color(hex: hex))
        }
        .buttonStyle(.plain)
    }
}
