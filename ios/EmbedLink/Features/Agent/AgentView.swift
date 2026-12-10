import SwiftUI
import EmbedLinkCore

enum AgentPalette {
    static let pink = Color(hex: "#ff8fb1")
    static let peach = Color(hex: "#ffb36b")
    static let sky = Color(hex: "#5ac8fa")
    static let lilac = Color(hex: "#c79bff")
    static let ink = Color(hex: "#0d0b14")
    static let gradient = LinearGradient(colors: [Color.elAccent, pink, lilac], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Agent tab: Claude Code in the embedded Debian, driving the T-Embed through `lilygo`.
struct AgentView: View {
    @Environment(AppModel.self) private var model
    @Environment(AgentController.self) private var agent
    @State private var editingClaudeMD = false
    @State private var copied: String?

    var body: some View {
        ZStack {
            if agent.fullScreen && agent.state == .running {
                AgentTerminalScreen()
                    .transition(.move(edge: .bottom))
            } else {
                landing
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: agent.fullScreen)
        .toolbar(agent.fullScreen ? .hidden : .visible, for: .navigationBar)
        .sheet(isPresented: $editingClaudeMD) { ClaudeMDEditor() }
    }

    // MARK: landing

    private var landing: some View {
        ScrollView {
            VStack(spacing: 16) {
                hero
                if case .failed(let why) = agent.state { failedCard(why) }
                promptIdeas
                claudeMDCard
                howItWorks
                if !model.agentLog.isEmpty { recentCommands }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(
            ZStack {
                Color.elBG
                RadialGradient(colors: [AgentPalette.lilac.opacity(0.22), .clear], center: .topLeading, startRadius: 10, endRadius: 380)
                RadialGradient(colors: [Color.elAccent.opacity(0.16), .clear], center: .topTrailing, startRadius: 10, endRadius: 320)
            }
            .ignoresSafeArea()
        )
        .navigationTitle("Agent")
    }

    private var hero: some View {
        VStack(spacing: 14) {
            AgentMascot(mood: agent.state == .preparing ? .thinking : agent.state == .running ? .happy : .idle)
                .frame(width: 132, height: 132)
                .padding(.top, 8)
            VStack(spacing: 4) {
                Text(agent.state == .preparing ? "Waking up…" : agent.state == .running ? "I'm awake!" : "Hi! I'm your T-Embed agent")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text("Claude Code in a tiny Debian sandbox on your iPhone. Ask in plain words, it drives the LilyGO for you.")
                    .font(.subheadline)
                    .foregroundStyle(Color.elMute)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                StatusPill(on: model.isConnected, onText: "T-Embed linked", offText: "T-Embed offline", icon: "antenna.radiowaves.left.and.right")
                StatusPill(on: agent.debianInstalled || agent.state == .running, onText: "Debian ready", offText: "First start unpacks", icon: "shippingbox.fill")
            }
            startButton
            if agent.state == .preparing { PreparingNote(firstStart: !agent.debianInstalled, since: agent.startedAt ?? Date()) }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(AgentPalette.gradient.opacity(0.55), lineWidth: 1))
        .padding(.top, 6)
    }

    private var startButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            agent.start()
        } label: {
            HStack(spacing: 8) {
                if agent.state == .preparing {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: agent.state == .running ? "terminal.fill" : "sparkles")
                }
                Text(agent.state == .running ? "Open Claude" : agent.state == .preparing ? "Starting…" : "Start")
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(AgentPalette.gradient, in: Capsule())
            .shadow(color: Color.elAccent.opacity(0.45), radius: 14, y: 6)
        }
        .buttonStyle(SquishStyle())
        .disabled(agent.state == .preparing || !agent.canRun)
        .opacity(agent.canRun ? 1 : 0.5)
    }

    private func failedCard(_ why: String) -> some View {
        Card {
            Label("Couldn't start", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Color.elYellow)
            Text(why).font(.subheadline).foregroundStyle(Color.elMute).padding(.top, 4)
        }
    }

    private struct Idea: Identifiable {
        var icon: String
        var text: String
        var id: String { text }
    }

    private static let ideas: [Idea] = [
        Idea(icon: "figure.walk", text: "Start wardriving and tell me what you find every few minutes"),
        Idea(icon: "wifi", text: "Scan nearby Wi-Fi and summarize the security of each network"),
        Idea(icon: "rainbow", text: "Make my LED ring rainbow, then play a happy beep"),
        Idea(icon: "tv", text: "List my IR remotes and turn the TV off"),
        Idea(icon: "doc.text.magnifyingglass", text: "Look through my wardrive CSVs and find open networks I saw more than once"),
    ]

    private var promptIdeas: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Try asking", trailing: copied == nil ? "tap to copy" : "copied ✓")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Self.ideas) { idea in
                        let icon = idea.icon, text = idea.text
                        Button {
                            UIPasteboard.general.string = text
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            copied = text
                            Task { try? await Task.sleep(nanoseconds: 1_800_000_000); if copied == text { copied = nil } }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: icon).font(.title3).foregroundStyle(AgentPalette.gradient)
                                Text(text).font(.footnote).foregroundStyle(.white).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .frame(width: 168, height: 112, alignment: .topLeading)
                            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(copied == text ? Color.elGreen : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(SquishStyle())
                    }
                }
            }
        }
    }

    private var claudeMDCard: some View {
        Button { editingClaudeMD = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.richtext.fill")
                    .font(.title2)
                    .foregroundStyle(Color.elAccent)
                    .frame(width: 44, height: 44)
                    .background(Color.elAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("CLAUDE.md").font(.headline).foregroundStyle(.white)
                    Text("The agent's instructions: how to use the T-Embed with lilygo. Make it yours.")
                        .font(.footnote).foregroundStyle(Color.elMute).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Color.elMute)
            }
            .padding(14)
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(SquishStyle())
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("How it works")
            VStack(spacing: 0) {
                InfoRow(icon: "lock.shield.fill", tint: AgentPalette.sky, title: "Sandboxed",
                        text: "A Debian that lives inside EmbedLink. It only sees its own files and your LilyGO library (~/workspace/lilygo-files).")
                RowDivider()
                InfoRow(icon: "antenna.radiowaves.left.and.right", tint: Color.elAccent, title: "lilygo commands",
                        text: "Claude runs `lilygo wardrive start`, `lilygo ir send …` and friends; EmbedLink passes them to the T-Embed.")
                RowDivider()
                InfoRow(icon: "person.crop.circle.badge.checkmark", tint: AgentPalette.pink, title: "Your Claude account",
                        text: "First start: pick a theme, then log in. Tap the link, sign in in Safari, paste the code back (📋 button).")
                RowDivider()
                InfoRow(icon: "tortoise.fill", tint: AgentPalette.lilac, title: "Patient little friend",
                        text: "Linux runs in an emulator here, so Claude starts slowly. Keep EmbedLink open while it works.")
            }
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var recentCommands: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("What the agent did")
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.agentLog.prefix(8)) { l in AgentLogBubble(line: l) }
            }
        }
    }
}

