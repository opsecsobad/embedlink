import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import EmbedLinkCore

// v0.15 screens: Look & boot screen, NFC Card, USB Drop, Plugin store.

// MARK: - Look & boot screen

struct LookView: View {
    @Environment(AppModel.self) private var model
    @State private var custom = DeviceTheme.presets[0]
    @State private var photo: PhotosPickerItem?
    @State private var bootPreview: UIImage?
    @State private var bootJPEG: Data?
    @State private var sending = false

    private var current: DeviceTheme? { DeviceTheme.parse(model.deviceTheme) }

    var body: some View {
        Page(title: "Look") {
            SectionHeader("T-Embed theme")
            ThemePreview(theme: custom)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                ForEach(DeviceTheme.presets) { t in
                    Button {
                        custom = t
                        model.applyDeviceTheme(t)
                    } label: {
                        VStack(spacing: 6) {
                            HStack(spacing: 0) {
                                ForEach([t.bg, t.card, t.accent, t.text], id: \.self) { Color(hex: $0) }
                            }
                            .frame(height: 22)
                            .clipShape(PixelFrame(step: 2))
                            Text(t.name).font(Pix.font(13, current?.wire == t.wire ? .bold : .regular))
                                .foregroundStyle(current?.wire == t.wire ? Color.elAccent : Pix.cream)
                        }
                        .padding(8)
                        .background(Color.elCard, in: PixelFrame(step: 3))
                    }
                    .buttonStyle(.plain)
                }
            }
            Card {
                VStack(spacing: 8) {
                    colorRow("Background", \.bg)
                    colorRow("Cards", \.card)
                    colorRow("Text", \.text)
                    colorRow("Accent", \.accent)
                    colorRow("Muted", \.mute)
                    PillButton(title: "Send my colours", accent: true) {
                        var t = custom
                        t.name = "Custom"
                        model.applyDeviceTheme(t)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            Footnote("Themes switch the T-Embed to the pixel look and also colour Bruce's own screens.")

            SectionHeader("Boot screen")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    ZStack {
                        Color.black
                        if let bootPreview {
                            Image(uiImage: bootPreview).resizable().scaledToFill()
                        } else {
                            Text("Bruce").font(Pix.font(22, .bold)).foregroundStyle(Color(hex: custom.accent))
                        }
                    }
                    .aspectRatio(320.0 / 170.0, contentMode: .fit)
                    .clipShape(PixelFrame(step: 3))
                    HStack {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Text("Pick a photo").font(Pix.font(14, .semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Color.elCard2, in: PixelFrame(step: 2))
                        }
                        if bootJPEG != nil {
                            PillButton(title: sending ? "Sending…" : "Send to T-Embed", accent: true) {
                                guard let d = bootJPEG, !sending else { return }
                                sending = true
                                Task { _ = await model.uploadBootImage(d); sending = false }
                            }
                        }
                        Spacer()
                        PillButton(title: "Reset") {
                            bootPreview = nil
                            bootJPEG = nil
                            Task { await model.removeBootImage() }
                        }
                    }
                }
            }
            Footnote("Cropped to the T-Embed's 320 × 170 screen and shown while it starts (not with Instant boot on).")
        }
        .task {
            await model.loadDeviceTheme()
            if let t = current { custom = t }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                guard let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) else { return }
                let out = BootImage.make(img)
                bootPreview = out.image
                bootJPEG = out.jpeg
            }
        }
    }

    private func colorRow(_ title: String, _ kp: WritableKeyPath<DeviceTheme, String>) -> some View {
        ColorPicker(selection: Binding(get: { Color(hex: custom[keyPath: kp]) }, set: { custom[keyPath: kp] = $0.hexString }),
                    supportsOpacity: false) {
            Text(title).font(Pix.font(15))
        }
    }
}

