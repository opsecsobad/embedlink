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
        model.appVersion = SemVer(EmbedLinkProtocol.appVersion) // v0.14 Update compares against this
        self.services = services
        _model = State(initialValue: model)
        let agent = AgentController()
        agent.model = model
        _agent = State(initialValue: agent)
        Self.pixelAppearance()
    }

    /// v0.11 pixel look for the UIKit parts SwiftUI doesn't style: navigation bars and segmented controls.
    @MainActor
    private static func pixelAppearance() {
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(Pix.night)
        nav.shadowColor = .clear
        let cream = UIColor(Pix.cream)
        if let f = UIFont(name: "PixelifySans-SemiBold", size: 18) { nav.titleTextAttributes = [.font: f, .foregroundColor: cream] }
        if let f = UIFont(name: "PixelifySans-SemiBold", size: 34) { nav.largeTitleTextAttributes = [.font: f, .foregroundColor: cream] }
        if let f = UIFont(name: "PixelifySans-Regular", size: 17) {
            let b = UIBarButtonItemAppearance()
            b.normal.titleTextAttributes = [.font: f]
            nav.buttonAppearance = b
            nav.backButtonAppearance = b
        }
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        let seg = UISegmentedControl.appearance()
        seg.selectedSegmentTintColor = UIColor(Pix.ember)
        seg.backgroundColor = UIColor(Pix.dusk)
        if let f = UIFont(name: "PixelifySans-Regular", size: 14) {
            seg.setTitleTextAttributes([.font: f, .foregroundColor: cream], for: .normal)
            seg.setTitleTextAttributes([.font: f, .foregroundColor: UIColor(Pix.night)], for: .selected)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(agent)
                .preferredColorScheme(.dark)
                .tint(Color.elAccent)
                .font(Pix.font(17))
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
