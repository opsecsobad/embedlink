import SwiftUI
import UIKit
import EmbedLinkCore

// Agent tab: a pixel habitat where a small Claude creature lives next to a tiny T-Embed. Claude itself runs headless
// (Remote Control, see AgentController); this page wakes it up, signs it in and sends you to the Claude app.

enum Pix {
    static let night = Color(hex: "#1a1433")     // page
    static let dusk = Color(hex: "#2d2459")      // habitat window, bubble, fields
    static let ember = Color(hex: "#ff7a1a")     // the creature, primary button (EmbedLink orange)
    static let emberDeep = Color(hex: "#c2500f")
    static let cream = Color(hex: "#ffe9c9")     // text, the starburst
    static let mint = Color(hex: "#74f0b8")      // on / ok
    static let rose = Color(hex: "#ff8aa8")      // cheeks, problems
    static let haze = Color(hex: "#9a90c9")      // secondary text, sleeping things
    static let ink = Color(hex: "#120d24")       // eyes, outlines
    static let shell = Color(hex: "#3a3355")     // the tiny T-Embed
    static let shellEdge = Color(hex: "#4b4370")
    static let knob = Color(hex: "#6a628f")
    static let screenOn = Color(hex: "#2b6f8f")
    static let screenText = Color(hex: "#5ac8fa")

    /// Pixelify Sans (bundled, SIL OFL); falls back to the system font if it didn't load.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Pixelify Sans", size: size).weight(weight)
    }
}

struct AgentView: View {
    @Environment(AppModel.self) private var model
    @Environment(AgentController.self) private var agent
    @Environment(\.openURL) private var openURL
    @State private var code = ""
    @State private var showRules = false
    @State private var copied = false
    @State private var showTerminal = false
    @State private var showLog = false
    @FocusState private var codeFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Claude")
                    .font(Pix.font(34, .bold))
                    .foregroundStyle(Pix.cream)
                    .accessibilityAddTraits(.isHeader)

                Habitat(mood: mood, deviceLinked: model.isConnected)
                    .accessibilityElement()
                    .accessibilityLabel(habitatLabel)

