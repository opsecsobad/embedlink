import SwiftUI
import EmbedLinkCore

/// Remotes tab (emulator `pgRemotes`).
struct RemotesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Page(title: "Remotes") {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.elMute)
                TextField("Search IR database (Sony, Govee, AC…)", text: $model.irSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !model.irSearch.isEmpty {
                    Button { model.irSearch = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.elMute) }
                }
            }
            .padding(10)
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 10))

            if !model.irSearch.isEmpty {
                Rows {
                    if model.irSearchResults.isEmpty { RowView(title: "No matches").foregroundStyle(Color.elMute) }
                    ForEach(Array(model.irSearchResults.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { RowDivider() }
                        RowView(title: d.title, subtitle: "IR database · \(d.file.signals.count) signals") {
                            PillButton(title: "Add", accent: true) { model.addFromDatabase(d) }
                        }
                    }
                }
            }

            Rows {
                if model.remoteFiles.isEmpty { RowView(title: "No remotes yet — search above or learn one").foregroundStyle(Color.elMute) }
                ForEach(Array(model.remoteFiles.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { RowDivider() }
                    NavigationLink(value: f.id) { RemoteRow(entry: f) }.buttonStyle(.plain)
                }
            }
            BigButton(title: model.irLearning ? "Waiting for a button press…" : "Learn from a real remote",
                      secondary: true, systemImage: "plus") { model.learnIR() }
        }
        .addFilesButton([.ir])
        .navigationDestination(for: String.self) { id in
            if let f = model.files.first(where: { $0.id == id }) { RemoteDetailView(entry: f) }
        }
    }
}

struct RemoteRow: View {
    @Environment(AppModel.self) private var model
    let entry: FileEntry

    var body: some View {
        let file = model.cachedRemote(entry)
        let kind = file.map { RemoteLayout(file: $0, fileName: entry.name).kind } ?? RemoteLayout.classify(signals: [], fileName: entry.name)
        HStack(spacing: 12) {
            IconSquare(symbol: "av.remote.fill", color: Color(hex: kind.tintHex))
            VStack(alignment: .leading, spacing: 2) {
                Text(RemoteLayout.displayName(fileName: entry.name))
                Text(file.map { "\(entry.name) · \($0.signals.count) signals · \($0.protocolSummary)" } ?? "\(entry.name) · \(entry.meta)")
                    .font(.footnote).foregroundStyle(Color.elMute).lineLimit(1)
            }
            Spacer(minLength: 6)
            WhereBadge(location: entry.location, busy: model.busyFiles.contains(entry.id)) { model.cycleLocation(entry) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// One remote (emulator `pgRemote`): TV / AC / LED strip / generic layouts.
struct RemoteDetailView: View {
    @Environment(AppModel.self) private var model
    let entry: FileEntry
    @State private var file: IRFile?
    @State private var loading = true

    var body: some View {
        Page(title: RemoteLayout.displayName(fileName: entry.name)) {
            if let file {
                let layout = RemoteLayout(file: file, fileName: entry.name)
                HStack(spacing: 6) {
                    Text("Parsed from **\(entry.name)** · \(file.signals.count) signals · \(file.protocolSummary)")
                    WhereBadge(location: entry.location)
                }
                .font(.footnote).foregroundStyle(Color.elMute)
                Footnote("Only the one signal is sent (~12 bytes), not the whole file.")
                switch layout.kind {
                case .tv: tv(layout)
                case .ac: ac(layout)
                case .led: led(layout)
                case .generic: grid(layout.signals)
                }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            } else {
                Card {
                    Text("This remote is only on the T-Embed. Connect to load it.").foregroundStyle(Color.elMute)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.isConnected) {
            if file == nil {
                file = await model.loadRemote(entry)
                loading = false
            }
        }
    }

    private func send(_ s: IRSignal?) {
        guard let s else { return }
        model.sendIR(remote: entry, signal: s)
    }

    @ViewBuilder
    private func key(_ layout: RemoteLayout, _ role: EmbedLinkCore.ButtonRole, _ label: String, power: Bool = false) -> some View {
        if let s = layout.signal(role) {
            RemoteKey(label: label, power: power) { send(s) }
        } else {
            Color.clear.frame(height: 48)
        }
    }

    private func tv(_ l: RemoteLayout) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                key(l, .power, "⏻ Power", power: true)
                key(l, .input, "Input")
                key(l, .mute, "🔇")
            }
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow { Color.clear.frame(height: 48); key(l, .up, "▲"); Color.clear.frame(height: 48) }
                GridRow { key(l, .left, "◀"); key(l, .ok, "OK"); key(l, .right, "▶") }
                GridRow { Color.clear.frame(height: 48); key(l, .down, "▼"); Color.clear.frame(height: 48) }
            }
            .padding(.horizontal, 30)
            HStack(spacing: 10) {
                key(l, .back, "↩ Back")
                key(l, .home, "⌂ Home")
            }
            HStack(spacing: 30) {
                rocker(top: l.signal(.volUp), topLabel: "+", label: "VOL", bottom: l.signal(.volDown), bottomLabel: "−")
                rocker(top: l.signal(.chUp), topLabel: "⌃", label: "CH", bottom: l.signal(.chDown), bottomLabel: "⌄")
            }
            if !l.tvExtras.isEmpty {
                FlowLayout {
                    ForEach(l.tvExtras) { s in Chip(title: s.name) { send(s) } }
                }
            }
        }
    }

    private func rocker(top: IRSignal?, topLabel: String, label: String, bottom: IRSignal?, bottomLabel: String) -> some View {
        VStack(spacing: 0) {
            Button { send(top) } label: { Text(topLabel).font(.title2).frame(width: 64, height: 54) }
                .disabled(top == nil)
            Text(label).font(.caption.weight(.bold)).foregroundStyle(Color.elMute)
            Button { send(bottom) } label: { Text(bottomLabel).font(.title2).frame(width: 64, height: 54) }
                .disabled(bottom == nil)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(Color.elCard2, in: Capsule())
    }

    private func ac(_ l: RemoteLayout) -> some View {
        VStack(spacing: 12) {
            Card {
                VStack(spacing: 2) {
                    Text("\(model.acStates[entry.id]?.temp ?? 22)°").font(.system(size: 64, weight: .thin))
                    Text("Cool · Auto fan").font(.footnote).foregroundStyle(Color.elMute)
                }
                .frame(maxWidth: .infinity)
            }
            grid(l.signals)
        }
    }

    private func led(_ l: RemoteLayout) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                key(l, .on, "💡 On")
                key(l, .off, "Off", power: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                ForEach(Array(l.ledColorSignals.enumerated()), id: \.offset) { _, pair in
                    Button { send(pair.0) } label: {
                        Circle().fill(Color(hex: pair.1)).frame(width: 46, height: 46)
                            .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pair.0.name)
                }
            }
            grid(l.ledOtherSignals)
        }
    }

    private func grid(_ signals: [IRSignal]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(signals) { s in
                RemoteKey(label: s.name, power: EmbedLinkCore.ButtonRole.of(s.name) == .power) { send(s) }
            }
        }
    }
}

struct RemoteKey: View {
    var label: String
    var power = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(.white)
                .background(power ? Color.elRed : Color.elCard2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
