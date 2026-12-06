import SwiftUI
import UniformTypeIdentifiers
import EmbedLinkCore

/// Evil Portal driven from the phone: type the AP name, pick (or import) the captive page, launch it
/// headlessly on the T-Embed, and watch captured credentials arrive live. The BLE link stays up while
/// the portal runs (restricted to STOP), so you can stop it from here at any time.
struct EvilPortalView: View {
    @Environment(AppModel.self) private var model
    @State private var ssid = ""
    @State private var pulling = false
    @State private var picking = false

    var body: some View {
        Page(title: "Evil Portal") {
            if model.deviceInfo?.has("portal") == false {
                Card { Text("Update the T-Embed firmware to launch Evil Portal from the phone.")
                    .font(.footnote).foregroundStyle(Color.elMute) }
            }

            SectionHeader("Access point")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("AP name (e.g. Free Airport WiFi)", text: $ssid)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color.elBG, in: RoundedRectangle(cornerRadius: 12))
                        .disabled(model.portalOn)
                    if model.portalOn {
                        HStack(spacing: 8) {
                            Circle().fill(model.portalReleased ? Color.elYellow : Color.elGreen).frame(width: 8, height: 8)
                            Text("Up: “\(model.portalSSID)”\(model.portalIP.isEmpty ? "" : " · \(model.portalIP)")")
                                .font(.footnote).foregroundStyle(Color.elMute)
                        }
                        if model.portalReleased {
                            // v0.7.1: the link was dropped to give the AP all the RAM, so the phone can't send Stop.
                            Text("BLE released so the portal gets all the RAM — the custom page loads and the AP starts fast. Stop it on the T-Embed (press the knob); the app reconnects automatically when it stops.")
                                .font(.caption).foregroundStyle(Color.elYellow)
                        } else if model.linkLimited {
                            // Older firmware (≤ v0.7.0) kept the link up but STOP-only.
                            Text("Link limited to STOP — Wi-Fi is low on memory. The T-Embed stays connected and only accepts Stop; it goes back to normal when you stop the portal.")
                                .font(.caption).foregroundStyle(Color.elYellow)
                        }
                        if model.portalReleased {
                            Footnote("Stop on the device.")
                        } else {
                            BigButton(title: "Stop portal", color: .elRed, systemImage: "stop.fill") { model.stopEvilPortal() }
                        }
                    } else {
                        BigButton(title: model.portalStarting ? "Starting…" : "Start portal",
                                  systemImage: "wifi.router") {
                            model.startEvilPortal(ssid: ssid.isEmpty ? model.portalSSID : ssid,
                                                   template: model.portalTemplate)
                        }
                        .disabled(!model.isConnected || model.portalStarting || ssid.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            Footnote("The T-Embed broadcasts this AP with a captive portal. Anyone who joins and submits the login form sends the fields straight here.")

            captivePageSection

            SectionHeader(model.portalCreds.isEmpty ? "Captured credentials" : "Captured credentials (\(model.portalCreds.count))")
            if model.portalCreds.isEmpty {
                Card { Text("Nothing captured yet.").font(.footnote).foregroundStyle(Color.elMute) }
            } else {
                Rows {
                    ForEach(Array(model.portalCreds.enumerated()), id: \.element.id) { i, cred in
                        if i > 0 { RowDivider() }
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(cred.fields.enumerated()), id: \.offset) { _, f in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(f.0.isEmpty ? "value" : f.0)
                                        .font(.caption.weight(.semibold)).foregroundStyle(Color.elMute)
                                        .frame(width: 92, alignment: .leading)
                                    Text(f.1).font(.callout.monospaced()).textSelection(.enabled)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                    }
                }
            }

            BigButton(title: pulling ? "Pulling…" : "Pull captured creds from device",
                      color: .elGreen, secondary: true, systemImage: "square.and.arrow.down") {
                pulling = true
                Task { _ = await model.pullPortalCreds(); pulling = false }
            }
            .disabled(!model.isConnected || pulling)
            Footnote("Creds are also saved on the T-Embed (/BruceEvilCreds). Pull the file to get everything.")
        }
        .onAppear {
            if ssid.isEmpty { ssid = model.portalSSID }
            if model.isConnected { Task { await model.refreshPortalTemplates() } }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.html, .item], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                model.importPortalTemplate(name: url.deletingPathExtension().lastPathComponent, html: data)
            }
        }
    }

    // The captive page: Bruce's built-in default, or a custom .html imported from the phone.
    private var captivePageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Captive page")
            Rows {
                PortalTemplateRow(name: "", label: "Bruce built-in login", active: model.portalTemplate.isEmpty)
                ForEach(model.portalTemplates, id: \.self) { name in
                    RowDivider()
                    PortalTemplateRow(name: name, label: name, active: model.portalTemplate == name)
                }
            }
            .disabled(model.portalOn)
            HStack(spacing: 10) {
                PillButton(title: "Import HTML…", accent: true) { picking = true }
                    .disabled(!model.isConnected || model.portalOn)
                if model.ctrlBusy { ProgressView() }
                Spacer()
            }
            Footnote("Import your own .html login page from the Files app, then tap it to make it the page the portal serves.")
        }
    }

    private struct PortalTemplateRow: View {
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
