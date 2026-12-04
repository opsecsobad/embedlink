import SwiftUI
import EmbedLinkCore

enum HomeRoute: Hashable {
    case settings, findPhone, subGhz, nfc, viz, knob, call
}

/// Home tab (emulator `pgHome`).
struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(title: "EmbedLink") {
            deviceCard
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tile(.findPhone, "Find Phone", "Alarm · leash", "#ff453a", "iphone.radiowaves.left.and.right")
                tile(.subGhz, "Sub-GHz", "Record · replay", "#d4a900", "wave.3.right")
                tile(.nfc, "NFC", "Read · write tags", "#28b14c", "wave.3.forward.circle")
                tile(.viz, "Visualizer", "LED ring + strips", "#a845d8", "waveform")
                tile(.knob, "Knob", "Volume · shutter", "#0a84ff", "dial.medium")
                tile(.call, "Fake Call", "Escape button", "#2fa84f", "phone.fill")
            }
            Rows {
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
            SectionHeader("Activity")
            Rows {
                if model.activity.isEmpty {
                    RowView(title: "Nothing yet — tap around.")
                        .foregroundStyle(Color.elMute)
                } else {
                    ForEach(Array(model.activity.enumerated()), id: \.element.id) { i, a in
                        if i > 0 { RowDivider() }
                        RowView(title: a.text) {
                            Text(a.timeText).font(.footnote).foregroundStyle(Color.elMute)
                        }
                    }
                }
            }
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
            }
        }
    }

    private var statusText: String {
        switch model.linkStatus {
        case .connected:
            var parts = ["Connected"]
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
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "#3a3a3c"), Color(hex: "#1c1c1e")], startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 52)
                .overlay(Circle().stroke(Color.elAccent, lineWidth: 3).frame(width: 26, height: 26))
            VStack(alignment: .leading, spacing: 3) {
                Text("T-Embed CC1101 Plus").font(.body.weight(.semibold))
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(.footnote).foregroundStyle(Color.elMute).lineLimit(1)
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
        }
        .padding(14)
        .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