// MARK: - Full-screen terminal

struct AgentTerminalScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AgentController.self) private var agent

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AgentMascot(mood: .happy).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Agent").font(.subheadline.weight(.bold))
                    HStack(spacing: 4) {
                        Circle().fill(model.isConnected ? Color.elGreen : Color.elMute).frame(width: 6, height: 6)
                        Text(model.isConnected ? "T-Embed linked" : "T-Embed offline").font(.caption2).foregroundStyle(Color.elMute)
                    }
                }
                Spacer(minLength: 6)
                if let last = model.agentLog.first {
                    AgentLogBubble(line: last, compact: true)
                        .transition(.scale.combined(with: .opacity))
                        .id(last.id)
                }
                Button {
                    agent.minimize()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Minimize")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AgentPalette.ink)
            .overlay(alignment: .bottom) { Rectangle().fill(AgentPalette.gradient).frame(height: 1).opacity(0.6) }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: model.agentLog.first?.id)

            LinuxTerminal()
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .background(AgentPalette.ink.ignoresSafeArea())
        .foregroundStyle(.white)
    }
}

/// Hosts LinuxKit's terminal view controller (one instance for the app's lifetime).
struct LinuxTerminal: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let container = UIViewController()
        container.view.backgroundColor = UIColor(red: 0x0d / 255, green: 0x0b / 255, blue: 0x14 / 255, alpha: 1)
        let term = LKHost.shared.terminalViewController()
        if term.parent != nil {
            term.willMove(toParent: nil)
            term.view.removeFromSuperview()
            term.removeFromParent()
        }
        container.addChild(term)
        term.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(term.view)
        NSLayoutConstraint.activate([
            term.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            term.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            term.view.topAnchor.constraint(equalTo: container.view.topAnchor),
            term.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
        ])
        term.didMove(toParent: container)
        return container
    }

    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}

// MARK: - CLAUDE.md editor

struct ClaudeMDEditor: View {
    @Environment(AgentController.self) private var agent
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
                .background(AgentPalette.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .navigationTitle("CLAUDE.md")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            try? Data(text.utf8).write(to: agent.claudeMDURL, options: .atomic)
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Reset to default", role: .destructive) { confirmReset = true }
                    }
                }
                .confirmationDialog("Replace your CLAUDE.md with the default?", isPresented: $confirmReset, titleVisibility: .visible) {
                    Button("Reset", role: .destructive) {
                        agent.resetClaudeMD()
                        load()
                    }
                }
        }
        .onAppear(perform: load)
        .preferredColorScheme(.dark)
    }

    private func load() {
        AgentWorkspace.installClaudeMD(in: agent.docs)
        text = (try? String(contentsOf: agent.claudeMDURL, encoding: .utf8)) ?? AgentWorkspace.defaultClaudeMD
    }
}

// MARK: - Small pieces

