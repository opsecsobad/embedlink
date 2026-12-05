import SwiftUI
import EmbedLinkCore

/// A Bruce app on the T-Embed. Its menus come from the app's own copy of Bruce's menu tree, so browsing is
/// instant; picking a feature sends one `menurun` command and the device opens it directly.
/// Read features (IR Read, RF Scan/copy, RFID Read tag, BLE Scan) run natively so the result comes back here.
struct BruceAppView: View {
    @Environment(AppModel.self) private var model
    let app: BruceApp?
    var appStore = false
    @State private var path: [String] = []

    private var title: String { appStore ? "App Store" : app?.title ?? "T-Embed" }
    private var symbol: String { appStore ? "bag.fill" : app?.symbol ?? "square.grid.2x2.fill" }
    private var color: Color { appStore ? .elBlue : Color(hex: app?.colorHex ?? "#636366") }
    private var root: [String] { appStore ? ["JS Interpreter", "Tools", "App Store"] : [app?.name ?? ""] }
    private var node: BruceTreeNode? { BruceTreeNode.node(at: root + path) }
    /// The feature this screen started is still running on the device.
    private var running: [String]? {
        guard let r = model.bruceRun, r.starts(with: root) else { return nil }
        return r
    }

    var body: some View {
        Page(title: title) {
            header
            if let r = running {
                if !model.isConnected, BruceApp.linkPausing.contains(r.first ?? "") { pausedCard(r.first ?? "") } else { runningCard(r) }
                if model.isConnected, let m = model.bruceMenu, m.live, m.title != (r.dropLast().last ?? "") {
                    SectionHeader("On the T-Embed: \(m.title)")
                    menuRows(m)
                }
                if model.isConnected { remotePad }
            }
            if appStore {
                if running == nil {
                    BigButton(title: "Open App Store on T-Embed", systemImage: "bag.fill") {
                        Task { await model.runBruce(root) }
                    }
                    .disabled(!model.isConnected || model.bruceBusy)
                }
                BigButton(title: "Install App Store", secondary: true, systemImage: "arrow.down.circle") {
                    Task { await model.runBruce(["Config", "Install App Store"]) }
                }
                .disabled(!model.isConnected || model.bruceBusy)
                Footnote("Not installed yet? Install App Store downloads it on the T-Embed (it needs Wi-Fi: WiFi › Connect to Wifi first).")
            } else {
                specialPanel
                treeRows
            }
            if !model.isConnected && running == nil {
                Footnote("Connect on Home to run these. Browsing works offline.")
            }
            if let kinds = app?.acceptedKinds { filesSection(kinds) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .addFilesButton(ifAny: app?.acceptedKinds)
        .task(id: model.isConnected) {
            if appStore, model.isConnected, running == nil { await model.runBruce(root) }
            // Poll only while a feature runs, to show menus it opens (e.g. picking a network).
            while !Task.isCancelled, model.isConnected {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if running != nil, !model.bruceBusy { await model.refreshBruceMenu() }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            IconSquare(symbol: symbol, color: color, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(path.last ?? title).font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(.footnote).foregroundStyle(Color.elMute).lineLimit(1)
                }
            }
            Spacer()
            if model.bruceBusy { ProgressView() }
            if !path.isEmpty {
                PillButton(title: "‹ Back") { path.removeLast() }
            }
        }
        .padding(14)
        .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var statusText: String {
        if let r = running { return "Running: \(r.last ?? "")" }
        return model.isConnected ? "Ready — tap a feature to run it" : "Not connected"
    }

    private var statusColor: Color {
        if running != nil { return .elAccent }
        return model.isConnected ? .elGreen : .elRed
    }

    /// v0.6: inline control panels for features the phone parameterizes (custom HTML / lists),
    /// shown above the generic menu tree when the user is on that feature's screen.
    @ViewBuilder
    private var specialPanel: some View {
        let here = root + path
        let isRunning = running != nil
        if here == ["WiFi", "Evil Portal"] {
            PortalControlPanel(running: isRunning)
        } else if here == ["WiFi", "Wifi Atks", "Beacon SPAM"] || here == ["WiFi", "Wifi Atks", "Beacon SPAM", "Custom SSIDs"] {
            BeaconSSIDPanel(running: isRunning)
        } else if here == ["BLE", "BLE Spam"] {
            BlespamNamesPanel(running: isRunning)
        } else if here == ["RF"] {
            RFDirectPanel()
        } else if here == ["RFID"] {
            RFIDDirectPanel()
        } else if here == ["WiFi"] {
            WiFiDirectPanel()
        } else if here == ["Others"] {
            LEDSoundDirectPanel()
        }
    }

    @ViewBuilder
    private var treeRows: some View {
        let items = node?.items ?? []
        if node?.isLeaf == true {
            BigButton(title: "Open \(path.last ?? title) on T-Embed", systemImage: "play.fill") {
                Task { await model.runBruce(root + path) }
            }
            .disabled(!model.isConnected || model.bruceBusy)
        } else {
        Rows {
            if items.isEmpty { RowView(title: "Nothing here").foregroundStyle(Color.elMute) }
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if i > 0 { RowDivider() }
                Button {
                    if item.isLeaf {
                        Task { await model.runBruce(root + path + [item.name]) }
                    } else {
                        path.append(item.name)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text(item.name).lineLimit(2)
                        Spacer(minLength: 8)
                        if BruceNative.match(root + path + [item.name]) != nil {
                            Text("→ iPhone").font(.caption2.weight(.semibold)).foregroundStyle(Color.elBlue)
                        }
                        Image(systemName: item.isLeaf ? "play.fill" : "chevron.right")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(item.isLeaf ? Color.elAccent : Color.elMute)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(item.isLeaf && (!model.isConnected || model.bruceBusy))
            }
        }
        }
    }

    private func pausedCard(_ app: String) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "pause.circle.fill").font(.title2).foregroundStyle(Color.elBlue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Link paused").font(.body.weight(.semibold))
                    Text(app == "WiFi"
                         ? "Wi-Fi needs the memory the phone link uses, so the link pauses while WiFi is open. Use the knob on the device; EmbedLink reconnects by itself when you leave WiFi (if you joined a network, once Wi-Fi is off again)."
                         : "Bruce's Bluetooth apps need the T-Embed's radio, so the phone link pauses while BLE is open. Use the knob on the device; EmbedLink reconnects by itself when you leave BLE.")
                        .font(.footnote).foregroundStyle(Color.elMute)
                }
            }
        }
    }