                SpeechBubble {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(line).font(Pix.font(17)).foregroundStyle(Pix.cream)
                        if let hint { Text(hint).font(Pix.font(15)).foregroundStyle(Pix.rose) }
                        if waiting, let since = agent.startedAt {
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text(elapsed(since, ctx.date)).font(Pix.font(14)).foregroundStyle(Pix.haze).monospacedDigit()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                actions

                HStack(spacing: 12) {
                    Button("Terminal") { showTerminal = true }
                        .buttonStyle(PixelButtonStyle(kind: .quiet))
                        .disabled(!agent.terminalReady)
                    Button("Log") { showLog = true }
                        .buttonStyle(PixelButtonStyle(kind: .quiet))
                }
                if !agent.terminalReady {
                    Text("The terminal opens once Debian is running. Log works any time.")
                        .font(Pix.font(13)).foregroundStyle(Pix.haze)
                }

                deviceLog
                    .padding(.top, 10)

                Button { showRules = true } label: {
                    HStack {
                        Text("Rules Claude follows").font(Pix.font(16))
                        Spacer()
                        Text("CLAUDE.md").font(Pix.font(14)).foregroundStyle(Pix.haze)
                    }
                    .foregroundStyle(Pix.cream)
                    .padding(14)
                    .overlay(PixelFrame(step: 3).stroke(Pix.dusk, lineWidth: 3))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Pix.night.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showRules) { ClaudeMDEditor() }
        .sheet(isPresented: $showLog) { AgentLogSheet() }
        .fullScreenCover(isPresented: $showTerminal) { AgentTerminalScreen() }
        .preferredColorScheme(.dark)
    }

    // MARK: State → creature, words, buttons

    private var mood: Habitat.Mood {
        switch agent.phase {
        case .asleep: .asleep
        case .booting, .starting, .checking: .busy
        case .login: .puzzled
        case .running: .happy
        case .failed: .dizzy
        }
    }

    private var waiting: Bool {
        switch agent.phase {
        case .booting, .starting, .checking: true
        default: false
        }
    }

    private var line: String {
        switch agent.phase {
        case .asleep:
            guard agent.canRun else { return "This build of EmbedLink doesn't include my Debian, so I can't wake up." }
            return agent.firstStart
                ? "Zzz… Wake me up and I'll show up in your Claude app, ready to drive the T-Embed. The first wake-up unpacks my Debian and takes a few minutes."
                : "Zzz… Wake me up and I'll show up in your Claude app, ready to drive the T-Embed."
        case .booting:
            return agent.firstStart ? "Unpacking my little Debian. It's only this slow the first time." : "Booting up…"
        case .starting(let msg): return msg
        case .login: return "I need to sign in to your Claude account once."
        case .checking: return "Checking the code…"
        case .running:
            return "I'm awake. Open the Claude app and pick “\(AgentController.sessionName)”. I keep running while EmbedLink is in the background."
        case .failed(let msg): return msg
        }
    }

    private var hint: String? {
        if case .login(_, let h) = agent.phase, !h.isEmpty { return h }
        if case .running = agent.phase, !model.isConnected { return "The T-Embed isn't linked. Wake it up, or ask me to connect." }
        return nil
    }

    private var habitatLabel: String {
        let device = model.isConnected ? "T-Embed linked" : "T-Embed not linked"
        switch agent.phase {
        case .asleep: return "Claude is asleep. \(device)."
        case .running: return "Claude is awake. \(device)."
        case .failed: return "Claude ran into a problem. \(device)."
        default: return "Claude is getting ready. \(device)."
        }
    }

    @ViewBuilder private var actions: some View {
        switch agent.phase {
        case .asleep:
            Button("Wake up") { agent.start() }
                .buttonStyle(PixelButtonStyle())
                .disabled(!agent.canRun)
        case .failed:
            Button("Try again") { agent.start() }.buttonStyle(PixelButtonStyle())
        case .booting, .starting, .checking:
            VStack(spacing: 12) {
                AgentProgressView()
                Button("Put back to sleep") { agent.stop() }.buttonStyle(PixelButtonStyle(kind: .text))
            }
        case .login(let url, _):
            VStack(alignment: .leading, spacing: 14) {
                LoginStep(number: 1, text: "Sign in on Claude's page, then copy the code it shows you.")
                Button("Open sign-in page") { if let url { openURL(url) } }
                    .buttonStyle(PixelButtonStyle())
                    .disabled(url == nil)
                LoginStep(number: 2, text: "Paste the code here.")
                TextField("", text: $code, prompt: Text("Code from the sign-in page").foregroundStyle(Pix.haze))
                    .font(Pix.font(17))
                    .foregroundStyle(Pix.cream)
                    .tint(Pix.ember)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($codeFocused)
                    .submitLabel(.go)
                    .onSubmit(sendCode)
                    .padding(14)
                    .background(PixelFrame(step: 3).fill(Pix.dusk))
                    .overlay(PixelFrame(step: 3).stroke(codeFocused ? Pix.ember : Pix.haze.opacity(0.5), lineWidth: 2))
                HStack(spacing: 12) {
                    Button("Paste") { code = UIPasteboard.general.string ?? code }
                        .buttonStyle(PixelButtonStyle(kind: .quiet))
                    Button("Sign in", action: sendCode)
                        .buttonStyle(PixelButtonStyle())
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Button("Put back to sleep") { agent.stop() }.buttonStyle(PixelButtonStyle(kind: .text))
            }
        case .running(let link):
            VStack(spacing: 12) {
                Button("Open Claude app") { openURL(link ?? URL(string: "https://claude.ai/code")!) }
                    .buttonStyle(PixelButtonStyle())
                HStack(spacing: 12) {
                    if let link {
                        Button(copied ? "Copied" : "Copy link") {
                            UIPasteboard.general.url = link
                            copied = true
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                copied = false
                            }
                        }
                        .buttonStyle(PixelButtonStyle(kind: .quiet))
                    }
                    Button("Put to sleep") { agent.stop() }.buttonStyle(PixelButtonStyle(kind: .quiet))
                }
            }
        }
    }

    private func sendCode() {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        agent.submitLoginCode(c)
        code = ""
        codeFocused = false
    }

    private func elapsed(_ from: Date, _ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(from)))
        return s < 60 ? "\(s) s" : "\(s / 60) min \(s % 60) s"
    }

    // MARK: What Claude did on the device

    @ViewBuilder private var deviceLog: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("On the T-Embed").font(Pix.font(20, .semibold)).foregroundStyle(Pix.cream)
            if model.agentLog.isEmpty {
                Text("Nothing yet. Try asking Claude “start wardriving and tell me what you find”.")
                    .font(Pix.font(15)).foregroundStyle(Pix.haze)
            } else {
                ForEach(model.agentLog.suffix(8).reversed()) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Rectangle().fill(entry.ok ? Pix.mint : Pix.rose).frame(width: 8, height: 8)
                            .accessibilityLabel(entry.ok ? "Done" : "Failed")
                        Text(entry.command).font(Pix.font(15)).foregroundStyle(Pix.cream).lineLimit(2)
                        Spacer(minLength: 8)
                        Text(entry.date, style: .time).font(Pix.font(13)).foregroundStyle(Pix.haze)
                    }
                }
            }
        }
    }
}

