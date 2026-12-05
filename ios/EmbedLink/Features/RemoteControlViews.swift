import SwiftUI
import UniformTypeIdentifiers
import EmbedLinkCore

// v0.6 full remote control: inline panels shown inside BruceAppView for features that take
// parameters the phone supplies — a custom Evil Portal template, a Beacon-SPAM SSID list,
// and BLE-spam custom name lists. Each ends with Launch (runs it on the T-Embed) and STOP.

/// A thin "requires newer firmware" note shown when the device lacks the `ctrl` capability.
private struct CtrlGate: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if !model.hasRemoteControl {
            Footnote("This T-Embed's firmware doesn't support app-managed lists/templates yet. Update it to v0.6+.")
        }
    }
}

private struct LaunchStopRow: View {
    @Environment(AppModel.self) private var model
    let title: String
    let path: [String]
    var running: Bool
    var body: some View {
        HStack(spacing: 10) {
            BigButton(title: running ? "Running on T-Embed" : title, systemImage: running ? "dot.radiowaves.left.and.right" : "play.fill") {
                Task { await model.runBruce(path) }
            }
            .disabled(!model.isConnected || model.bruceBusy || running)
            if running {
                BigButton(title: "STOP", color: .elRed, systemImage: "stop.fill") {
                    Task { await model.stopFeature() }
                }
                .frame(width: 120)
            }
        }
    }
}

// MARK: - Evil Portal custom HTML + template pick

struct PortalControlPanel: View {
    @Environment(AppModel.self) private var model
    var running: Bool
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Captive portal page")
            CtrlGate()
            Rows {
                PortalRow(name: "", label: "Bruce built-in default", active: model.portalTemplate.isEmpty)
                ForEach(model.portalTemplates, id: \.self) { name in
                    RowDivider()
                    PortalRow(name: name, label: name, active: model.portalTemplate == name)
                }
            }
            HStack(spacing: 10) {
                PillButton(title: "Import HTML…", accent: true) { picking = true }
                    .disabled(!model.isConnected)
                if model.ctrlBusy { ProgressView() }
                Spacer()
            }
            Footnote("The page is served to anyone who joins Bruce's Wi-Fi. Import an .html file, then tap it to make it active.")
            LaunchStopRow(title: "Launch Evil Portal", path: ["WiFi", "Evil Portal"], running: running)
        }
        .task(id: model.isConnected) { if model.isConnected { await model.refreshPortalTemplates() } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.html, .item], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                model.importPortalTemplate(name: url.deletingPathExtension().lastPathComponent, html: data)
            }
        }
    }

    private struct PortalRow: View {
        @Environment(AppModel.self) private var model
        let name: String
        let label: String
        let active: Bool
        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? Color.elAccent : Color.elMute)
                Text(label).lineLimit(1)
                Spacer(minLength: 8)
                if !name.isEmpty {
                    Button(role: .destructive) { model.deletePortalTemplate(name) } label: {
                        Image(systemName: "trash").foregroundStyle(Color.elRed)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture { model.setPortalTemplate(name) }
        }
    }
}

// MARK: - Beacon SPAM custom SSID list

struct BeaconSSIDPanel: View {
    @Environment(AppModel.self) private var model
    var running: Bool

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Custom SSIDs (one per line)")
            CtrlGate()
            TextEditor(text: $model.beaconSSIDs)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 120)
                .padding(8)
                .scrollContentBackground(.hidden)
                .background(Color.elCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 10) {
                PillButton(title: "Upload to T-Embed", accent: true) { model.uploadBeaconSSIDs() }
                    .disabled(!model.isConnected)
                if model.beaconListOnDevice {
                    PillButton(title: "Clear from device") { model.clearBeaconSSIDs() }
                }
                if model.ctrlBusy { ProgressView() }
                Spacer()
            }
            Footnote(model.beaconListOnDevice
                     ? "A custom list is on the T-Embed — Beacon SPAM › Custom SSIDs uses it directly."
                     : "Upload your list, then launch Beacon SPAM › Custom SSIDs.")
            LaunchStopRow(title: "Launch Beacon SPAM (Custom)",
                          path: ["WiFi", "Wifi Atks", "Beacon SPAM", "Custom SSIDs"], running: running)
        }
    }
}

// MARK: - BLE-spam custom name lists

struct BlespamNamesPanel: View {
    @Environment(AppModel.self) private var model
    var running: Bool
    @State private var newName: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CtrlGate()
            ForEach(AppModel.BlespamList.allCases, id: \.rawValue) { list in
                SectionHeader(list.title)
                let names = model.blespamNames[list.rawValue] ?? []
                Rows {
                    if names.isEmpty { RowView(title: "No custom names").foregroundStyle(Color.elMute) }
                    ForEach(Array(names.enumerated()), id: \.offset) { i, n in
                        if i > 0 { RowDivider() }
                        HStack {
                            Text(n).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) {
                                var next = names; next.remove(at: i); model.setBlespamNames(list, next)
                            } label: { Image(systemName: "trash").foregroundStyle(Color.elRed) }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 11)
                    }
                }
                HStack(spacing: 10) {
                    TextField("Add a name", text: Binding(
                        get: { newName[list.rawValue] ?? "" },
                        set: { newName[list.rawValue] = $0 }))
                        .textFieldStyle(.roundedBorder)
                    PillButton(title: "Add", accent: true) {
                        let n = (newName[list.rawValue] ?? "").trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty else { return }
                        model.setBlespamNames(list, names + [n])
                        newName[list.rawValue] = ""
                    }.disabled(!model.isConnected)
                }
            }
            LaunchStopRow(title: "Launch BLE Spam", path: ["BLE", "BLE Spam"], running: running)
        }
        .task(id: model.isConnected) {
            if model.isConnected {
                await model.refreshBlespamNames(.swiftPair)
                await model.refreshBlespamNames(.beacon)
            }
        }
    }
}