struct AgentMascot: View {
    enum Mood { case idle, thinking, happy }
    var mood: Mood
    @State private var bob = false
    @State private var blink = false
    @State private var spin = 0.0

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                // antenna
                Capsule().fill(Color.white.opacity(0.85)).frame(width: s * 0.035, height: s * 0.16).offset(y: -s * 0.40)
                Circle()
                    .fill(mood == .thinking ? AgentPalette.sky : Color.elAccent)
                    .frame(width: s * 0.12, height: s * 0.12)
                    .shadow(color: (mood == .thinking ? AgentPalette.sky : Color.elAccent).opacity(0.9), radius: s * 0.06)
                    .offset(y: -s * 0.48)
                    .scaleEffect(bob ? 1.12 : 0.92, anchor: .center)
                // head
                RoundedRectangle(cornerRadius: s * 0.26, style: .continuous)
                    .fill(AgentPalette.gradient)
                    .frame(width: s * 0.82, height: s * 0.66)
                    .shadow(color: AgentPalette.pink.opacity(0.45), radius: s * 0.08, y: s * 0.04)
                // face plate
                RoundedRectangle(cornerRadius: s * 0.2, style: .continuous)
                    .fill(AgentPalette.ink)
                    .frame(width: s * 0.64, height: s * 0.44)
                HStack(spacing: s * 0.17) {
                    eye(s)
                    eye(s)
                }
                .offset(y: -s * 0.04)
                // smile / thinking dots
                Group {
                    if mood == .thinking {
                        HStack(spacing: s * 0.04) {
                            ForEach(0..<3) { i in
                                Circle().fill(Color.white.opacity(0.8)).frame(width: s * 0.045)
                                    .opacity(Int(spin) % 3 == i ? 1 : 0.35)
                            }
                        }
                    } else {
                        Capsule()
                            .trim(from: 0.5, to: 1)
                            .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: s * 0.03, lineCap: .round))
                            .frame(width: s * (mood == .happy ? 0.22 : 0.16), height: s * 0.12)
                            .rotationEffect(.degrees(180))
                    }
                }
                .offset(y: s * 0.11)
                // cheeks
                HStack(spacing: s * 0.42) {
                    Circle().fill(AgentPalette.pink.opacity(0.55)).frame(width: s * 0.08)
                    Circle().fill(AgentPalette.pink.opacity(0.55)).frame(width: s * 0.08)
                }
                .offset(y: s * 0.06)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .offset(y: bob ? -s * 0.03 : s * 0.03)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { bob = true }
        }
        .task(id: mood) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: mood == .thinking ? 350_000_000 : UInt64.random(in: 2_200_000_000...4_200_000_000))
                if mood == .thinking {
                    spin += 1
                } else {
                    withAnimation(.easeInOut(duration: 0.08)) { blink = true }
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    withAnimation(.easeInOut(duration: 0.1)) { blink = false }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func eye(_ s: CGFloat) -> some View {
        Capsule()
            .fill(mood == .thinking ? AgentPalette.sky : Color.white)
            .frame(width: s * 0.09, height: blink ? s * 0.015 : s * (mood == .happy ? 0.1 : 0.13))
    }
}

struct StatusPill: View {
    var on: Bool
    var onText: String
    var offText: String
    var icon: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2)
            Text(on ? onText : offText).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(on ? Color.elGreen : Color.elMute)
        .background((on ? Color.elGreen : Color.elMute).opacity(0.14), in: Capsule())
    }
}

struct PreparingNote: View {
    var firstStart: Bool
    var since: Date
    private static let steps = ["Unpacking Debian", "Teaching it about your T-Embed", "Brewing some tea", "Waking up Claude Code", "Almost there"]

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            let t = Int(ctx.date.timeIntervalSince(since))
            VStack(spacing: 4) {
                Text("\(Self.steps[min(Self.steps.count - 1, t / 12)])… \(t)s")
                    .font(.footnote.monospacedDigit().weight(.semibold))
                    .foregroundStyle(AgentPalette.sky)
                Text(firstStart ? "First start unpacks Debian + Claude Code (a few minutes). Later starts take seconds." : "Booting Debian…")
                    .font(.caption)
                    .foregroundStyle(Color.elMute)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

struct AgentLogBubble: View {
    var line: AgentLogLine
    var compact = false
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: line.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(line.ok ? Color.elGreen : Color.elRed)
                .font(.caption)
            Text("lilygo \(line.command)")
                .font(.system(size: compact ? 11 : 12, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
            if !compact {
                Spacer(minLength: 0)
                Text(line.date, style: .time).font(.caption2).foregroundStyle(Color.elMute)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 5 : 8)
        .frame(maxWidth: compact ? 170 : .infinity, alignment: .leading)
        .background(Color.white.opacity(compact ? 0.08 : 0.06), in: Capsule())
    }
}

struct InfoRow: View {
    var icon: String
    var tint: Color
    var title: String
    var text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(Color.elMute)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }
}

struct SectionTitle: View {
    var title: String
    var trailing: String?
    init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }
    var body: some View {
        HStack {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(Color.elMute)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(Color.elMute) }
        }
        .padding(.horizontal, 4)
    }
}

struct SquishStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