// MARK: - The habitat (one pixel scene, 64 × 30 cells)

struct Habitat: View {
    enum Mood { case asleep, busy, puzzled, happy, dizzy }
    var mood: Mood
    var deviceLinked: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let cols = 64
    static let rows = 30

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let frame = reduceMotion ? 0 : Int(ctx.date.timeIntervalSinceReferenceDate * 4)
            Canvas { gc, size in
                let px = max(1, floor(min(size.width / CGFloat(Self.cols), size.height / CGFloat(Self.rows))))
                let ox = floor((size.width - px * CGFloat(Self.cols)) / 2)
                let oy = floor((size.height - px * CGFloat(Self.rows)) / 2)
                HabitatScene(mood: mood, deviceLinked: deviceLinked, frame: frame)
                    .draw(PixelPainter(gc: gc, px: px, ox: ox, oy: oy))
            }
        }
        .aspectRatio(CGFloat(Self.cols) / CGFloat(Self.rows), contentMode: .fit)
        .background(Pix.dusk)
        .clipShape(PixelFrame(step: 4))
        .overlay(PixelFrame(step: 4).stroke(Pix.ink, lineWidth: 3))
    }
}

/// Fills whole cells of the habitat grid.
struct PixelPainter {
    var gc: GraphicsContext
    let px: CGFloat
    let ox: CGFloat
    let oy: CGFloat

    func dot(_ x: Int, _ y: Int, _ c: Color) {
        rect(x, y, 1, 1, c)
    }

    func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) {
        let r = CGRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y) * px, width: CGFloat(w) * px, height: CGFloat(h) * px)
        gc.fill(Path(r), with: .color(c))
    }

    /// A bitmap: one string per row; "." is empty, any other character takes its color from `colors`.
    func sprite(_ rows: [String], at x: Int, _ y: Int, _ colors: [Character: Color]) {
        for (j, row) in rows.enumerated() {
            for (i, ch) in row.enumerated() where ch != "." {
                if let c = colors[ch] { dot(x + i, y + j, c) }
            }
        }
    }
}

struct HabitatScene {
    var mood: Habitat.Mood
    var deviceLinked: Bool
    var frame: Int

