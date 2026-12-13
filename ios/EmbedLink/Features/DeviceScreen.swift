import SwiftUI
import EmbedLinkCore

// v0.13.1: over the cable the T-Embed runs headless. Whatever Bruce would have drawn is rebuilt on the phone from
// its draw log (`scr`), with the knob as buttons, plus its text (`scr.text`) so it can be read and copied.

/// The T-Embed's screen as Bruce draws it, with Back / ◀ / OK / ▶.
struct DeviceScreenPanel: View {
    @Environment(AppModel.self) private var model
    var showText = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            screen
            HStack(spacing: 8) {
                key("Back", "esc")
                key("◀", "prev")
                key("OK", "sel")
                key("▶", "next")
            }
            if let err = model.screenError {
                Text(err).font(Pix.font(12)).foregroundStyle(Pix.rose)
            }
            if showText, !model.featureLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(model.featureLines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(Pix.font(14)).foregroundStyle(Pix.cream)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .textSelection(.enabled)
                .padding(12)
                .background(Pix.ink, in: PixelFrame(step: 3))
            }
        }
        .onAppear { model.startScreen() }
        .onDisappear { model.stopScreen() }
        .task {
            // the text and any question Bruce asks, about once a second
            while !Task.isCancelled {
                await model.refreshFeatureText()
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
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
                    .overlay(Text("Waiting for the T-Embed…").font(Pix.font(14)).foregroundStyle(Pix.haze))
            }
        }
        .padding(6)
        .background(Pix.shell, in: PixelFrame(step: 4))
        .accessibilityLabel("T-Embed screen")
    }

    private func key(_ title: String, _ k: String) -> some View {
        Button { model.screenPress(k) } label: {
            Text(title).font(Pix.font(16, .semibold)).foregroundStyle(Pix.cream)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Pix.shell, in: PixelFrame(step: 3))
        }
        .buttonStyle(.plain)
    }

    static func image(_ f: ScreenFrame) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(f.rgba) as CFData) else { return nil }
        return CGImage(width: f.width, height: f.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: f.width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Home › T-Embed screen (cable): drive anything on the T-Embed, even screens the app has no page for.
struct DeviceScreenPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(title: "T-Embed screen") {
            DeviceScreenPanel()
            Footnote("This is what the T-Embed would show. The buttons are its knob: ◀ ▶ turn, OK presses, Back goes back.")
        }
    }
}

/// Bruce asks for text: a Wi-Fi password, a file name, a frequency…
struct DevicePromptSheet: View {
    @Environment(AppModel.self) private var model
    let prompt: DevicePrompt
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(prompt.title).font(Pix.font(18, .semibold))
                Group {
                    if prompt.mask {
                        SecureField("Type here", text: $text)
                    } else {
                        TextField("Type here", text: $text)
                    }
                }
                .font(Pix.font(17))
                .keyboardType(prompt.kind == .num ? .numbersAndPunctuation : .asciiCapable)
                .textInputAutocapitalization(prompt.kind == .hex ? .characters : .never)
                .autocorrectionDisabled()
                .focused($focused)
                .padding(12)
                .background(Color.elCard, in: PixelFrame(step: 3))
                .onSubmit { model.answerPrompt(text) }
                if prompt.max > 0 {
                    Text("\(prompt.clean(text).count) / \(prompt.max)").font(Pix.font(12)).foregroundStyle(Color.elMute)
                }
                Spacer()
            }
            .padding(16)
            .navigationTitle("T-Embed asks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.answerPrompt(nil) } }
                ToolbarItem(placement: .confirmationAction) { Button("Send") { model.answerPrompt(text) } }
            }
        }
        .onAppear {
            text = prompt.text
            focused = true
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }
}
