import SwiftUI
import EmbedLinkCore

@main
struct EmbedLinkApp: App {
    @State private var model: AppModel
    @State private var agent: AgentController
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
        let agent = AgentController()
        agent.model = model
        _agent = State(initialValue: agent)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(agent)
                .preferredColorScheme(.dark)
                .tint(Color.elAccent)
                .onAppear { model.autoConnectIfNeeded() }
                .onOpenURL { url in importURL(url) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.refreshLocalFiles()
                agent.appBecameActive()
            }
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