    /// The creature: a round ember body under a floating starburst. 15 × 16 cells.
    static let body: [String] = [
        ".....S.S.S.....",
        "......SSS......",
        ".....SSSSS.....",
        "......SSS......",
        ".....S.S.S.....",
        "...............",
        "...OOOOOOOOO...",
        "..OOOOOOOOOOO..",
        ".OOOOOOOOOOOOO.",
        ".OOOOOOOOOOOOO.",
        ".OOOOOOOOOOOOO.",
        ".OOOOOOOOOOOOO.",
        ".OOOOOOOOOOOOO.",
        "..OOOOOOOOOOO..",
        "...DDDDDDDDD...",
        "...DD.....DD...",
    ]
    static let stars: [(Int, Int)] = [(4, 3), (11, 7), (21, 2), (30, 6), (37, 2), (46, 5), (55, 3), (60, 8), (26, 10), (57, 12)]
    static let glyphZ = ["ZZZ", "..Z", ".Z.", "Z..", "ZZZ"]
    static let glyphQ = [".Q.", "Q.Q", "..Q", ".Q.", "...", ".Q."]
    static let glyphBang = ["B", "B", "B", ".", "B"]
    static let glyphHeart = ["H.H", "HHH", ".H."]

    func draw(_ p: PixelPainter) {
        for (i, s) in Self.stars.enumerated() {
            let twinkle = (frame + i * 3) % 12 == 0
            p.dot(s.0, s.1, twinkle ? Pix.cream : Pix.haze.opacity(0.55))
        }
        p.rect(0, 26, Habitat.cols, 4, Pix.ink.opacity(0.55))
        for x in stride(from: (frame / 2) % 4, to: Habitat.cols, by: 4) { p.dot(x, 27, Pix.haze.opacity(0.25)) }
        drawCreature(p)
        drawDevice(p)
    }

    private func drawCreature(_ p: PixelPainter) {
        let x = 14
        let bob: Int
        switch mood {
        case .asleep: bob = (frame / 4) % 2         // slow breathing
        case .busy, .happy: bob = frame % 2          // hopping
        case .puzzled, .dizzy: bob = 0
        }
        let y = 10 + bob
        let spark: Color
        switch mood {
        case .asleep, .dizzy: spark = Pix.haze
        case .happy: spark = frame % 4 < 2 ? Pix.cream : Pix.mint
        case .busy, .puzzled: spark = Pix.cream
        }
        var rows = Self.body
        if mood == .busy, frame % 2 == 1 { // the starburst turns while it works
            rows[0] = "....S.....S...."
            rows[1] = ".....S.S.S....."
            rows[2] = "......SSS......"
            rows[3] = ".....S.S.S....."
            rows[4] = "....S.....S...."
        }
        if mood == .busy || mood == .happy, frame % 2 == 1 { rows[15] = "....DD...DD...." }
        p.sprite(rows, at: x, y, ["S": spark, "O": Pix.ember, "D": Pix.emberDeep])

        // Arms (the left one waves when happy).
        let wave = mood == .happy && frame % 4 < 2
        p.dot(x - 1, y + (wave ? 8 : 11), Pix.ember)
        p.dot(x - 1, y + (wave ? 9 : 12), Pix.ember)
        p.dot(x + 15, y + 11, Pix.ember)
        p.dot(x + 15, y + 12, Pix.ember)

        let e = Pix.ink
        switch mood {
        case .asleep:
            p.rect(x + 3, y + 10, 3, 1, e)
            p.rect(x + 9, y + 10, 3, 1, e)
            p.dot(x + 7, y + 12, e)
            let rise = (frame / 2) % 6
            p.sprite(Self.glyphZ, at: x + 17, y - 1 - rise / 2, ["Z": Pix.haze.opacity(rise > 3 ? 0.4 : 0.9)])
        case .happy:
            for (cx, cy) in [(3, 10), (4, 9), (5, 10), (9, 10), (10, 9), (11, 10)] { p.dot(x + cx, y + cy, e) }
            p.dot(x + 6, y + 12, e)
            p.dot(x + 7, y + 13, e)
            p.dot(x + 8, y + 12, e)
            if frame % 8 < 4 { p.sprite(Self.glyphHeart, at: x + 17, y + 1, ["H": Pix.rose]) }
        case .dizzy:
            for (cx, cy) in [(3, 9), (5, 9), (4, 10), (3, 11), (5, 11), (9, 9), (11, 9), (10, 10), (9, 11), (11, 11)] {
                p.dot(x + cx, y + cy, e)
            }
            p.rect(x + 6, y + 12, 3, 1, e)
            p.sprite(Self.glyphBang, at: x + 18, y + 1, ["B": Pix.rose])
        case .busy, .puzzled:
            let look = mood == .busy ? 1 : 0     // glances at the T-Embed while working
            let up = mood == .puzzled ? -1 : 0
            if frame % 20 == 0 {                 // blink
                p.rect(x + 4, y + 10, 2, 1, e)
                p.rect(x + 9, y + 10, 2, 1, e)
            } else {
                p.rect(x + 4 + look, y + 9 + up, 2, 2, e)
                p.rect(x + 9 + look, y + 9 + up, 2, 2, e)
                p.dot(x + 4 + look, y + 9 + up, Pix.cream)
                p.dot(x + 9 + look, y + 9 + up, Pix.cream)
            }
            p.dot(x + 7, y + 12, e)
            if mood == .puzzled { p.sprite(Self.glyphQ, at: x + 17, y - 1, ["Q": Pix.cream]) }
        }
        p.rect(x + 2, y + 11, 2, 1, Pix.rose)
        p.rect(x + 11, y + 11, 2, 1, Pix.rose)
    }

