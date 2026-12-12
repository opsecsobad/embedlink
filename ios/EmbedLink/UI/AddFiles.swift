import SwiftUI
import UniformTypeIdentifiers
import EmbedLinkCore

/// "+" in the navigation bar that imports files from the Files app (iCloud Drive, On My iPhone, USB, …).
/// `kinds` limits what the screen accepts (nil = every supported kind); other files are skipped with a message.
struct AddFilesButton: ViewModifier {
    @Environment(AppModel.self) private var model
    let kinds: Set<FileKind>?
    @State private var picking = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { picking = true } label: {
                        Image(systemName: "plus.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .font(Pix.font(20))
                    }
                    .accessibilityLabel(label)
                }
            }
            // Flipper/Bruce extensions have no system types, so allow any file and filter by extension.
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                var files: [(name: String, data: Data)] = []
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let d = try? Data(contentsOf: url) { files.append((url.lastPathComponent, d)) }
                }
                if !files.isEmpty { model.importFiles(files, accept: kinds) }
            }
    }

    private var label: String {
        guard let kinds else { return "Add files" }
        return "Add " + kinds.map(\.extensionsText).sorted().joined(separator: ", ") + " files"
    }
}

extension View {
    /// Adds the "+" import button for these file kinds (nil = all).
    func addFilesButton(_ kinds: Set<FileKind>?) -> some View {
        modifier(AddFilesButton(kinds: kinds))
    }

    /// Adds the "+" only when there is something to accept.
    @ViewBuilder
    func addFilesButton(ifAny kinds: Set<FileKind>?) -> some View {
        if let kinds { addFilesButton(kinds) } else { self }
    }
}

/// Which files a Bruce app works with (its "+"); nil = no "+" on that app.
extension BruceApp {
    var acceptedKinds: Set<FileKind>? {
        switch name {
        case "IR": return [.ir]
        case "RF": return [.sub]
        case "RFID": return [.nfc]
        case "JS Interpreter": return [.js]
        case "Others", "BLE": return [.badusb]  // BadUSB / Bad BLE payloads
        case "Files": return Set(FileKind.allCases.filter { $0 != .other })
        default: return nil
        }
    }
}
