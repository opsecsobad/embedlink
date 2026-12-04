import SwiftUI
import EmbedLinkCore

/// A Bruce app on the T-Embed, shown in the app's own style: the live menu as rows,
/// or "running on T-Embed" with a remote knob when a feature is on screen.
struct BruceAppView: View {
    @Environment(AppModel.self) private var model
    let app: BruceApp?
    var appStore = false
    @State private var opened = false

    private var title: String { appStore ? "App Store" : app?.title ?? "T-Embed" }
    private var symbol: String { appStore ? "bag.fill" : app?.symbol ?? "square.grid.2x2.fill" }
    private var color: Color { appStore ? .elBlue : Color(hex: app?.colorHex ?? "#636366") }

    var body: some View {
        Page(title: title) {
            header
            if !model.isConnected, opened, app?.pausesLink == true {
                Card {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "pause.circle.fill").font(.title2).foregroundStyle(Color.elBlue)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Link paused").font(.body.weight(.semibold))
                            Text("Bruce's Bluetooth apps need the T-Embed's radio, so the phone link pauses while the BLE menu is open. Use the knob on the device; EmbedLink reconnects by itself when you leave the menu.")
                                .font(.footnote).foregroundStyle(Color.elMute)
                        }
                    }
                }
            } else if !model.isConnected {
                Card {
                    Text("Connect to the T-Embed on Home to use \(title). Everything runs on the device itself; this app shows its menus and works as the knob.")
                        .font(.footnote).foregroundStyle(Color.elMute)
                }
            } else if let m = model.bruceMenu, opened {
                if m.live {
                    menuRows(m)
                } else {
                    runningCard(m)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(30)
            }
            if model.isConnected { remotePad }
            if let kinds = app?.acceptedKinds { filesSection(kinds) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .addFilesButton(ifAny: app?.acceptedKinds)
        .task(id: model.isConnected) {
            guard model.isConnected else { return }
            if !opened {
                if appStore {
                    model.openAppStore()
                    try? await Task.sleep(nanoseconds: 600_000_000)
                } else if let app {
                    _ = await model.openBruceApp(app.name)
                }
                opened = true
            }
            // Keep the rows in sync with the knob on the device.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if !model.bruceBusy { await model.refreshBruceMenu() }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            IconSquare(symbol: symbol, color: color, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.bruceMenu?.live == true ? (model.bruceMenu?.title ?? title) : title)
                    .font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(.footnote).foregroundStyle(Color.elMute).lineLimit(1)
                }
            }
            Spacer()
            if model.bruceBusy { ProgressView() }
        }
        .padding(14)
        .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var statusText: String {
        guard model.isConnected else { return "Not connected" }
        guard let m = model.bruceMenu, opened else { return "Opening on T-Embed…" }
        return m.live ? "Live menu on T-Embed" : "Running on T-Embed"
    }

    private var statusColor: Color {
        guard model.isConnected, let m = model.bruceMenu, opened else { return .elYellow }
        return m.live ? .elGreen : .elAccent
    }

    @ViewBuilder
    private func menuRows(_ m: BruceMenu) -> some View {
        let items = Array(m.options.enumerated()).filter { !BruceMenu.isNavigation($0.element) }
        let nav = Array(m.options.enumerated()).filter { BruceMenu.isNavigation($0.element) }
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
        Footnote("This is the T-Embed's own menu, live. Tap a row to open it on the device; the dot is where the knob is.")
    }

    private func runningCard(_ m: BruceMenu) -> some View {
        Card {
            HStack(spacing: 10) {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.elAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.screen.isEmpty || m.screen == m.title ? "Feature running" : m.screen).font(.body.weight(.semibold))
                    Text("Running on the T-Embed screen. Use the remote below or the knob; Back stops it.")
                        .font(.footnote).foregroundStyle(Color.elMute)
                }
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