    /// A tiny T-Embed: case, screen, knob and its ring of LEDs (lit and turning while it's linked).
    private func drawDevice(_ p: PixelPainter) {
        let x = 40, y = 13
        p.rect(x, y, 13, 13, Pix.shell)
        p.rect(x, y, 13, 1, Pix.shellEdge)
        p.rect(x, y, 1, 13, Pix.shellEdge)
        p.rect(x + 2, y + 2, 9, 4, deviceLinked ? Pix.screenOn : Pix.ink)
        if deviceLinked {
            p.rect(x + 3, y + 3, 4, 1, Pix.screenText)
            if frame % 2 == 0 { p.rect(x + 3, y + 4, 6, 1, Pix.screenText.opacity(0.6)) }
        }
        let kx = x + 5, ky = y + 8
        p.rect(kx, ky, 2, 2, Pix.knob)
        let ring = [(kx - 1, ky - 1), (kx, ky - 1), (kx + 1, ky - 1), (kx + 2, ky - 1),
                    (kx + 2, ky), (kx + 2, ky + 1), (kx + 2, ky + 2), (kx + 1, ky + 2),
                    (kx, ky + 2), (kx - 1, ky + 2), (kx - 1, ky + 1), (kx - 1, ky)]
        let head = frame % ring.count
        for (i, c) in ring.enumerated() {
            let color: Color
            if !deviceLinked {
                color = Pix.ink
            } else {
                let d = (i - head + ring.count) % ring.count
                color = d == 0 ? Pix.ember : (d < 3 ? Pix.mint : Pix.mint.opacity(0.35))
            }
            p.dot(c.0, c.1, color)
        }
    }
}

// MARK: - Pixel parts

