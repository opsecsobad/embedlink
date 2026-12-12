import SwiftUI
import UniformTypeIdentifiers
import EmbedLinkCore

// v0.11: Keyboard and mouse, Payloads, Scroll wheel, Lock and look, Screen tab (pixel look, see pixel-look.html).

private extension KeyboardOS {
    var color: Color {
        switch self {
        case .windows: return Color(hex: "#5ac8fa")
        case .mac: return Color(hex: "#a9a7b8")
        case .linux: return Pix.ember
        }
    }
    var colorDeep: Color {
        switch self {
        case .windows: return Color(hex: "#2b8fbf")
        case .mac: return Color(hex: "#6f6c82")
        case .linux: return Pix.emberDeep
        }
    }
    var superLabel: String {
        switch self {
        case .windows: return "Win"
        case .mac: return "⌘"
        case .linux: return "Super"
        }
    }
    var superSymbol: String {
        switch self {
        case .windows: return "square.grid.2x2.fill"
        case .mac: return "command"
        case .linux: return "diamond.fill"
        }
    }
}

/// A chunky colored toggle with a pressed-down edge.
private struct ColorToggle: View {
    var title: String
    var symbol: String? = nil
    var color: Color
    var deep: Color
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .bold)) }
                Text(title).font(Pix.font(16, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Pix.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(PixelFrame(step: 3).fill(color))
            .background(PixelFrame(step: 3).fill(deep).offset(y: 4))
            .padding(.bottom, 4)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Keyboard and mouse

struct KeyboardMouseView: View {
    @Environment(AppModel.self) private var model
    @State private var mods: [String] = []
    @State private var shift = false
    @State private var draft = ""
    @State private var lastDrag: CGSize = .zero
    @State private var lastScroll: CGFloat = 0

    private let shifted: [Character: Character] = [
        "1": "!", "2": "@", "3": "#", "4": "$", "5": "%", "6": "^", "7": "&", "8": "*", "9": "(", "0": ")", ",": "<", ".": ">",
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    ColorToggle(title: model.kbdOS.name, symbol: model.kbdOS.superSymbol, color: model.kbdOS.color, deep: model.kbdOS.colorDeep) {
                        mods.removeAll()
                        model.setKeyboardOS(model.kbdOS.next)
                    }
                    .accessibilityLabel("Computer system: \(model.kbdOS.name). Tap to change.")
                    ColorToggle(title: model.kbdLive ? "Send as I type" : "Type, then send",
                                color: model.kbdLive ? Pix.mint : Color(hex: "#ff5a5a"),
                                deep: model.kbdLive ? Color(hex: "#3fb886") : Color(hex: "#c23434")) {
                        model.kbdLive.toggle()
                    }
                    .layoutPriority(1)
                }
                trackpad
                HStack(spacing: 6) {
                    Button("Left") { model.mouseClick("l") }.buttonStyle(KeyStyle())
                    scrollStrip
                    Button("Right") { model.mouseClick("r") }.buttonStyle(KeyStyle())
                }
                output
                chips
                if !model.kbdLive { draftBox }
                keyboard
                Text("English (US) layout. Tap \(model.kbdOS.superLabel) twice to press it on its own.")
                    .font(Pix.font(12)).foregroundStyle(Pix.haze).frame(maxWidth: .infinity, alignment: .leading)
                NavigationLink(value: HomeRoute.payloads) {
                    PixListRowLabel(title: "Payloads", subtitle: "Import and run Ducky scripts", symbol: "doc.text.fill", color: Pix.ember)
                        .background(Pix.dusk, in: PixelFrame(step: 3))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 20)
        }
        .background(Pix.night)
        .navigationTitle("Keyboard and mouse")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if model.isConnected { model.openPhoneKeyboard() } }
    }

    private var trackpad: some View {
        ZStack(alignment: .bottomLeading) {
            Canvas { ctx, size in
                var y: CGFloat = 6
                while y < size.height {
                    var x: CGFloat = 6
                    while x < size.width {
                        ctx.fill(Path(CGRect(x: x, y: y, width: 2, height: 2)), with: .color(Pix.shellEdge))
                        x += 12
                    }
                    y += 12
                }
            }
            Text("Drag to move, tap to click").font(Pix.font(12)).foregroundStyle(Pix.haze).padding(8)
        }
        .frame(height: 170)
        .background(Pix.dusk, in: PixelFrame(step: 4))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let d = CGSize(width: g.translation.width - lastDrag.width, height: g.translation.height - lastDrag.height)
                    lastDrag = g.translation
                    model.mouseMove(dx: d.width * 1.6, dy: d.height * 1.6)
                }
                .onEnded { g in
                    if abs(g.translation.width) < 4 && abs(g.translation.height) < 4 { model.mouseClick("l") }
                    lastDrag = .zero
                }
        )
        .accessibilityLabel("Trackpad")
    }

    private var scrollStrip: some View {
        Text("Scroll")
            .font(Pix.font(14))
            .foregroundStyle(Pix.cream)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(Pix.shellEdge, in: PixelFrame(step: 2))
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { g in
                    let d = g.translation.height - lastScroll
                    lastScroll = g.translation.height
                    model.mouseScroll(-d / 12)
                }
                .onEnded { _ in lastScroll = 0 })
            .accessibilityLabel("Scroll: drag up or down")
    }

    private var output: some View {
        HStack(spacing: 4) {
            Text("On the computer:").foregroundStyle(Pix.haze)
            Text(model.kbdTyped.isEmpty ? " " : String(model.kbdTyped.suffix(28))).foregroundStyle(Pix.cream).lineLimit(1)
            Rectangle().fill(Pix.ember).frame(width: 7, height: 14)
            Spacer(minLength: 0)
        }
        .font(Pix.font(13))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Pix.ink, in: PixelFrame(step: 3))
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(model.kbdOS.shortcuts.enumerated()), id: \.offset) { _, sc in
                    let isSuper = sc.0.contains(model.kbdOS.superKey)
                    Button {
                        model.kbdCombo(sc.0)
                    } label: {
                        HStack(spacing: 4) {
                            Text(sc.0.map(label).joined(separator: "+")).foregroundStyle(isSuper ? Color(hex: "#5ac8fa") : Pix.cream)
                            Text(sc.1).foregroundStyle(Pix.haze)
                        }
                        .font(Pix.font(12))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(isSuper ? Pix.ink : Pix.dusk, in: PixelFrame(step: 2))
                    }
                    .buttonStyle(.plain)
                }
                ForEach(["up", "down", "left", "right"], id: \.self) { k in
                    Button { model.kbdCombo([k]) } label: {
                        Text(["up": "↑", "down": "↓", "left": "←", "right": "→"][k]!)
                            .font(Pix.font(14)).foregroundStyle(Pix.cream)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Pix.dusk, in: PixelFrame(step: 2))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var draftBox: some View {
        HStack(spacing: 6) {
            Text(draft.isEmpty ? "Type, then send" : draft)
                .font(Pix.font(14)).foregroundStyle(draft.isEmpty ? Pix.haze : Pix.cream).lineLimit(1)
            Spacer()
            Button("Send") {
                model.kbdType(draft)
                draft = ""
            }
            .font(Pix.font(14, .semibold))
            .foregroundStyle(Pix.ink)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color(hex: "#ff5a5a"), in: PixelFrame(step: 2))
            .disabled(draft.isEmpty)
        }
        .padding(.leading, 10).padding(.trailing, 5).padding(.vertical, 5)
        .background(Pix.ink, in: PixelFrame(step: 3))
    }

    private func label(_ k: String) -> String {
        switch k {
        case "win": return "Win"
        case "cmd": return "⌘"
        case "super": return "Super"
        case "option": return "⌥"
        case "ctrl": return model.kbdOS == .mac ? "⌃" : "Ctrl"
        case "shift": return model.kbdOS == .mac ? "⇧" : "Shift"
        case "alt": return "Alt"
        case "esc": return "Esc"
        case "space": return "Space"
        case "tab": return "Tab"
        case "del": return "Del"
        case "prtsc": return "PrtSc"
        default: return k.count == 1 ? k.uppercased() : k.capitalized
        }
    }

    // US layout rows; the bottom row depends on the system.
    private var keyboard: some View {
        let rows: [[String]] = [
            Array("1234567890").map(String.init),
            Array("qwertyuiop").map(String.init),
            Array("asdfghjkl").map(String.init) + ["enter"],
            ["shift"] + Array("zxcvbnm,.").map(String.init) + ["bksp"],
        ]
        let bottom: [String] = model.kbdOS == .mac ? ["esc", "ctrl", "option", "cmd", "space", "tab"]
            : ["esc", "ctrl", model.kbdOS.superKey, "alt", "space", "tab"]
        return VStack(spacing: 5) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 4) { ForEach(row, id: \.self) { key($0) } }
            }
            HStack(spacing: 4) { ForEach(bottom, id: \.self) { key($0) } }
        }
    }

    @ViewBuilder
    private func key(_ k: String) -> some View {
        let isMod = ["ctrl", "alt", "option", "cmd", "win", "super"].contains(k)
        let isSuper = k == model.kbdOS.superKey
        let on = (isMod && mods.contains(k)) || (k == "shift" && shift)
        Button {
            press(k)
        } label: {
            Group {
                if isSuper {
                    Image(systemName: model.kbdOS.superSymbol).font(.system(size: 13, weight: .bold))
                } else {
                    Text(keyCap(k)).font(Pix.font(k.count == 1 ? 16 : 13))
                }
            }
            .foregroundStyle(on ? Pix.ink : (isSuper ? Color(hex: "#5ac8fa") : Pix.cream))
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(on ? (isSuper ? Color(hex: "#5ac8fa") : Pix.ember) : (isSuper ? Pix.ink : (isMod || k.count > 1 ? Pix.shellEdge : Pix.dusk)),
                        in: PixelFrame(step: 2))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: k == "space" ? .infinity : nil)
        .layoutPriority(k == "space" ? 1 : 0)
        .accessibilityLabel(k == model.kbdOS.superKey ? model.kbdOS.superLabel : label(k))
    }

    private func keyCap(_ k: String) -> String {
        switch k {
        case "enter": return model.kbdOS == .mac ? "return" : "Enter"
        case "bksp": return "⌫"
        case "shift": return "⇧"
        case "space": return "space"
        case "ctrl": return model.kbdOS == .mac ? "⌃" : "Ctrl"
        case "option": return "⌥"
        default:
            if k.count == 1 { return shift ? String(shifted[Character(k)] ?? Character(k.uppercased())) : k }
            return label(k)
        }
    }

    private func press(_ k: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let isMod = ["ctrl", "alt", "option", "cmd", "win", "super"].contains(k)
        if isMod {
            if mods.contains(k) {
                // tapped twice: press it on its own (e.g. the Start menu)
                mods.removeAll { $0 == k }
                if mods.isEmpty { model.kbdCombo([k]) }
            } else {
                mods.append(k)
            }
            return
        }
        if k == "shift" { shift.toggle(); return }
        let special = ["enter", "bksp", "esc", "tab", "space"].contains(k)
        if !mods.isEmpty {
            model.kbdCombo(mods + [k == "space" ? "space" : k])
            mods.removeAll()
            shift = false
            return
        }
        if special {
            if !model.kbdLive && (k == "bksp" || k == "space") {
                if k == "bksp" { if !draft.isEmpty { draft.removeLast() } } else { draft += " " }
                return
            }
            if !model.kbdLive && k == "enter" && !draft.isEmpty {
                model.kbdType(draft)
                draft = ""
                return
            }
            if k == "space" { model.kbdType(" ") } else { model.kbdCombo([k]) }
            return
        }
        let ch = keyCap(k)
        shift = false
        if model.kbdLive { model.kbdType(ch) } else { draft += ch }
    }
}

private struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Pix.font(14))
            .foregroundStyle(Pix.cream)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(configuration.isPressed ? Pix.ember : Pix.shellEdge, in: PixelFrame(step: 2))
    }
}

// MARK: - Payloads

struct PayloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var preview: String?

    var body: some View {
        Page(title: "Payloads") {
            Footnote("Ducky scripts, run by Bruce's own BadUSB runner on the computer the T-Embed is plugged into. It types them in English (US).")
            if model.payloads.isEmpty {
                Text("No payloads yet. Import a .txt Ducky script from Files.")
                    .font(Pix.font(15)).foregroundStyle(Pix.haze)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Pix.dusk, in: PixelFrame(step: 3))
            } else {
                Rows {
                    ForEach(Array(model.payloads.enumerated()), id: \.element) { i, name in
                        if i > 0 { RowDivider() }
                        HStack(spacing: 10) {
                            Button { preview = name } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name).font(Pix.font(16, .semibold)).foregroundStyle(Pix.cream).lineLimit(1)
                                    Text(model.payloadRunning == name ? "Running on the computer…" : "\(model.payloadText(name).split(separator: "\n").count) lines")
                                        .font(Pix.font(12)).foregroundStyle(model.payloadRunning == name ? Pix.ember : Pix.haze)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            if model.payloadRunning == name {
                                PillButton(title: "Stop", accent: true) { model.stopPayload() }
                            } else {
                                PillButton(title: "Run", accent: true) { model.runPayload(name) }
                                    .disabled(model.payloadRunning != nil)
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .contextMenu { Button("Delete", role: .destructive) { model.deletePayload(name) } }
                    }
                }
            }
            if model.payloadRunning != nil { MarchingBlocks() }
            Button("Import payload") { importing = true }.buttonStyle(PixelButtonStyle())
            Footnote("Press and hold a payload to delete it. Stop pauses the runner and cancels it, like OK then Back on the T-Embed.")
        }
        .onAppear { model.refreshPayloads() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text, .data], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            for u in urls {
                let scoped = u.startAccessingSecurityScopedResource()
                if let d = try? Data(contentsOf: u) { model.importPayload(name: u.lastPathComponent, data: d) }
                if scoped { u.stopAccessingSecurityScopedResource() }
            }
        }
        .sheet(item: Binding(get: { preview.map { PreviewName(name: $0) } }, set: { preview = $0?.name })) { p in
            NavigationStack {
                ScrollView {
                    Text(model.payloadText(p.name)).font(.system(size: 13, design: .monospaced)).foregroundStyle(Pix.cream)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .background(Pix.night)
                .navigationTitle(p.name)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private struct PreviewName: Identifiable { var name: String; var id: String { name } }
}

// MARK: - Scroll wheel

struct ScrollWheelView: View {
    @Environment(AppModel.self) private var model
    @State private var via = "auto"

    var body: some View {
        Page(title: "Scroll wheel") {
            Text("Turn the T-Embed's knob to go to the next or previous TikTok. Press OK to like it.")
                .font(Pix.font(16)).foregroundStyle(Pix.cream)
            HStack(spacing: 6) {
                ForEach([("auto", "Auto"), ("cable", "Cable"), ("ble", "Bluetooth")], id: \.0) { k, l in
                    Button { via = k } label: {
                        Text(l).font(Pix.font(15, .semibold))
                            .foregroundStyle(via == k ? Pix.ink : Pix.cream)
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(via == k ? Pix.ember : Pix.dusk, in: PixelFrame(step: 3))
                    }
                    .buttonStyle(.plain)
                }
            }
            Footnote(via == "cable" ? "Over the USB cable and the camera adapter. Fast and steady."
                : via == "ble" ? "Over Bluetooth, through the link the app already uses."
                : "Uses the cable when it's plugged in, Bluetooth otherwise.")
            Button("Start on the T-Embed") { model.openScrollWheel(via: via) }
                .buttonStyle(PixelButtonStyle())
                .disabled(!model.isConnected)
            SectionHeader("One-time setup on the iPhone")
            VStack(alignment: .leading, spacing: 8) {
                LoginStep(number: 1, text: "Settings > Accessibility > Touch > AssistiveTouch: on")
                LoginStep(number: 2, text: "Open TikTok and start the Scroll Wheel")
                LoginStep(number: 3, text: "Turn the knob. OK double-taps to like")
            }
            .padding(14)
            .background(Pix.dusk, in: PixelFrame(step: 3))
            Footnote("The T-Embed acts as a mouse; iOS only accepts mice with AssistiveTouch on. A pointer dot may show for a moment on each turn.")
        }
        .onAppear { via = model.linkMedium == .usb ? "cable" : "auto" }
    }
}

// MARK: - Lock and look

struct LockLookView: View {
    @Environment(AppModel.self) private var model
    @State private var code = ""
    @State private var pixel = true

    var body: some View {
        Page(title: "Lock and look") {
            SectionHeader("T-Embed look")
            HStack(spacing: 6) {
                ForEach([(true, "Pixel"), (false, "Stock Bruce")], id: \.0) { on, l in
                    Button {
                        pixel = on
                        model.setDeviceLook(pixel: on)
                    } label: {
                        Text(l).font(Pix.font(15, .semibold))
                            .foregroundStyle(pixel == on ? Pix.ink : Pix.cream)
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(pixel == on ? Pix.ember : Pix.dusk, in: PixelFrame(step: 3))
                    }
                    .buttonStyle(.plain)
                }
            }
            Footnote("Pixel: night colors and the list main menu. Stock: Bruce's own colors and carousel.")
            SectionHeader("Safe code")
            Text("Back on the T-Embed's main menu shows the lock screen. With a code set, it opens like a safe: turn to pick each digit, press to set it. It also asks at boot.")
                .font(Pix.font(14)).foregroundStyle(Pix.haze)
            HStack(spacing: 8) {
                SecureField("4 digits", text: $code)
                    .keyboardType(.numberPad)
                    .font(Pix.font(20))
                    .padding(10)
                    .background(Pix.ink, in: PixelFrame(step: 3))
                    .onChange(of: code) { _, v in code = String(v.filter(\.isNumber).prefix(4)) }
                PillButton(title: "Set code", accent: true) {
                    model.setLockCode(code)
                    code = ""
                    model.showToast("Code set on the T-Embed")
                }
                .disabled(code.count != 4 || !model.isConnected)
            }
            Rows {
                Button { model.unlockDevice() } label: {
                    PixListRowLabel(title: "Unlock now", subtitle: "Opens the safe on the T-Embed", symbol: "lock.open.fill", color: Pix.mint)
                }
                .buttonStyle(.plain)
                RowDivider()
                Button { model.turnLockOff(); model.showToast("Code lock off") } label: {
                    PixListRowLabel(title: "Turn the code off", subtitle: "Forgot it? This works from the paired phone", symbol: "lock.slash.fill", color: Pix.rose)
                }
                .buttonStyle(.plain)
            }
            .disabled(!model.isConnected)
        }
    }
}

// MARK: - Screen tab

struct ScreenView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(title: "Screen") {
            if !model.screenOnCable {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Cable only").font(Pix.font(20, .semibold)).foregroundStyle(Pix.cream)
                    Text("Plug the T-Embed into the iPhone: USB-C cable, or Apple's Lightning to USB Camera Adapter. Then turn on iPhone > Phone Link > USB cable link on the T-Embed.")
                        .font(Pix.font(15)).foregroundStyle(Pix.haze)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Pix.dusk, in: PixelFrame(step: 3))
            } else {
                screen
                HStack(spacing: 8) {
                    Button("Back") { model.screenPress("esc") }.buttonStyle(KeyStyle())
                    Button("◀") { model.screenPress("prev") }.buttonStyle(KeyStyle())
                    Button("OK") { model.screenPress("sel") }.buttonStyle(KeyStyle())
                    Button("▶") { model.screenPress("next") }.buttonStyle(KeyStyle())
                }
                Text(model.screenError ?? String(format: "%.1f frames a second over the cable", model.screenFPS))
                    .font(Pix.font(12)).foregroundStyle(model.screenError == nil ? Pix.haze : Pix.rose)
            }
        }
        .onChange(of: model.tab, initial: true) { _, t in
            if t == .screen { model.startScreen() } else { model.stopScreen() }
        }
    }

    private var screen: some View {
        Group {
            if let f = model.screenFrame, let img = Self.image(f) {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(CGFloat(f.width) / CGFloat(f.height), contentMode: .fit)
            } else {
                Rectangle().fill(Pix.ink).aspectRatio(320.0 / 170.0, contentMode: .fit)
                    .overlay(Text("Waiting for the screen…").font(Pix.font(14)).foregroundStyle(Pix.haze))
            }
        }
        .padding(8)
        .background(Pix.shell, in: PixelFrame(step: 4))
        .accessibilityLabel("T-Embed screen")
    }

    static func image(_ f: ScreenFrame) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(f.rgba) as CFData) else { return nil }
        return CGImage(width: f.width, height: f.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: f.width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
