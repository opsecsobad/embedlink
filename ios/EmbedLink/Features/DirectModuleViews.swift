import SwiftUI
import EmbedLinkCore

// v0.6 "maximize direct commands": these panels fire Bruce operations headlessly via its CLI (the `sh`
// bridge), with no on-device menu navigation — the same model as IR. Each module's full menu tree stays
// available below as "All options". A shared console shows what the T-Embed reported, with a STOP.

struct DirectConsole: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if !model.directConsole.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(model.directTitle.isEmpty ? "Output" : model.directTitle)
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.elMute)
                    Spacer()
                    if model.directRunning {
                        ProgressView().scaleEffect(0.8)
                        PillButton(title: "STOP", accent: true) { model.stopDirect() }
                    } else {
                        PillButton(title: "Clear") { model.clearDirectConsole() }
                    }
                }
                ScrollView {
                    Text(model.directConsole.joined(separator: "\n"))
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 160)
                .padding(10)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

// MARK: - RF / Sub-GHz

struct RFDirectPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        let saved = model.files.filter { $0.kind == .sub }
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Run directly on the T-Embed")
            Picker("Frequency", selection: $model.subFreq) {
                ForEach(AppModel.subFreqs, id: \.self) { Text("\($0) MHz").tag($0) }
            }.pickerStyle(.segmented)
            HStack(spacing: 10) {
                BigButton(title: "Scan band", systemImage: "dot.radiowaves.left.and.right") {
                    let f = Double(model.subFreq) ?? 433.92
                    model.rfScan(fromMHz: f - 1, toMHz: f + 1)
                }.disabled(!model.isConnected || model.directRunning)
                BigButton(title: "Read / capture", systemImage: "antenna.radiowaves.left.and.right") {
                    model.rfRead(freqMHz: Double(model.subFreq) ?? 433.92, raw: false)
                }.disabled(!model.isConnected || model.directRunning)
            }
            DirectConsole()
            if !saved.isEmpty {
                SectionHeader("Replay a saved signal")
                Rows {
                    ForEach(Array(saved.enumerated()), id: \.element.id) { i, f in
                        if i > 0 { RowDivider() }
                        RowView(title: f.name) { PillButton(title: "Send", accent: true) { model.sendSub(f) } }
                    }
                }
            }
        }
    }
}

// MARK: - RFID / NFC

struct RFIDDirectPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Run directly on the T-Embed")
            HStack(spacing: 10) {
                BigButton(title: "Read tag", systemImage: "wave.3.forward.circle") { model.rfidRead() }
                    .disabled(!model.isConnected || model.directRunning)
                BigButton(title: "Clone", systemImage: "doc.on.doc") { model.rfidClone() }
                    .disabled(!model.isConnected || model.directRunning)
            }
            HStack(spacing: 10) {
                BigButton(title: "Erase", color: .elRed, systemImage: "trash") { model.rfidErase() }
                    .disabled(!model.isConnected || model.directRunning)
            }
            DirectConsole()
            Footnote("Hold a tag to the T-Embed after tapping. Results come back here.")
        }
    }
}

// MARK: - Wi-Fi (scan / sniffer direct; attacks via their own panels / the tree)

struct WiFiDirectPanel: View {
    @Environment(AppModel.self) private var model
    @State private var handshakeURL: ShareURL?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Run directly on the T-Embed")
            HStack(spacing: 10) {
                BigButton(title: model.wifiScanning ? "Scanning…" : "Scan Wi-Fi", systemImage: "wifi") { model.wifiScan() }
                    .disabled(!model.isConnected || model.wifiScanning)
                BigButton(title: "Sniffer", systemImage: "waveform.badge.magnifyingglass") { model.wifiSniffer() }
                    .disabled(!model.isConnected || model.directRunning)
            }
            if !model.wifiScanResults.isEmpty {
                SectionHeader("\(model.wifiScanResults.count) networks nearby")
                Rows {
                    ForEach(Array(model.wifiScanResults.enumerated()), id: \.element.id) { i, ap in
                        if i > 0 { RowDivider() }
                        HStack(spacing: 12) {
                            HStack(spacing: 2) {
                                ForEach(0..<4, id: \.self) { b in
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(b < ap.bars ? Color.elAccent : Color.elMute.opacity(0.25))
                                        .frame(width: 3, height: 5 + CGFloat(b) * 3)
                                }
                            }.frame(height: 16, alignment: .bottom)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ap.ssid.isEmpty ? "‹hidden›" : ap.ssid).lineLimit(1)
                                Text([ap.security, ap.channel.map { "ch.\($0)" }, ap.rssi.map { "\($0) dBm" }]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Color.elMute).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if ap.locked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.elMute) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                    }
                }
            }
            DirectConsole()
            SectionHeader("Targeted attack")
            BigButton(title: "Scan & pick a target", color: .elRed, systemImage: "scope") {
                model.startInteractive(["WiFi", "Wifi Atks"])
            }.disabled(!model.isConnected || model.bruceBusy)
            Footnote("The T-Embed scans, sends the networks back here, and you pick the target and the attack (Deauth, …) on the phone.")
            NavigationLink(value: HomeRoute.evilPortal) {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.router")
                    Text("Evil Portal — capture creds")
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .foregroundStyle(Color.white)
                .background(Color.elRed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!model.isConnected)
            BigButton(title: "Pull latest handshake", color: .elGreen, secondary: true, systemImage: "antenna.radiowaves.left.and.right") {
                Task { if let url = await model.pullLatestHandshake() { handshakeURL = ShareURL(url: url) } }
            }.disabled(!model.isConnected)
        }
        .sheet(item: $handshakeURL) { s in ShareSheet(items: [s.url]) }
    }
}

// MARK: - LED ring + speaker (handy direct controls)

struct LEDSoundDirectPanel: View {
    @Environment(AppModel.self) private var model
    private let swatches = ["#ff3b30", "#ff9500", "#ffcc00", "#34c759", "#0a84ff", "#5e5ce6", "#ff2d55", "#ffffff"]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("LED ring")
            HStack(spacing: 8) {
                ForEach(swatches, id: \.self) { hex in
                    Circle().fill(Color(hex: hex)).frame(width: 30, height: 30)
                        .overlay(Circle().stroke(Color.white.opacity(0.2)))
                        .onTapGesture { model.ledHex(hex) }
                }
            }
            HStack(spacing: 10) {
                PillButton(title: "Rainbow") { model.ledEffect("rainbow") }
                PillButton(title: "Breathe") { model.ledEffect("breathe") }
                PillButton(title: "Off") { model.ledOff() }
            }
            SectionHeader("Speaker")
            HStack(spacing: 10) {
                PillButton(title: "Beep") { model.tone(hz: 1000, ms: 200) }
                PillButton(title: "Siren") { model.tone(hz: 1500, ms: 600) }
            }
            DirectConsole()
        }
    }
}