/// A rectangle with stepped (pixel) corners.
struct PixelFrame: InsettableShape {
    var step: CGFloat = 3
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let s = min(step, r.width / 4, r.height / 4)
        let pts: [CGPoint] = [
            CGPoint(x: r.minX + 2 * s, y: r.minY), CGPoint(x: r.maxX - 2 * s, y: r.minY),
            CGPoint(x: r.maxX - 2 * s, y: r.minY + s), CGPoint(x: r.maxX - s, y: r.minY + s),
            CGPoint(x: r.maxX - s, y: r.minY + 2 * s), CGPoint(x: r.maxX, y: r.minY + 2 * s),
            CGPoint(x: r.maxX, y: r.maxY - 2 * s), CGPoint(x: r.maxX - s, y: r.maxY - 2 * s),
            CGPoint(x: r.maxX - s, y: r.maxY - s), CGPoint(x: r.maxX - 2 * s, y: r.maxY - s),
            CGPoint(x: r.maxX - 2 * s, y: r.maxY), CGPoint(x: r.minX + 2 * s, y: r.maxY),
            CGPoint(x: r.minX + 2 * s, y: r.maxY - s), CGPoint(x: r.minX + s, y: r.maxY - s),
            CGPoint(x: r.minX + s, y: r.maxY - 2 * s), CGPoint(x: r.minX, y: r.maxY - 2 * s),
            CGPoint(x: r.minX, y: r.minY + 2 * s), CGPoint(x: r.minX + s, y: r.minY + 2 * s),
            CGPoint(x: r.minX + s, y: r.minY + s), CGPoint(x: r.minX + 2 * s, y: r.minY + s),
        ]
        var p = Path()
        p.addLines(pts)
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> PixelFrame {
        var f = self
        f.inset += amount
        return f
    }
}

/// Status text in a stepped bubble whose tail points up at the creature.
struct SpeechBubble<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Spacer().frame(width: 72)
                VStack(spacing: 0) {
                    Rectangle().fill(Pix.dusk).frame(width: 6, height: 4)
                    Rectangle().fill(Pix.dusk).frame(width: 14, height: 4)
                }
            }
            content
                .padding(16)
                .background(PixelFrame(step: 3).fill(Pix.dusk))
        }
        .accessibilityElement(children: .combine)
    }
}

struct LoginStep: View {
    var number: Int
    var text: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("\(number)")
                .font(Pix.font(15, .bold))
                .foregroundStyle(Pix.night)
                .frame(width: 24, height: 24)
                .background(PixelFrame(step: 2).fill(Pix.cream))
            Text(text).font(Pix.font(16)).foregroundStyle(Pix.cream)
        }
    }
}

/// Waiting indicator: blocks filling left to right in steps.
struct MarchingBlocks: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.3)) { ctx in
            let n = 10
            let lit = reduceMotion ? n / 2 : Int(ctx.date.timeIntervalSinceReferenceDate / 0.3) % (n + 1)
            HStack(spacing: 4) {
                ForEach(0..<n, id: \.self) { i in
                    Rectangle().fill(i < lit ? Pix.ember : Pix.dusk).frame(height: 12)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Working")
    }
}

struct PixelButtonStyle: ButtonStyle {
    enum Kind { case primary, quiet, text }
    var kind: Kind = .primary

