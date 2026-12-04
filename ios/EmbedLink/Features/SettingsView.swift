import SwiftUI
import UniformTypeIdentifiers
import EmbedLinkCore

/// Storage & Settings (emulator `pgSettings`) plus app-only settings and the simulator panel.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var showLog = false

    var body: some View {
        @Bindable var model = model
        Page(title: "Storage & Settings") {
            SectionHeader("Default save location")
            Seg(options: StorageLocation.segOptions, selection: model.storageDefault == .sd ? .device : model.storageDefault) {
                model.setStorageDefault($0)
            }
            Footnote("You'll still be asked per capture. Tap a badge below to move a file.")

            let u = model.littlefsUsage
            Card {
                HStack {
                    Text("LittleFS on T-Embed").font(.body.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f / %.1f MB", u.used, u.total)).font(.footnote).foregroundStyle(Color.elMute)
                }
                Meter(value: u.total > 0 ? u.used / u.total : 0, color: .elYellow).padding(.top, 8)
            }

            SectionHeader("Files")
            Rows {
                if model.files.isEmpty {
                    RowView(title: "No files yet").foregroundStyle(Color.elMute)
                }
                ForEach(Array(model.files.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { RowDivider() }
                    RowView(title: f.name, subtitle: f.kind.label + (f.meta.isEmpty ? "" : " · " + f.meta)) {
                        WhereBadge(location: f.location, busy: model.busyFiles.contains(f.id)) { model.cycleLocation(f) }
                    }
                    .contextMenu {
                        Button(role: .destructive) { model.deleteFile(f) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            BigButton(title: "Sync favorites to device", secondary: true) { model.syncFavorites() }
            BigButton(title: "Import files…", secondary: true, systemImage: "square.and.arrow.down") { importing = true }

            SectionHeader("Connection")
            Rows {
                RowView(title: "Background keep-alive", subtitle: "Silent audio loop so alarms work when locked") {
                    Toggle("", isOn: Binding(get: { model.keepAlive }, set: { model.setKeepAlive($0) })).labelsHidden()
                }
                RowDivider()
                RowView(title: "GPS source for T-Embed", subtitle: "Wardriving and GPS Tracker use the iPhone's GPS") {
                    Toggle("", isOn: Binding(get: { model.gpsFromPhone }, set: { model.setGPSFromPhone($0) })).labelsHidden()
                }
                RowDivider()
                RowView(title: "Device", subtitle: "ESP32-S3 · 16MB flash · 8MB PSRAM · internal antennas")
                RowDivider()
                RowView(title: "Firmware", subtitle: model.deviceInfo?.firmware ?? "Bruce 1.x + EmbedLink BLE service")
                RowDivider()
                Button { showLog = true } label: {
                    RowView(title: "Link log", subtitle: "\(model.linkLog.count) lines") {
                        Image(systemName: "chevron.right").foregroundStyle(Color.elMute).font(.footnote.weight(.bold))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            SectionHeader("WiGLE")
            Card {
                Text("API token (Encoded for use)").font(.footnote).foregroundStyle(Color.elMute).padding(.bottom, 6)
                SecureField("Optional — from wigle.net › Account", text: $model.wigleToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Color.elCard2, in: RoundedRectangle(cornerRadius: 10))
                Text("Only used for “Upload to WiGLE”. Stored on this iPhone only.")
                    .font(.footnote).foregroundStyle(Color.elMute).padding(.top, 6)
            }

            SectionHeader("Demo")
            Rows {
                RowView(title: "Simulated T-Embed", subtitle: "Try every feature without the hardware") {
                    Toggle("", isOn: Binding(get: { model.useSimulator }, set: { model.setUseSimulator($0) })).labelsHidden()
                }
            }
            if let mock = model.mock, model.useSimulator {
                SimulatorPanel(mock: mock)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText, .commaSeparatedText], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) { model.importFile(name: url.lastPathComponent, data: data) }
            }
        }
        .sheet(isPresented: $showLog) { LinkLogView() }
    }
}

/// Buttons that make the simulated device do what the real one would (emulator's T-Embed side).
struct SimulatorPanel: View {
    @Environment(AppModel.self) private var model
    let mock: MockPeripheral
    @State private var phoneDistance: Double = 1.2
    @State private var trackedDistance: Double = 7

    var body: some View {
        Card {
            Text("Simulated T-Embed actions").font(.body.weight(.semibold)).padding(.bottom, 8)
            FlowLayout(spacing: 8) {
                Chip(title: "📢 Find Phone") { mock.simulateRingPhone() }
                Chip(title: "📞 Fake Call") { mock.simulateFakeCall(name: model.callName, delay: 3) }
                Chip(title: "📡 Device capture (Sub)") { mock.simulateDeviceCapture(kind: .sub, save: .phone) }
                Chip(title: "🔴 Device IR read") { mock.simulateDeviceCapture(kind: .ir, save: .both) }
                Chip(title: "🚶 Walk off (leash)") { mock.simulateWalkOff() }
                Chip(title: "🔁 Reboot") { mock.simulateReboot() }
            }
            Text(String(format: "Phone ↔ T-Embed distance: %.1f m", phoneDistance))
                .font(.footnote).foregroundStyle(Color.elMute).padding(.top, 12)
            Slider(value: $phoneDistance, in: 0.3...16)
            Text(String(format: "Distance to tracked device: %.1f m", trackedDistance))
                .font(.footnote).foregroundStyle(Color.elMute).padding(.top, 4)
            Slider(value: $trackedDistance, in: 0.2...20)
        }
        .onAppear {
            phoneDistance = mock.phoneDistance
            trackedDistance = mock.trackedDistance
        }
        .onChange(of: phoneDistance) { _, v in mock.phoneDistance = v }
        .onChange(of: trackedDistance) { _, v in mock.trackedDistance = v }
    }
}

struct LinkLogView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.linkLog) { l in
                            Text("\(l.dir.rawValue) \(l.text)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(l.dir == .toDevice ? Color.elAccent : l.dir == .fromDevice ? Color(hex: "#64d2ff") : Color.elMute)
                                .textSelection(.enabled)
                                .id(l.id)
                        }
                    }
                    .padding(12)
                }
                .onAppear { if let last = model.linkLog.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            .background(Color.black)
            .navigationTitle("Link log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
