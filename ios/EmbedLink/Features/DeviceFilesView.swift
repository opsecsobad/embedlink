import SwiftUI
import UniformTypeIdentifiers
import EmbedLinkCore

// v0.6 device file manager: browse the T-Embed's storage, view/edit text, download to the iPhone,
// upload from it, delete. The replacement for the old WebUI file manager.
struct DeviceFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var openFile: RemoteFileInfo?
    @State private var shareURL: ShareURL?

    var body: some View {
        Page(title: "Device Files") {
            pathBar
            if model.fsLoading && model.fsEntries.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 24)
            } else if let e = model.fsError {
                Footnote("⚠️ \(e)")
            }
            entryRows
            Footnote("Browsing \(model.fsPath) on the T-Embed. Tap a text file to view or edit it; use ↓ to save any file to your iPhone.")
            SectionHeader("Captures")
            BigButton(title: "Pull latest handshake", color: .elGreen, systemImage: "antenna.radiowaves.left.and.right") {
                Task { if let url = await model.pullLatestHandshake() { shareURL = ShareURL(url: url) } }
            }.disabled(!model.isConnected)
            Footnote("Grabs the newest .pcap from BrucePCAP/handshakes and offers to save or share it.")
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { model.fsRefresh() } label: { Image(systemName: "arrow.clockwise") }
                Button { picking = true } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(!model.isConnected)
            }
        }
        .task(id: model.isConnected) { if model.isConnected, model.fsEntries.isEmpty { model.fsBrowse(AppModel.fsRoot) } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                model.fsUpload(name: url.lastPathComponent, data: data)
            }
        }
        .sheet(item: $openFile) { f in FileDetail(file: f) { shareURL = $0 } }
        .sheet(item: $shareURL) { s in ShareSheet(items: [s.url]) }
    }

    private var pathBar: some View {
        HStack(spacing: 10) {
            if model.fsPath.split(separator: "/").count > 1 {
                PillButton(title: "‹ Up") { model.fsUp() }
            }
            Text(model.fsPath).font(.footnote.monospaced()).foregroundStyle(Color.elMute).lineLimit(1).truncationMode(.head)
            Spacer()
            if model.fsLoading { ProgressView().scaleEffect(0.8) }
        }
        .padding(12)
        .background(Color.elCard, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var entryRows: some View {
        Rows {
            if model.fsEntries.isEmpty && !model.fsLoading {
                RowView(title: "Empty folder").foregroundStyle(Color.elMute)
            }
            ForEach(Array(model.fsEntries.enumerated()), id: \.offset) { i, e in
                if i > 0 { RowDivider() }
                Button {
                    if e.isDir { model.fsEnter(e.name) } else { openFile = e }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: e.isDir ? "folder.fill" : fileIcon(e.name))
                            .foregroundStyle(e.isDir ? Color.elAccent : Color.elMute)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.name).lineLimit(1)
                            if !e.isDir {
                                Text(byteString(e.size)).font(.caption).foregroundStyle(Color.elMute)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.elMute)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func fileIcon(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pcap", "cap": return "antenna.radiowaves.left.and.right"
        case "ir", "sub": return "dot.radiowaves.right"
        case "nfc", "rfid": return "wave.3.forward"
        case "js", "html", "json", "txt", "md", "csv", "log": return "doc.text"
        default: return "doc"
        }
    }

    private func byteString(_ n: Int) -> String {
        n < 1024 ? "\(n) B" : n < 1024 * 1024 ? String(format: "%.1f KB", Double(n) / 1024) : String(format: "%.1f MB", Double(n) / 1_048_576)
    }
}

/// Wraps a URL so it can drive `.sheet(item:)`.
struct ShareURL: Identifiable { let url: URL; var id: String { url.path } }

/// Open one file: view/edit if text, otherwise info; always download / delete.
private struct FileDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let file: RemoteFileInfo
    let onShare: (ShareURL) -> Void
    @State private var text: String?
    @State private var edited = ""
    @State private var loading = true
    @State private var saving = false
    @State private var confirmDelete = false

    private var isText: Bool { AppModel.isTextFile(file.name) }

    var body: some View {
        NavigationStack {
            Page(title: file.name) {
                if isText {
                    if loading {
                        HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 24)
                    } else {
                        SectionHeader("Contents — edit and Save writes back to the device")
                        TextEditor(text: $edited)
                            .font(.system(.footnote, design: .monospaced))
                            .frame(minHeight: 240)
                            .padding(8)
                            .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
                        PillButton(title: saving ? "Saving…" : "Save to device", accent: true) {
                            saving = true
                            Task { _ = await model.fsSaveText(file.name, edited); text = edited; saving = false }
                        }.disabled(saving || edited == text)
                    }
                } else {
                    Footnote("Binary file (\(file.size) bytes). Download it to your iPhone to open or share.")
                }
                SectionHeader("File")
                BigButton(title: "Download to iPhone", systemImage: "arrow.down.circle") {
                    Task { if let url = await model.fsDownload(file.name) { onShare(ShareURL(url: url)); dismiss() } }
                }.disabled(!model.isConnected)
                BigButton(title: "Delete from device", color: .elRed, secondary: true, systemImage: "trash") {
                    confirmDelete = true
                }.disabled(!model.isConnected)
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { if isText { edited = await model.fsReadText(file.name) ?? ""; text = edited; loading = false } }
            .alert("Delete \(file.name)?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { model.fsDelete(file.name); dismiss() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
