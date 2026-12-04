import SwiftUI
import EmbedLinkCore

@main
struct EmbedLinkApp: App {
    @State private var model: AppModel
    private let services: AppServices
    @Environment(\.scenePhase) private var scenePhase

    @MainActor
    init() {
        let services = AppServices()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let model = AppModel(services: services, storeRoot: docs)
        services.model = model
        self.services = services
        _model = State(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Color.elAccent)
                .onAppear { model.autoConnectIfNeeded() }
                .onOpenURL { url in importURL(url) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshLocalFiles() }
        }
    }

    /// "Open in EmbedLink" / share sheet: copy the file into the store.
    @MainActor
    private func importURL(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        model.importFile(name: url.lastPathComponent, data: data)
    }
}