    private func runningCard(_ r: [String]) -> some View {
        Card {
            HStack(spacing: 10) {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.elAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.last ?? "Feature").font(.body.weight(.semibold))
                    Text("Running on the T-Embed. Use the remote below or the knob.")
                        .font(.footnote).foregroundStyle(Color.elMute)
                }
                Spacer()
                PillButton(title: "STOP", accent: true) { Task { await model.stopFeature() } }
            }
        }
    }

    /// One scanned Wi-Fi network as a native row: signal bars, lock, SSID, security · channel.
    @ViewBuilder
    private func apRow(_ ap: ScannedAP) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(i < ap.bars ? Color.elAccent : Color.elMute.opacity(0.25))
                        .frame(width: 3, height: 5 + CGFloat(i) * 3)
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
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.elMute)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func menuRows(_ m: BruceMenu) -> some View {
        let items = Array(m.options.enumerated()).filter { !BruceMenu.isNavigation($0.element) }
        let nav = Array(m.options.enumerated()).filter { BruceMenu.isNavigation($0.element) }
        if m.looksLikeScan {
            Footnote("Scanned on the T-Embed — tap a target to choose what to do with it.")
            Rows {
                ForEach(Array(m.scannedAPs.enumerated()), id: \.element.index) { pos, ap in
                    if pos > 0 { RowDivider() }
                    Button { model.selectBruceOption(ap.index) } label: { apRow(ap) }
                        .buttonStyle(.plain).disabled(model.bruceBusy)
                }
            }
        } else {
        Rows {
            if items.isEmpty { RowView(title: "Nothing here").foregroundStyle(Color.elMute) }
            ForEach(Array(items.enumerated()), id: \.offset) { pos, item in
                if pos > 0 { RowDivider() }
                Button { model.selectBruceOption(item.offset) } label: {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(item.offset == m.active ? Color.elAccent : Color.clear)
                            .frame(width: 7, height: 7)
                        Text(item.element).lineLimit(2)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.elMute)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.bruceBusy)
            }
        }
        }
        if !nav.isEmpty {
            HStack(spacing: 10) {
                ForEach(nav, id: \.offset) { item in
                    PillButton(title: item.element == "Main Menu" ? "⌂ Main Menu" : "↩ \(item.element)") {
                        model.selectBruceOption(item.offset)
                    }
                }
                Spacer()
            }
        }
    }

    /// Files this Bruce app can use, stored by EmbedLink (phone and/or LittleFS).
    @ViewBuilder
    private func filesSection(_ kinds: Set<FileKind>) -> some View {
        let files = model.files.filter { kinds.contains($0.kind) }
        SectionHeader("Your files")
        Rows {
            if files.isEmpty {
                RowView(title: "None yet — tap + to add " + kinds.map(\.extensionsText).sorted().joined(separator: ", "))
                    .foregroundStyle(Color.elMute)
            }
            ForEach(Array(files.enumerated()), id: \.element.id) { i, f in
                if i > 0 { RowDivider() }
                RowView(title: f.name, subtitle: f.meta) {
                    WhereBadge(location: f.location, busy: model.busyFiles.contains(f.id)) { model.cycleLocation(f) }
                }
                .contextMenu {
                    Button(role: .destructive) { model.deleteFile(f) } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
        Footnote("On the T-Embed, choose iPhone as the source in the file picker to use a phone copy, or LittleFS for files marked DEVICE/BOTH.")
    }

    private var remotePad: some View {
        VStack(spacing: 10) {
            SectionHeader("Remote")
            HStack(spacing: 14) {
                VStack(spacing: 10) {
                    padKey("chevron.up", "Up") { model.bruceNav(.prev) }
                    padKey("circle.fill", "OK", accent: true) { model.bruceNav(.sel) }
                    padKey("chevron.down", "Down") { model.bruceNav(.next) }
                }
                VStack(spacing: 10) {
                    padKey("arrow.uturn.backward", "Back") { model.bruceNav(.esc) }
                    padKey("chevron.up.2", "Page up") { model.bruceNav(.prevPage) }
                    padKey("chevron.down.2", "Page down") { model.bruceNav(.nextPage) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func padKey(_ symbol: String, _ label: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: accent ? 16 : 18, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(accent ? Color.black : Color.white)
                .background(accent ? Color.elAccent : Color.elCard2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Bruce app tile (same look as the iPhone feature tiles).
struct BruceTile: View {
    var title: String
    var subtitle: String
    var symbol: String
    var color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            IconSquare(symbol: symbol, color: color, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.footnote).foregroundStyle(Color.elMute).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .padding(12)
        .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
