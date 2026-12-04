import SwiftUI
import EmbedLinkCore

/// "Save capture" sheet (emulator `drawSheet`).
struct SaveSheet: View {
    @Environment(AppModel.self) private var model
    let pending: PendingSave
    @State private var name = ""
    @State private var location: StorageLocation = .both

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Save capture").font(.title3.weight(.bold)).padding(.bottom, 2)
            Text(pending.capture.meta).font(.footnote).foregroundStyle(Color.elMute).padding(.bottom, 12)
            TextField("Name", text: $name)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(Color.elCard2, in: RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 12)
            Text("Save to").font(.footnote).foregroundStyle(Color.elMute).padding(.horizontal, 2).padding(.bottom, 6)
            Seg(options: StorageLocation.segOptions, selection: location) { location = $0 }
                .padding(.bottom, 6)
            Text(hint).font(.footnote).foregroundStyle(Color.elMute).padding(.horizontal, 2).padding(.bottom, 14)
            HStack(spacing: 10) {
                BigButton(title: "Discard", secondary: true) { model.discardSave() }
                BigButton(title: "Save") { model.commitSave(name: name, location: location) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 22)
        .background(Color.elCard.ignoresSafeArea())
        .onAppear {
            name = pending.name
            location = pending.location == .sd ? .device : pending.location
        }
    }

    private var hint: String {
        switch location {
        case .device: return "Stored on LittleFS — works without your phone."
        case .phone: return "Stays on the iPhone. Sent to the T-Embed only when you use it."
        default: return "Phone copy + offline copy on LittleFS."
        }
    }
}
