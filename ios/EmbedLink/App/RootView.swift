import SwiftUI
import EmbedLinkCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(AgentController.self) private var agent
    /// Tabs opened at least once: kept alive (state, scroll, navigation) like a real tab bar does.
    @State private var visited: Set<AppModel.Tab> = [.home]
    @State private var keyboardUp = false

    var body: some View {
        @Bindable var model = model
        ZStack {
            ZStack {
                ForEach(AppModel.Tab.allCases, id: \.self) { tab in
                    if visited.contains(tab) {
                        tabRoot(tab)
                            .opacity(model.tab == tab ? 1 : 0)
                            .allowsHitTesting(model.tab == tab)
                            .accessibilityHidden(model.tab != tab)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !keyboardUp {
                    ElTabBar(selection: $model.tab, agentActive: agent.isAwake)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: model.tab, initial: true) { _, t in visited.insert(t) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }

            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast.text)
                        .font(Pix.font(15, .semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 70)
                        .padding(.horizontal, 24)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .id(toast.id)
            }

            if let alarm = model.alarm {
                AlarmOverlayView(alarm: alarm) { model.stopAlarm() }
                    .transition(.opacity)
                    .zIndex(10)
            }

            if let name = model.fallbackCall {
                CallScreen(name: name) { model.endFallbackCall() }
                    .transition(.move(edge: .bottom))
                    .zIndex(11)
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.toast)
        .animation(.easeOut(duration: 0.25), value: model.alarm)
        .animation(.easeOut(duration: 0.25), value: model.fallbackCall)
        .sheet(item: $model.pendingSave) { p in
            SaveSheet(pending: p)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: Binding(get: { model.devicePrompt }, set: { _ in })) { p in
            DevicePromptSheet(prompt: p)
        }
    }
}

extension RootView {
    @ViewBuilder
    func tabRoot(_ tab: AppModel.Tab) -> some View {
        switch tab {
        case .home: NavigationStack { HomeView() }
        case .remotes: NavigationStack { RemotesView() }
        case .finder: NavigationStack { FinderView() }
        case .wardrive: NavigationStack { WardriveView() }
        case .terminal: NavigationStack { TerminalView() }
        case .agent: NavigationStack { AgentView() }
        }
    }
}

/// Flashing red full-screen alarm (emulator `showAlarm`).
struct AlarmOverlayView: View {
    var alarm: AlarmOverlay
    var stop: () -> Void
    @State private var flash = false

    var body: some View {
        ZStack {
            (flash ? Color(hex: "#d70015") : Color(hex: "#ff3b30")).ignoresSafeArea()
            VStack(spacing: 10) {
                Text(alarm.sound == .voice ? "😱" : "📢").font(.system(size: 64))
                Text(alarm.title).font(Pix.font(30, .heavy)).multilineTextAlignment(.center)
                Text("\(alarm.subtitle) · silent mode bypassed")
                    .opacity(0.85)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 34)
                Button(action: stop) {
                    Text("I found it — stop")
                        .font(Pix.font(17, .semibold))
                        .foregroundStyle(Color(hex: "#d70015"))
                        .frame(width: 220)
                        .padding(.vertical, 14)
                        .background(Color.white, in: PixelFrame(step: 3))
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(24)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.35).repeatForever(autoreverses: true)) { flash = true }
        }
    }
}

/// In-app incoming call screen, used only when CallKit is unavailable.
struct CallScreen: View {
    var name: String
    var end: () -> Void
    @State private var accepted = false
    @State private var seconds = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "#2b3a4a"), Color(hex: "#0d1117")], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack {
                VStack(spacing: 4) {
                    Text(accepted ? String(format: "%02d:%02d", seconds / 60, seconds % 60) : "mobile")
                        .opacity(0.7)
                        .font(Pix.font(15))
                    Text(name).font(.system(size: 38))
                }
                .padding(.top, 80)
                Spacer()
                HStack {
                    callButton(color: Color(hex: "#ff3b30"), label: accepted ? "End" : "Decline", rotate: true, action: end)
                    if !accepted {
                        Spacer()
                        callButton(color: .elGreen, label: "Accept", rotate: false) { accepted = true }
                    }
                }
                .frame(maxWidth: accepted ? 72 : .infinity)
                .padding(.horizontal, 48)
                .padding(.bottom, 70)
            }
            .foregroundStyle(.white)
        }
        .onReceive(timer) { _ in if accepted { seconds += 1 } }
    }

    private func callButton(color: Color, label: String, rotate: Bool, action: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            Button(action: action) {
                Image(systemName: "phone.fill")
                    .font(.system(size: 30))
                    .rotationEffect(.degrees(rotate ? 135 : 0))
                    .frame(width: 72, height: 72)
                    .background(color, in: Circle())
            }
            .buttonStyle(.plain)
            Text(label).font(Pix.font(14))
        }
    }
}
