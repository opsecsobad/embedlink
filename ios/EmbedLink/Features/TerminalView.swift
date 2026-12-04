import SwiftUI
import EmbedLinkCore

/// Terminal tab (emulator `pgTerm`): chips, scrollback, input with history.
struct TerminalView: View {
    @Environment(AppModel.self) private var model
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AppModel.terminalChips, id: \.self) { c in
                        Chip(title: c) { model.runTerminal(c) }
                    }
                }
                .padding(.horizontal, 16)
            }
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(model.termLines) { l in
                                Text(l.text.isEmpty ? " " : l.text)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(color(l.style))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .id(l.id)
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: model.termLines.last?.id) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
                Divider().overlay(Color.elCard2)
                HStack(spacing: 8) {
                    Text("$").font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(Color.elGreen)
                    TextField("type a command…", text: $input)
                        .font(.system(size: 14, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.send)
                        .focused($focused)
                        .onSubmit(run)
                    Button { input = model.termHistory(step: -1) } label: { Image(systemName: "chevron.up") }
                    Button { input = model.termHistory(step: 1) } label: { Image(systemName: "chevron.down") }
                }
                .foregroundStyle(Color.elMute)
                .padding(10)
            }
            .background(Color(hex: "#0a0a0a"), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.elCard2, lineWidth: 1))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .background(Color.elBG)
        .navigationTitle("Terminal")
    }

    private func run() {
        model.runTerminal(input)
        input = ""
        focused = true
    }

    private func color(_ s: TermLine.Style) -> Color {
        switch s {
        case .normal: return Color(hex: "#d1d1d6")
        case .cmd: return .elGreen
        case .err: return .elRed
        case .dim: return .elMute
        case .acc: return .elAccent
        }
    }
}