/// The T-Embed's list menu drawn with a theme (what the device will look like).
struct ThemePreview: View {
    var theme: DeviceTheme
    var body: some View {
        let items = ["WiFi", "BLE", "RF", "RFID", "iPhone"]
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("EmbedLink").foregroundStyle(Color(hex: theme.accent))
                Spacer()
                Text("87%").foregroundStyle(Color(hex: theme.text))
            }
            .font(Pix.font(12, .bold))
            ForEach(Array(items.enumerated()), id: \.offset) { i, n in
                Text(n)
                    .font(Pix.font(14))
                    .foregroundStyle(i == 2 ? Color(hex: theme.accent) : Color(hex: i == 4 ? theme.mute : theme.text))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(i == 2 ? Color(hex: theme.card) : .clear, in: PixelFrame(step: 2))
            }
        }
        .padding(10)
        .aspectRatio(320.0 / 170.0, contentMode: .fit)
        .background(Color(hex: theme.bg), in: PixelFrame(step: 3))
    }
}

enum BootImage {
    /// Aspect-fill crop to 320 × 170 and a baseline JPEG (what Bruce's decoder reads).
    static func make(_ src: UIImage) -> (image: UIImage, jpeg: Data?) {
        let size = CGSize(width: 320, height: 170)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            let s = max(size.width / src.size.width, size.height / src.size.height)
            let w = src.size.width * s, h = src.size.height * s
            src.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
        return (img, img.jpegData(compressionQuality: 0.85))
    }
}

extension Color {
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let c = { (v: CGFloat) in Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }
}

// MARK: - NFC Card

struct NFCShareView: View {
    @Environment(AppModel.self) private var model
    @State private var card = NFCShareCard()
    @State private var background = false
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        Page(title: "NFC Card") {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your T-Embed becomes an NFC tag: tap a phone on it and it opens your link, text or contact.")
                        .font(Pix.font(14)).foregroundStyle(Color.elMute)
                    Text("Shared \(model.nfcCard.reads)× · \(background ? (model.nfcCard.armed ? "waiting in the background" : "background on") : "on the T-Embed: RFID › Upgraded NFC/RFID › NFC Card")")
                        .font(Pix.font(13)).foregroundStyle(background ? Color.elGreen : Color.elMute)
                }
            }
            Picker("Kind", selection: $card.kind) {
                Text("Link").tag(NFCShareCard.Kind.url)
                Text("Text").tag(NFCShareCard.Kind.text)
                Text("Contact").tag(NFCShareCard.Kind.vcard)
            }
            .pickerStyle(.segmented)
            Card {
                VStack(spacing: 10) {
                    switch card.kind {
                    case .url: field("https://instagram.com/you", $card.url, .URL)
                    case .text: field("Text", $card.text, .default)
                    case .vcard:
                        field("Name", $card.name, .default)
                        field("Phone", $card.phone, .phonePad)
                        field("Email", $card.email, .emailAddress)
                        field("Company", $card.org, .default)
                        field("Website", $card.site, .URL)
                    }
                    HStack {
                        Text("\(card.ndefBytes) / \(NFCShareCard.maxBytes) bytes")
                            .font(Pix.font(12)).foregroundStyle(card.ndefBytes > NFCShareCard.maxBytes ? Color.elRed : Color.elMute)
                        Spacer()
                    }
                }
            }
            Card {
                Toggle(isOn: $background) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Background").font(Pix.font(15))
                        Text("Readable while you're in Bruce's menus (pauses inside RFID, Others and JS). Costs some battery.")
                            .font(Pix.font(12)).foregroundStyle(Color.elMute)
                    }
                }
                .tint(Color.elAccent)
            }
            if let error { Text(error).font(Pix.font(13)).foregroundStyle(Color.elRed) }
            PillButton(title: saving ? "Saving…" : "Save to T-Embed", accent: true) {
                saving = true
                Task {
                    error = await model.saveNFCCard(card, background: background)
                    saving = false
                    if error == nil { model.showToast("NFC card saved on the T-Embed") }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

            if let s = model.lastCardScan {
                SectionHeader("Last card scanned on the T-Embed")
                Card {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.type).font(Pix.font(17, .bold))
                        kv("Frequency", "\(s.freq) · \(s.rate)")
                        kv("Standard", s.std)
                        kv("UID", s.uid)
                        if let a = s.atqa, let k = s.sak { kv("ATQA / SAK", "\(a) / \(k)") }
                        if let ats = s.ats { kv("ATS", ats) }
                        if let e = s.extra { kv("", e) }
                        Text(s.advice).font(Pix.font(13)).foregroundStyle(Color.elAccent).padding(.top, 4)
                    }
                }
            }
            Footnote("Card analyzer and Read card are on the T-Embed: RFID › Upgraded NFC/RFID. The PN532 reads 13.56 MHz cards only.")
        }
        .task {
            await model.loadNFCCard()
            card = model.nfcCard.card
            background = model.nfcCard.background
        }
    }

    private func field(_ title: String, _ text: Binding<String>, _ kb: UIKeyboardType) -> some View {
        TextField(title, text: text)
            .keyboardType(kb)
            .textInputAutocapitalization(kb == .default ? .sentences : .never)
            .autocorrectionDisabled(kb != .default)
            .font(Pix.font(16))
            .padding(10)
            .background(Color.elCard2, in: PixelFrame(step: 2))
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(Pix.font(13)).foregroundStyle(Color.elMute).frame(width: 90, alignment: .leading)
            Text(v).font(Pix.font(13).monospaced()).textSelection(.enabled)
        }
    }
}

