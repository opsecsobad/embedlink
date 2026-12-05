import SwiftUI
import EmbedLinkCore

/// Evil Portal driven from the phone: type the AP name here, launch it headlessly on the T-Embed,
/// and watch captured credentials arrive live. (The device also saves them to a CSV we can pull.)
struct EvilPortalView: View {
    @Environment(AppModel.self) private var model
    @State private var ssid = ""
    @State private var pulling = false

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
                            Circle().fill(Color.elGreen).frame(width: 8, height: 8)
                            Text("Up: “\(model.portalSSID)”\(model.portalIP.isEmpty ? "" : " · \(model.portalIP)")")
                                .font(.footnote).foregroundStyle(Color.elMute)
                        }
                        BigButton(title: "Stop portal", color: .elRed, systemImage: "stop.fill") { model.stopEvilPortal() }
                    } else {
                        BigButton(title: model.portalStarting ? "Starting…" : "Start portal",
                                  systemImage: "wifi.router") {
                            model.startEvilPortal(ssid: ssid.isEmpty ? model.portalSSID : ssid)
                        }
                        .disabled(!model.isConnected || model.portalStarting || ssid.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            Footnote("The T-Embed broadcasts this AP with a captive portal. Anyone who joins and submits the login form sends the fields straight here.")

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
            Footnote("Creds are also saved on the T-Embed (/BruceEvilCreds). If the BLE link dropped while the portal was up (Wi-Fi uses a lot of RAM), pull the file to get everything.")
        }
        .onAppear { if ssid.isEmpty { ssid = model.portalSSID } }
    }
}
