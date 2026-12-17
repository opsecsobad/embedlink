import SwiftUI
import EmbedLinkCore

/// v0.14 RF Chat: text a friend's T-Embed over Sub-GHz. The T-Embed sends, encrypts and confirms;
/// this screen types and keeps the conversation.
struct RFChatView: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var showSetup = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if model.rfChat.messages.isEmpty {
                            Text(emptyText)
                                .font(Pix.font(14)).foregroundStyle(Color.elMute)
                                .multilineTextAlignment(.center)
                                .padding(.top, 40)
                        }
                        ForEach(model.rfChat.messages) { m in bubble(m).id(m.id) }
                    }
                    .padding(12)
                }
                .onChange(of: model.rfChat.messages.count) { _, _ in
                    if let last = model.rfChat.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            composer
        }
        .background(Color.elBG.ignoresSafeArea())
        .navigationTitle("RF Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showSetup = true } label: { Image(systemName: "key.fill") }
            }
        }
        .sheet(isPresented: $showSetup) { RFChatSetup() }
        .task {
            await model.refreshRFChat()
            if !model.rfChat.keySet { showSetup = true }
        }
    }

    private var emptyText: String {
        model.rfChat.open
            ? "Say hi. Your friend needs the same key and channel."
            : "The chat runs on the T-Embed's radio. Open it, then type here or on the device."
    }

    private var header: some View {
        HStack(spacing: 10) {
            Circle().fill(model.rfChat.open ? Color.elGreen : Color.elMute).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.rfChat.open ? "Chat open · \(String(format: "%.2f", model.rfChat.freq)) MHz" : "Chat closed on the T-Embed")
                    .font(Pix.font(14, .semibold))
                Text(peersText).font(Pix.font(12)).foregroundStyle(Color.elMute).lineLimit(1)
            }
            Spacer()
            if !model.rfChat.open {
                PillButton(title: "Open", accent: true) {
                    Task {
                        if !model.rfChat.keySet { showSetup = true; return }
                        await model.openRFChat()
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.elCard)
    }

    private var peersText: String {
        if model.rfChat.peers.isEmpty { return "nobody heard yet · you are \(model.rfChat.name.isEmpty ? "?" : model.rfChat.name)" }
        return model.rfChat.peers.map { "\($0.name) \(bars($0.rssi))" }.joined(separator: " · ")
    }

    private func bars(_ rssi: Int) -> String {
        rssi > -60 ? "▮▮▮▮" : rssi > -75 ? "▮▮▮▯" : rssi > -88 ? "▮▮▯▯" : "▮▯▯▯"
    }

    private func bubble(_ m: RFChatMessage) -> some View {
        HStack {
            if m.mine { Spacer(minLength: 40) }
            VStack(alignment: m.mine ? .trailing : .leading, spacing: 3) {
                if !m.mine { Text(m.from).font(Pix.font(12, .semibold)).foregroundStyle(Color.elAccent) }
                Text(m.text).font(Pix.font(16)).textSelection(.enabled)
                HStack(spacing: 4) {
                    Text(m.date, style: .time)
                    if m.mine {
                        switch m.status {
                        case .sending: Text("· sending")
                        case .delivered: Text("· delivered ✓")
                        case .failed: Text("· not delivered ✗").foregroundStyle(Color.elRed)
                        case .received: EmptyView()
                        }
                    } else if let r = m.rssi {
                        Text("· \(r) dBm")
                    }
                }
                .font(Pix.font(11)).foregroundStyle(Color.elMute)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(m.mine ? Color.elAccent.opacity(0.22) : Color.elCard, in: PixelFrame(step: 3))
            if !m.mine { Spacer(minLength: 40) }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("", text: $draft, prompt: Text(model.rfChat.open ? "Message" : "Open the chat first").foregroundStyle(Color.elMute), axis: .vertical)
                .font(Pix.font(16))
                .lineLimit(1...4)
                .focused($typing)
                .padding(10)
                .background(Color.elCard, in: PixelFrame(step: 3))
                .onChange(of: draft) { _, v in if v.count > 160 { draft = String(v.prefix(160)) } }
            Button {
                let t = draft
                draft = ""
                Task { if !(await model.sendRFChat(t)) { draft = t } }
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                    .foregroundStyle(canSend ? Color.elAccent : Color.elMute)
            }
            .disabled(!canSend)
        }
        .padding(10)
        .background(Color.elBG)
    }

    private var canSend: Bool {
        model.rfChat.open && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Username, shared key and channel (stored on the T-Embed).
struct RFChatSetup: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var key = ""
    @State private var freq = 433.92

    private let channels: [Double] = [433.92, 433.42, 434.42, 315.0, 868.35, 915.0]

    var body: some View {
        NavigationStack {
            Form {
                Section("Username") {
                    TextField("Shown to your friend", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    SecureField(model.rfChat.keySet ? "Key is set · type to change" : "Same key on both T-Embeds", text: $key)
                } header: {
                    Text("Encryption key")
                } footer: {
                    Text("Text it to your friend. Only T-Embeds with the same key can read the chat. Short keys like \"lol\" can be guessed by anyone who records the radio, so use a longer one.")
                }
                Section("Channel") {
                    Picker("Frequency", selection: $freq) {
                        ForEach(channels, id: \.self) { Text(String(format: "%.2f MHz", $0)).tag($0) }
                    }
                }
                Section {
                    Text("433.92 MHz works in most countries. Both of you need the same channel. Range with the built-in antennas: roughly 100–300 m.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Chat setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await model.configureRFChat(name: name, key: key, freq: freq)
                            dismiss()
                        }
                    }
                }
            }
            .onAppear {
                name = model.rfChat.name
                freq = model.rfChat.freq
            }
        }
        .preferredColorScheme(.dark)
    }
}