// MARK: - USB Drop

struct USBDropView: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        let d = model.usbDrop
        Page(title: "USB Drop") {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Label(d.mounted ? "A computer has the EMBEDLINK drive open" : d.on ? "Drive on: plug the T-Embed into a computer" : "Drive off",
                          systemImage: d.mounted ? "externaldrive.fill.badge.checkmark" : "externaldrive")
                        .font(Pix.font(16, .semibold)).foregroundStyle(d.mounted ? Color.elGreen : Pix.cream)
                    Text("Files you send here show up on the computer as a USB stick named EMBEDLINK. No app or driver needed.")
                        .font(Pix.font(13)).foregroundStyle(Color.elMute)
                    if let e = d.error { Text(e).font(Pix.font(13)).foregroundStyle(Color.elRed) }
                    if !d.on {
                        PillButton(title: "Turn the drive on", accent: true) { Task { await model.openDrop() } }
                    }
                }
            }
            HStack {
                PillButton(title: "Add files", accent: true) { picking = true }
                PhotosPicker(selection: $photos, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) {
                    Text("Add photos").font(Pix.font(14, .semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.elCard2, in: PixelFrame(step: 2))
                }
                Spacer()
                if !d.files.isEmpty { PillButton(title: "Clear") { Task { await model.clearDrop() } } }
            }
            if let s = d.sending {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sending \(s)…").font(Pix.font(14))
                        ProgressView(value: d.progress).tint(Color.elAccent)
                    }
                }
            }
            if d.files.isEmpty {
                Footnote("No files on the drive yet.")
            } else {
                Rows {
                    ForEach(d.files) { f in
                        HStack {
                            Image(systemName: "doc").foregroundStyle(Color.elAccent)
                            Text(f.name).font(Pix.font(15)).lineLimit(1)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file))
                                .font(Pix.font(13)).foregroundStyle(Color.elMute)
                            Button { Task { await model.removeFromDrop(f.name) } } label: {
                                Image(systemName: "trash").foregroundStyle(Color.elRed)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        if f.id != d.files.last?.id { RowDivider() }
                    }
                }
            }
            Footnote("Up to 4 MB per file, \(ByteCountFormatter.string(fromByteCount: Int64(d.free), countStyle: .file)) free. The computer sees the drive as read-only. The USB port can't be the iPhone cable link at the same time; turning the drive on after another USB feature needs a restart.")
        }
        .task { await model.refreshDrop() }
        .refreshable { await model.refreshDrop() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    let data = try? Data(contentsOf: url)
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    if let data { await model.sendToDrop(name: url.lastPathComponent, data: data) }
                }
            }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for (i, item) in items.enumerated() {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                    let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    await model.sendToDrop(name: "Photo_\(Int(Date().timeIntervalSince1970))_\(i + 1).\(ext)", data: data)
                }
                photos = []
            }
        }
    }
}

