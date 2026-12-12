import SwiftUI
import EmbedLinkCore

enum HomeRoute: Hashable {
    case settings, findPhone, subGhz, nfc, viz, knob, call, system, files, evilPortal
    case bruce(String), appStore
}

/// Home tab (emulator `pgHome`).
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReboot = false

    var body: some View {
        Page(title: "EmbedLink") {
            deviceCard
            if model.portalOn { portalBanner }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tile(.findPhone, "Find Phone", "Alarm · leash", "#ff453a", "iphone.radiowaves.left.and.right")
                tile(.subGhz, "Sub-GHz", "Record · replay", "#d4a900", "wave.3.right")
                tile(.nfc, "NFC", "Read · write tags", "#28b14c", "wave.3.forward.circle")
                tile(.viz, "Visualizer", "LED ring + strips", "#a845d8", "waveform")
                tile(.knob, "Knob", "Volume · shutter", "#0a84ff", "dial.medium")
                tile(.call, "Fake Call", "Escape button", "#2fa84f", "phone.fill")
                tile(.evilPortal, "Evil Portal", "Capture creds", "#ff453a", "wifi.router")
            }
            SectionHeader("T-Embed · Bruce")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                NavigationLink(value: HomeRoute.appStore) {
                    BruceTile(title: "App Store", subtitle: "Bruce apps for the T-Embed", symbol: "bag.fill", color: .elBlue)
                }
                .buttonStyle(.plain)
                ForEach(BruceApp.catalog) { app in
                    NavigationLink(value: HomeRoute.bruce(app.name)) {
                        BruceTile(title: app.title, subtitle: app.subtitle, symbol: app.symbol, color: Color(hex: app.colorHex))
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
                            Text(systemSubtitle).font(.footnote).foregroundStyle(Color.elMute).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.elMute).font(.footnote.weight(.bold))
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
                            Text("Browse · view · edit · download · upload").font(.footnote).foregroundStyle(Color.elMute).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.elMute).font(.footnote.weight(.bold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                RowDivider()
                NavigationLink(value: HomeRoute.settings) {
                    HStack(spacing: 12) {
                        IconSquare(symbol: "gearshape.fill", color: Color(hex: "#636366"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Storage & Settings")
                            Text("Default save: \(model.storageDefault.defaultLabel)").font(.footnote).foregroundStyle(Color.elMute)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.elMute).font(.footnote.weight(.bold))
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
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "#3a3a3c"), Color(hex: "#1c1c1e")], startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 52)
                .overlay(Circle().stroke(Color.elAccent, lineWidth: 3).frame(width: 26, height: 26))
            VStack(alignment: .leading, spacing: 3) {
                Text("T-Embed CC1101 Plus").font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(.footnote).foregroundStyle(Color.elMute).lineLimit(1).minimumScaleFactor(0.7)
                }
                if model.useSimulator {
                    Text("Simulated device").font(.caption2).foregroundStyle(Color.elAccent)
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
                        .font(.footnote).foregroundStyle(Color.elMute).lineLimit(1).minimumScaleFactor(0.8)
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
                    Text("Frozen? Reboot the T-Embed from here").font(.footnote).foregroundStyle(Color.elMute)
                }
                Spacer()
                PillButton(title: "Reboot") { confirmReboot = true }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        }
        .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // Shown whenever Evil Portal is running, so it's always reachable and stoppable even after you
    // navigate away from the Evil Portal screen (the link stays up, restricted to STOP).
    private var portalBanner: some View {
        HStack(spacing: 12) {
            IconSquare(symbol: "wifi.router", color: .elRed)
            VStack(alignment: .leading, spacing: 2) {
                Text("Evil Portal running")
                Text(portalBannerSubtitle)
                    .font(.footnote).foregroundStyle(Color.elMute).lineLimit(2)
            }
            Spacer()
            if model.portalReleased {
                // Link dropped to free RAM for the AP — the phone can't send Stop; it reconnects when the
                // portal is stopped on the T-Embed.
                Text("Stop on device").font(.footnote.weight(.semibold)).foregroundStyle(Color.elMute)
            } else {
                NavigationLink(value: HomeRoute.evilPortal) {
                    Text("Open").font(.footnote.weight(.semibold)).foregroundStyle(Color.elAccent)
                }
                PillButton(title: "Stop", accent: true) { model.stopEvilPortal() }
            }
        }
        .padding(14)
        .background(Color.elRed.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.elRed.opacity(0.3), lineWidth: 1))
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
                .font(.footnote.weight(.medium)).foregroundStyle(Color.elMute)
            if let fw = model.deviceInfo?.firmware, !fw.isEmpty, model.isConnected {
                Text(fw).font(.caption2).foregroundStyle(Color.elMute.opacity(0.7))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    private func tile(_ route: HomeRoute, _ title: String, _ sub: String, _ hex: String, _ symbol: String) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 8) {
                IconSquare(symbol: symbol, color: Color(hex: hex), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(sub).font(.footnote).foregroundStyle(Color.elMute)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .padding(12)
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
