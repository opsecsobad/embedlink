import SwiftUI
import UniformTypeIdentifiers
import EmbedLinkCore

/// Find my Phone (emulator `pgFindPhone`).
struct FindPhoneView: View {
    @Environment(AppModel.self) private var model
    @State private var meters: Double = 8

    @State private var pickingSound = false

    var body: some View {
        Page(title: "Find my Phone") {
            Card {
                Text("How it works").font(.body.weight(.semibold))
                Text("On the T-Embed open **iPhone › Find Phone** and click the knob. Your iPhone's volume goes to 100% and the alarm plays, even on silent. Your volume is put back when you stop it.")
                    .font(.footnote).foregroundStyle(Color.elMute).padding(.top, 4)
            }
            SectionHeader("Alarm sound")
            FlowLayout {
                ForEach(AlarmSound.allCases, id: \.self) { s in
                    Chip(title: s.label, on: model.customSound == nil && model.alarmSound == s) { model.setAlarmSound(s) }
                }
                ForEach(model.customSounds, id: \.self) { name in
                    Chip(title: "🎵 " + (name as NSString).deletingPathExtension, on: model.customSound == name) {
                        model.setCustomSound(name)
                    }
                    .contextMenu {
                        Button(role: .destructive) { model.deleteSound(name) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            BigButton(title: "Add your own sound…", secondary: true, systemImage: "music.note") { pickingSound = true }
            Footnote("mp3, m4a, wav, caf or aiff from the Files app. Long-press a sound to delete it. The leash alarm always uses the voice.")
            SectionHeader("Leash")
            Rows {
                RowView(title: "Leash alarm", subtitle: "Phone screams if it gets more than \(model.leashMeters)m from the T-Embed") {
                    Toggle("", isOn: Binding(get: { model.leashOn }, set: { model.setLeash($0) })).labelsHidden()
                }
                RowDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Distance: \(Int(meters)) m").font(.footnote).foregroundStyle(Color.elMute)
                    Slider(value: $meters, in: 2...30, step: 1, onEditingChanged: { editing in
                        if !editing { model.setLeash(model.leashOn, meters: Int(meters)) }
                    })
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                RowDivider()
                RowView(title: "Distance now", subtitle: distanceText)
            }
            BigButton(title: "Test alarm on this phone", secondary: true) { model.testAlarm() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { meters = Double(model.leashMeters) }
        .fileImporter(isPresented: $pickingSound, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: url) { model.importSound(name: url.lastPathComponent, data: d) }
        }
    }

    private var distanceText: String {
        guard model.isConnected else { return "not connected" }
        guard let r = model.linkRSSI, let d = model.linkDistance else { return "measuring…" }
        return String(format: "%d dBm · ~%.1fm", r, d)
    }
}

/// Sub-GHz (emulator `pgSub`).
struct SubGhzView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Page(title: "Sub-GHz") {
            FlowLayout {
                ForEach(AppModel.subFreqs, id: \.self) { f in
                    Chip(title: f, on: model.subFreq == f) { model.subFreq = f }
                }
            }
            Card {
                VStack(spacing: 6) {
                    Text("CC1101 · AM650 · internal antenna").font(.footnote).foregroundStyle(Color.elMute)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(model.subFreq).font(.system(size: 34, weight: .bold))
                        Text("MHz").font(.body).foregroundStyle(Color.elMute)
                    }
                    BigButton(title: model.subListening ? "● Listening…" : "● Record signal",
                              color: model.subListening ? .elRed : Color(hex: "#d4a900")) { model.recordSub() }
                }
                .frame(maxWidth: .infinity)
            }
            SectionHeader("Saved signals")
            Rows {
                if model.subFiles.isEmpty { RowView(title: "Nothing recorded yet").foregroundStyle(Color.elMute) }
                ForEach(Array(model.subFiles.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { RowDivider() }
                    RowView(title: f.name, subtitle: f.meta) {
                        HStack(spacing: 8) {
                            WhereBadge(location: f.location, busy: model.busyFiles.contains(f.id)) { model.cycleLocation(f) }
                            PillButton(title: "Send", accent: true) { model.sendSub(f) }
                        }
                    }
                }
            }
            Footnote("iPhone-only files are uploaded to the T-Embed's PSRAM first, then transmitted. BLE is too slow to stream them live.")
        }
        .navigationBarTitleDisplayMode(.inline)
        .addFilesButton([.sub])
    }
}

/// NFC (emulator `pgNfc`).
struct NFCView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Page(title: "NFC") {
            BigButton(title: model.nfcReading ? "Hold card near T-Embed…" : "Read card", color: Color(hex: "#28b14c")) { model.readNFC() }
            if let c = model.lastCard {
                Card {
                    Text(c.type).font(.body.weight(.semibold))
                    VStack(spacing: 0) {
                        RowView(title: "UID") { Text(c.uid).font(.system(.footnote, design: .monospaced)) }
                        RowDivider()
                        RowView(title: "ATQA / SAK") { Text("\(c.atqa) / \(c.sak)").font(.system(.footnote, design: .monospaced)) }
                    }
                    .background(Color.elCard2, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.top, 8)
                }
            }
            SectionHeader("Saved cards")
            Rows {
                let cards = model.files.filter { $0.kind == .nfc }
                if cards.isEmpty { RowView(title: "No cards yet — read one or tap +").foregroundStyle(Color.elMute) }
                ForEach(Array(cards.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { RowDivider() }
                    RowView(title: f.name, subtitle: f.meta) {
                        WhereBadge(location: f.location, busy: model.busyFiles.contains(f.id)) { model.cycleLocation(f) }
                    }
                    .contextMenu {
                        Button(role: .destructive) { model.deleteFile(f) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            Footnote("To emulate or write one, open RFID on the T-Embed and pick iPhone as the source.")
            SectionHeader("NFC business card")
            Card {
                Text("Write a link to a cheap NTAG sticker. When friends tap it with their phone, your profile opens.")
                    .font(.footnote).foregroundStyle(Color.elMute).padding(.bottom, 8)
                TextField("instagram.com/yourhandle", text: $model.nfcURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(Color.elCard2, in: RoundedRectangle(cornerRadius: 10))
                BigButton(title: model.nfcWriting ? "Hold sticker near T-Embed…" : "Write to tag") { model.writeNFC() }
                    .padding(.top, 10)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .addFilesButton([.nfc])
    }
}

/// Visualizer (emulator `pgViz`).
struct VisualizerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(title: "Visualizer") {
            HStack(spacing: 12) {
                IconSquare(symbol: "mic.fill", color: model.vizOn ? Color(hex: "#ff9f0a") : Color(hex: "#3a3a3c"))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listen with iPhone mic").font(.body.weight(.semibold))
                    Text("Works with any music in the room").font(.footnote).foregroundStyle(Color.elMute)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.vizOn }, set: { _ in model.toggleViz() })).labelsHidden()
            }
            .padding(14)
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14))

            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(model.vizBands.enumerated()), id: \.offset) { _, v in
                    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                        .fill(LinearGradient(colors: [.elPurple, .elAccent], startPoint: .bottom, endPoint: .top))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(2, CGFloat(v) * 126))
                }
            }
            .frame(height: 126, alignment: .bottom)
            .padding(12)
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14))
            .animation(.linear(duration: 0.05), value: model.vizBands)

            SectionHeader("LED ring mode")
            FlowLayout {
                ForEach(VizMode.allCases, id: \.self) { m in
                    Chip(title: m.rawValue, on: model.vizMode == m) { model.setVizMode(m) }
                }
            }
            SectionHeader("Room lights")
            Rows {
                RowView(title: "Sync IR LED strip", subtitle: "T-Embed sends color changes to your LED strip remote every 4 beats") {
                    Toggle("", isOn: Binding(get: { model.vizIRSync }, set: { model.setVizIRSync($0) })).labelsHidden()
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Knob (emulator `pgKnob`). Volume is observed from the system, not controlled by the app.
struct KnobView: View {
    @Environment(AppModel.self) private var model
    @State private var volume = SystemVolume()

    var body: some View {
        Page(title: "Knob") {
            Seg(options: [(KnobMode.volume, "🔊 Volume"), (.camera, "📸 Shutter")], selection: model.knobMode) { model.setKnobMode($0) }
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [.elAccent, .elPurple], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 56, height: 56)
                    .overlay(Image(systemName: model.knobMode == .camera ? "camera.fill" : "speaker.wave.2.fill").foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.knobMode == .camera ? "Camera shutter" : "System volume").font(.body.weight(.semibold))
                    Text("\(Int(volume.level * 100))%").font(.footnote).foregroundStyle(Color.elMute)
                    Meter(value: Double(volume.level)).padding(.top, 4)
                }
            }
            .padding(14)
            .background(Color.elCard, in: RoundedRectangle(cornerRadius: 14))
            Footnote("The T-Embed connects as a Bluetooth media remote, so this works in any app and this app doesn't need to be open. " +
                     (model.knobMode == .camera
                        ? "Open the Camera app, then click the knob to take a photo (it sends Volume Up)."
                        : "Turn the knob for volume, click it to play or pause."))
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { volume.start() }
        .onDisappear { volume.stop() }
    }
}

/// Fake Call (emulator `pgCall`).
struct FakeCallView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Page(title: "Fake Call") {
            Card {
                Text("Caller name").font(.footnote).foregroundStyle(Color.elMute).padding(.bottom, 6)
                TextField("Mom", text: $model.callName)
                    .padding(10)
                    .background(Color.elCard2, in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(spacing: 10) {
                BigButton(title: "Ring now", color: Color(hex: "#2fa84f")) { model.fakeCall(delay: 0) }
                BigButton(title: "In 5 sec", secondary: true) { model.fakeCall(delay: 5) }
            }
            Footnote("Or from the T-Embed: iPhone › Fake Call. Shows the real iOS incoming-call screen (CallKit), even when locked.")
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