// MARK: - Plugin store

struct PluginStoreView: View {
    @Environment(AppModel.self) private var model
    @State private var source: PluginSource?
    @State private var scripts: [PluginScript] = []
    @State private var loading = false
    @State private var preview: ScriptPreview?
    @State private var adding = false
    @State private var newSource = ""

    var body: some View {
        Page(title: "Plugin store") {
            Footnote("Bruce JS scripts from GitHub folders you choose. Read a script before installing it: it runs with full access to the T-Embed.")
            if !model.installedScripts.isEmpty {
                SectionHeader("On the T-Embed")
                Rows {
                    ForEach(model.installedScripts, id: \.self) { n in
                        HStack {
                            Text(n).font(Pix.font(15)).lineLimit(1)
                            Spacer()
                            PillButton(title: "Run", accent: true) { Task { await model.runScript(n) } }
                            Button { Task { await model.removeScript(n) } } label: { Image(systemName: "trash").foregroundStyle(Color.elRed) }
                                .buttonStyle(.plain)
                        }
                        .padding(12)
                        if n != model.installedScripts.last { RowDivider() }
                    }
                }
            }
            SectionHeader("Sources")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(model.pluginSources) { s in
                        Button { select(s) } label: {
                            Text(s == .bruceOfficial ? "Bruce official" : "\(s.owner)/\(s.repo)")
                                .font(Pix.font(13, .semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                                .foregroundStyle(source == s ? Color.elAccent : Pix.cream)
                                .background(source == s ? Color.elAccent.opacity(0.18) : Color.elCard, in: PixelFrame(step: 2))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Remove", role: .destructive) { model.removePluginSource(s) } }
                    }
                    PillButton(title: "+ Add") { adding = true }
                }
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
            if !scripts.isEmpty {
                Rows {
                    ForEach(scripts) { s in
                        Button { open(s) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).font(Pix.font(15))
                                    Text("\(s.name) · \(ByteCountFormatter.string(fromByteCount: Int64(s.size), countStyle: .file))")
                                        .font(Pix.font(12)).foregroundStyle(Color.elMute)
                                }
                                Spacer()
                                if model.installedScripts.contains(s.name) { Image(systemName: "checkmark").foregroundStyle(Color.elGreen) }
                                Image(systemName: "chevron.right").foregroundStyle(Color.elMute)
                            }
                            .padding(12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if s.id != scripts.last?.id { RowDivider() }
                    }
                }
            }
        }
        .task {
            await model.refreshInstalledScripts()
            if source == nil, let first = model.pluginSources.first { select(first) }
        }
        .sheet(item: $preview) { p in ScriptPreviewSheet(preview: p) }
        .alert("Add a GitHub folder", isPresented: $adding) {
            TextField("owner/repo/folder", text: $newSource)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Add") {
                if model.addPluginSource(newSource), let s = PluginSource.parse(newSource) { select(s) }
                else { model.showToast("Use owner/repo/folder or a github.com link") }
                newSource = ""
            }
            Button("Cancel", role: .cancel) { newSource = "" }
        }
    }

    private func select(_ s: PluginSource) {
        source = s
        scripts = []
        loading = true
        Task {
            scripts = await model.loadPlugins(from: s)
            loading = false
        }
    }

    private func open(_ s: PluginScript) {
        Task {
            let text = await model.fetchScript(s)
            preview = ScriptPreview(script: s, text: text ?? "// couldn't download \(s.name)")
        }
    }
}

struct ScriptPreview: Identifiable {
    var id: String { script.id }
    var script: PluginScript
    var text: String
}

struct ScriptPreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var preview: ScriptPreview
    @State private var installing = false

    var body: some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                Text(preview.text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.elBG)
            .navigationTitle(preview.script.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(installing ? "Installing…" : "Install") {
                        installing = true
                        Task {
                            let ok = await model.installScript(name: preview.script.name, source: preview.text)
                            installing = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(installing || preview.text.hasPrefix("// couldn't"))
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