    func makeBody(configuration: Configuration) -> some View {
        PixelButtonBody(configuration: configuration, kind: kind)
    }
}

private struct PixelButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PixelButtonStyle.Kind
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let down = configuration.isPressed
        switch kind {
        case .primary:
            // A chunky key: the deep layer underneath shows as a 5 pt edge until you press it down.
            configuration.label
                .font(Pix.font(20, .semibold))
                .foregroundStyle(Pix.night)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(PixelFrame(step: 3).fill(isEnabled ? Pix.ember : Pix.haze.opacity(0.5)))
                .offset(y: down ? 5 : 0)
                .background(PixelFrame(step: 3).fill(isEnabled ? Pix.emberDeep : Pix.dusk).offset(y: 5))
                .padding(.bottom, 5)
                .contentShape(Rectangle())
        case .quiet:
            configuration.label
                .font(Pix.font(17))
                .foregroundStyle(isEnabled ? Pix.cream : Pix.haze)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(PixelFrame(step: 3).fill(down ? Pix.dusk : Color.clear))
                .overlay(PixelFrame(step: 3).stroke(Pix.cream.opacity(isEnabled ? 0.7 : 0.3), lineWidth: 2))
                .contentShape(Rectangle())
        case .text:
            configuration.label
                .font(Pix.font(16))
                .foregroundStyle(Pix.haze)
                .opacity(down ? 0.6 : 1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
    }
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
                .foregroundStyle(Pix.cream)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
                .background(Pix.night)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .navigationTitle("Rules Claude follows")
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
                .confirmationDialog("Replace your rules with the default CLAUDE.md?", isPresented: $confirmReset, titleVisibility: .visible) {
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


/// v0.11: steps, a bar and a percentage while Claude wakes up. A notification says when it's ready.
struct AgentProgressView: View {
    @Environment(AgentController.self) private var agent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let stage = agent.stage ?? .booting(firstStart: true)
            let t = ctx.date.timeIntervalSince(agent.stageSince)
            let p = AgentProgress.progress(stage, secondsInStage: t)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Waking up").font(Pix.font(16, .semibold)).foregroundStyle(Pix.cream)
                    Spacer()
                    Text("\(Int(p.percent))%").font(Pix.font(24, .bold)).foregroundStyle(Pix.ember).monospacedDigit()
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Pix.ink)
                        Rectangle().fill(Pix.ember).frame(width: g.size.width * p.percent / 100)
                    }
                }
                .frame(height: 14)
                ForEach(Array(AgentProgress.steps.enumerated()), id: \.offset) { i, name in
                    if !(i == 0 && !agent.bootWasFirst) {
                        HStack(spacing: 8) {
                            Rectangle().fill(i < p.step ? Pix.mint : i == p.step ? Pix.ember : Pix.dusk).frame(width: 8, height: 8)
                            Text(name).font(Pix.font(14)).foregroundStyle(i <= p.step ? Pix.cream : Pix.haze)
                            Spacer()
                            Text(i < p.step ? "done" : i == p.step ? AgentProgress.eta(stage, secondsInStage: t) : "")
                                .font(Pix.font(12)).foregroundStyle(Pix.haze)
                        }
                    }
                }
                Text("You get a notification when Claude is ready, even with EmbedLink in the background.")
                    .font(Pix.font(12)).foregroundStyle(Pix.haze)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Waking up, \(Int(p.percent)) percent")
        }
    }
}


// MARK: Terminal + log (v0.14): see what the agent is doing

/// LinuxKit's xterm.js terminal, full screen. It runs embedlink-console: live agent logs, Ctrl-C for bash.
struct AgentTerminalScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Pix.night.ignoresSafeArea()
            if LKHost.shared.state == .running {
                LinuxTerminal().ignoresSafeArea(.container, edges: .bottom)
            } else {
                Text("Debian isn't running yet. Wake the agent up first.")
                    .font(Pix.font(17)).foregroundStyle(Pix.cream).padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button("Close") { dismiss() }
                .buttonStyle(PixelButtonStyle(kind: .quiet))
                .fixedSize()
                .padding(.trailing, 12)
                .padding(.top, 4)
        }
        .preferredColorScheme(.dark)
    }
}

private struct LinuxTerminal: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let holder = UIViewController()
        let vc = LKHost.shared.terminalViewController()
        vc.willMove(toParent: nil)
        vc.view.removeFromSuperview()
        vc.removeFromParent()
        holder.addChild(vc)
        vc.view.frame = holder.view.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.view.addSubview(vc.view)
        vc.didMove(toParent: holder)
        return holder
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: ()) {
        // Keep LinuxKit's terminal (and its session) for next time: only detach it.
        for child in uiViewController.children {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
    }
}

/// Plain-text agent report: Debian state + the daemon's files. Refreshes every second; Copy/Share for help.
struct AgentLogSheet: View {
    @Environment(AgentController.self) private var agent
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var follow = true

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(text)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Pix.cream)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    Color.clear.frame(height: 1).id("end")
                }
                .background(Pix.night)
                .onChange(of: text) { _, _ in if follow { proxy.scrollTo("end", anchor: .bottom) } }
            }
            .navigationTitle("Agent log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(follow ? "Pause" : "Follow") { follow.toggle() }
                    ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
                }
            }
            .task {
                while !Task.isCancelled {
                    if follow { text = agent.logReport() }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
