import SwiftUI
import EmbedLinkCore

enum HomeRoute: Hashable {
    case settings, findPhone, subGhz, nfc, viz, knob, call, system, files, evilPortal
    case bruce(String), appStore
    case keyboard, payloads, wheel, lockLook, screen
    case update, rfChat // v0.14
    case look, nfcCard, usbDrop, plugins // v0.15
}

/// Home tab (emulator `pgHome`).
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReboot = false

    var body: some View {
        Page(title: "EmbedLink") {
            deviceCard
            if model.isConnected {
                if model.portalOn { portalBanner }
                if model.linkKind == .cable {
                    // v0.13.2: over the cable the T-Embed itself: its screen and its knob as buttons
                    DeviceScreenPanel()
                } else {
                    // v0.13.3: over Bluetooth, the features that run beside the link (v0.13.4: and the live screen)
                    linkModeCard
                    DeviceScreenPanel(showText: false)
                    tileRows
                    bruceSection
                }
                SectionHeader("T-Embed")
                deviceRows
            } else {
                notConnectedCard
                Rows {
                    updateRow
                    RowDivider()
                    settingsRow
                }
            }
            versionFooter
        }
        .confirmationDialog("Reboot the T-Embed?", isPresented: $confirmReboot, titleVisibility: .visible) {
            Button("Reboot now", role: .destructive) { model.rebootDevice() }
        } message: {
            Text("Whatever it's doing stops. It reconnects by itself in a few seconds.")
        }
        .navigationDestination(for: HomeRoute.self) { r in
            switch r {
            case .settings: SettingsView()
            case .findPhone: FindPhoneView()
            case .subGhz: SubGhzView()
            case .nfc: NFCView()
            case .viz: VisualizerView()
            case .knob: KnobView()
            case .call: FakeCallView()
            case .system: SystemMonitorView()
            case .files: DeviceFilesView()
            case .evilPortal: EvilPortalView()
            case .bruce(let name): BruceAppView(app: BruceApp.catalog.first { $0.name == name })
            case .appStore: BruceAppView(app: nil, appStore: true)
            case .keyboard: KeyboardMouseView()
            case .payloads: PayloadsView()
            case .wheel: ScrollWheelView()
            case .lockLook: LockLookView()
            case .screen: DeviceScreenPage()
            case .update: UpdateView()
            case .rfChat: RFChatView()
            case .look: LookView()
            case .nfcCard: NFCShareView()
            case .usbDrop: USBDropView()
            case .plugins: PluginStoreView()
            }
        }
    }

    private var systemSubtitle: String {
        guard let s = model.sysSnapshot, model.isConnected else { return "RAM, CPU, storage, tasks · live" }
        var p = ["RAM \(SysFormat.bytes(s.internalFree)) free"]
        if let c = s.cpuLoad { p.append("CPU \(SysFormat.percent(c))") }
        return p.joined(separator: " · ")
    }

    /// "Forget This Device" steps and the like need more than one line.
    private var statusIsLong: Bool {
        if case .unavailable = model.linkStatus { return true }
        return false
    }

    private var statusText: String {
        switch model.linkStatus {
        case .connected:
            var parts = [model.linkMedium == .usb ? "Connected · USB cable" : "Connected"]
            if let r = model.linkRSSI { parts.append("\(r) dBm") }
            if let b = model.battery { parts.append("🔋 \(b)%") }
            return parts.joined(separator: " · ")
        case .disconnected: return "Disconnected"
        case .unavailable(let why): return why
        case .scanning: return "Searching…"
        case .connecting: return "Connecting…"
        case .handshaking: return "Pairing…"
        }
    }

    private var statusColor: Color {
        switch model.linkStatus {
        case .connected: return .elGreen
        case .scanning, .connecting, .handshaking: return .elYellow
        default: return .elRed
        }
    }

    private var deviceCard: some View {
        VStack(spacing: 0) {
        HStack(spacing: 12) {
            PixelFrame(step: 3)
                .fill(LinearGradient(colors: [Color(hex: "#3a3a3c"), Color(hex: "#1c1c1e")], startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 52)
                .overlay(Circle().stroke(Color.elAccent, lineWidth: 3).frame(width: 26, height: 26))
            VStack(alignment: .leading, spacing: 3) {
                Text("T-Embed CC1101 Plus").font(Pix.font(17, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(Pix.font(14)).foregroundStyle(Color.elMute)
                        .lineLimit(statusIsLong ? nil : 1).minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: statusIsLong)
                }
                if model.useSimulator {
                    Text("Simulated device").font(Pix.font(11)).foregroundStyle(Color.elAccent)
                }
            }
            Spacer(minLength: 4)
            PillButton(title: model.isConnected || model.linkStatus != .disconnected ? "Disconnect" : "Connect",
                       accent: model.linkStatus == .disconnected) {
                model.toggleConnection()
            }
            .layoutPriority(1)
        }
        .padding(14)
        if model.isConnected {
            if model.linkKind != .cable {
            Rectangle().fill(Color.elCard2).frame(height: 0.5).padding(.leading, 14)
            HStack(spacing: 12) {
                Image(systemName: model.screenOff ? "moon.fill" : "moon")
                    .foregroundStyle(model.screenOff ? Color.elPurple : Color.elMute)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dim mode")
                    Text(model.screenOff ? "T-Embed screen off · still working" : "Turn the T-Embed screen off, keep using it")
                        .font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.screenOff }, set: { model.setScreenOff($0) })).labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            }
            Rectangle().fill(Color.elCard2).frame(height: 0.5).padding(.leading, 14)
            HStack(spacing: 12) {
                Image(systemName: "power").foregroundStyle(Color.elRed).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Killswitch")
                    Text("Frozen? Reboot the T-Embed from here").font(Pix.font(14)).foregroundStyle(Color.elMute)
                }
                Spacer()
                PillButton(title: "Reboot") { confirmReboot = true }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        }
        .background(Color.elCard, in: PixelFrame(step: 3))
    }

    // Shown whenever Evil Portal is running, so it's always reachable and stoppable even after you
    // navigate away from the Evil Portal screen (the link stays up, restricted to STOP).
    private var portalBanner: some View {
        HStack(spacing: 12) {
            IconSquare(symbol: "wifi.router", color: .elRed)
            VStack(alignment: .leading, spacing: 2) {
                Text("Evil Portal running")
                Text(portalBannerSubtitle)
                    .font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(2)
            }
            Spacer()
            if model.portalReleased {
                // Link dropped to free RAM for the AP — the phone can't send Stop; it reconnects when the
                // portal is stopped on the T-Embed.
                Text("Stop on device").font(Pix.font(14, .semibold)).foregroundStyle(Color.elMute)
            } else {
                NavigationLink(value: HomeRoute.evilPortal) {
                    Text("Open").font(Pix.font(14, .semibold)).foregroundStyle(Color.elAccent)
                }
                PillButton(title: "Stop", accent: true) { model.stopEvilPortal() }
            }
        }
        .padding(14)
        .background(Color.elRed.opacity(0.12), in: PixelFrame(step: 3))
        .overlay(PixelFrame(step: 3).stroke(Color.elRed.opacity(0.3), lineWidth: 1))
    }

    private var portalBannerSubtitle: String {
        if model.portalReleased {
            return "\(model.portalSSID) · BLE released for RAM — stop it on the T-Embed; the app reconnects when it stops"
        }
        return "\(model.portalSSID)\(model.portalCreds.isEmpty ? "" : " · \(model.portalCreds.count) captured")"
    }

    private var versionFooter: some View {
        VStack(spacing: 2) {
            Text("EmbedLink \(EmbedLinkProtocol.appVersion)")
                .font(Pix.font(14, .medium)).foregroundStyle(Color.elMute)
            if let fw = model.deviceInfo?.firmware, !fw.isEmpty, model.isConnected {
                Text(fw).font(Pix.font(11)).foregroundStyle(Color.elMute.opacity(0.7))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    // MARK: v0.13 Home

    // MARK: v0.13.3 Bluetooth features + device rows

    private struct TileItem {
        let tile: FeatureAccess.Tile
        let route: HomeRoute
        let title: String, sub: String, hex: String, symbol: String
    }

    private static let tiles: [TileItem] = [
        TileItem(tile: .keyboard, route: .keyboard, title: "Keyboard and mouse", sub: "Control a computer", hex: "#5ac8fa", symbol: "keyboard"),
        TileItem(tile: .wheel, route: .wheel, title: "Scroll wheel", sub: "Scroll TikTok with the knob", hex: "#74f0b8", symbol: "dial.medium"),
        TileItem(tile: .findPhone, route: .findPhone, title: "Find Phone", sub: "Alarm and leash", hex: "#ff8aa8", symbol: "iphone.radiowaves.left.and.right"),
        TileItem(tile: .subGhz, route: .subGhz, title: "Sub-GHz", sub: "Record and replay", hex: "#ffd60a", symbol: "wave.3.right"),
        TileItem(tile: .nfc, route: .nfc, title: "NFC", sub: "Read and write tags", hex: "#74f0b8", symbol: "wave.3.forward.circle"),
        TileItem(tile: .viz, route: .viz, title: "Visualizer", sub: "LED ring and strips", hex: "#bf5af2", symbol: "waveform"),
        TileItem(tile: .knob, route: .knob, title: "Knob", sub: "Volume and shutter", hex: "#5ac8fa", symbol: "dial.low"),
        TileItem(tile: .call, route: .call, title: "Fake Call", sub: "Escape button", hex: "#74f0b8", symbol: "phone.fill"),
    ]

    @ViewBuilder
    private var tileRows: some View {
        let shown = Self.tiles.filter { model.allows($0.tile) }
        Rows {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, t in
                if i > 0 { RowDivider() }
                listRow(t.route, t.title, t.sub, t.hex, t.symbol)
            }
        }
    }

    @ViewBuilder
    private var bruceSection: some View {
        let apps = BruceApp.catalog.filter { $0.name != "Config" && model.allows([$0.name]) }
        SectionHeader("Bruce over Bluetooth")
        Rows {
            ForEach(Array(apps.enumerated()), id: \.element.id) { i, app in
                if i > 0 { RowDivider() }
                NavigationLink(value: HomeRoute.bruce(app.name)) {
                    PixListRowLabel(title: app.title, subtitle: app.subtitle, symbol: app.symbol, color: Color(hex: app.colorHex))
                }
                .buttonStyle(.plain)
            }
        }
        Footnote("These run beside the Bluetooth link. Plug in the USB cable for all of Bruce (\(FeatureAccess.cableOnlyCount(in: BruceTreeNode.root)) more features) on the T-Embed's screen.")
    }

    private var linkModeCard: some View {
        HStack(spacing: 12) {
            IconSquare(symbol: "dot.radiowaves.left.and.right", color: .elBlue)
            VStack(alignment: .leading, spacing: 2) {
                Text("Bluetooth")
                Text("IR, Sub-GHz, NFC, files, GPS and more. The cable unlocks everything.")
                    .font(Pix.font(14)).foregroundStyle(Color.elMute).lineLimit(2)
            }
            Spacer()
        }
        .padding(14)
        .background(Color.elCard, in: PixelFrame(step: 3))
    }

    /// Task manager, file manager, T-Embed settings, keyboard, look, app settings: on both links.
    @ViewBuilder
    private var deviceRows: some View {
        let cable = model.linkKind == .cable
        Rows {
            NavigationLink(value: HomeRoute.system) {
                PixListRowLabel(title: "Task manager", subtitle: systemSubtitle, symbol: "gauge.with.dots.needle.67percent", color: Color(hex: "#5ac8fa"))
            }
            .buttonStyle(.plain)
            RowDivider()
            NavigationLink(value: HomeRoute.files) {
                PixListRowLabel(title: "File manager", subtitle: "Browse, view, edit, download, upload", symbol: "folder.fill", color: Color(hex: "#ffb300"))
            }
            .buttonStyle(.plain)
            RowDivider()
            listRow(.bruce("Config"), "T-Embed settings", "Bruce's Config: display, sound, clock, Wi-Fi, more", "#636366", "slider.horizontal.3")
            RowDivider()
            if cable {
                PixListRowLabel(title: "Keyboard and mouse", subtitle: "Over Bluetooth: the cable is in the T-Embed's USB port", symbol: "keyboard", color: Color(hex: "#5ac8fa"))
                    .opacity(0.45)
                RowDivider()
            }
            listRow(.lockLook, "Lock and look", "Safe code and the T-Embed's look", "#ff7a1a", "lock.fill")
            RowDivider()
            findRow
            RowDivider()
            if model.rfChatSupported {
                listRow(.rfChat, "RF Chat", model.rfChat.open ? "Open · \(model.rfChat.peers.count) online" : "Text a friend's T-Embed over Sub-GHz", "#bf5af2", "bubble.left.and.bubble.right.fill")
                RowDivider()
            }
            if model.v15Supported {
                listRow(.nfcCard, "NFC Card", "Share a link or contact by tapping the T-Embed", "#30d158", "wave.3.right")
                RowDivider()
                listRow(.usbDrop, "USB Drop", "Send files to a computer through the T-Embed", "#0a84ff", "externaldrive.fill")
                RowDivider()
                listRow(.plugins, "Plugin store", "Bruce JS scripts from GitHub", "#ffd60a", "puzzlepiece.extension.fill")
                RowDivider()
                listRow(.look, "Themes and boot screen", "Colours and the picture at startup", "#ff2d55", "paintpalette.fill")
                RowDivider()
            }
            updateRow
            RowDivider()
            settingsRow
        }
    }

    private var notConnectedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "antenna.radiowaves.left.and.right.slash").font(Pix.font(22)).foregroundStyle(Color.elRed)
                Text("T-Embed not connected").font(Pix.font(18, .semibold))
            }
            Text("Plug it in with the USB cable (on the T-Embed: iPhone › Phone Link › iPhone cable) or connect over Bluetooth. Its screen and knob show up here.")
                .font(Pix.font(14)).foregroundStyle(Color.elMute)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.elCard, in: PixelFrame(step: 3))
    }

    // v0.14 Find LilyGO: siren + flashing LED ring on the T-Embed; the knob or this row stops it.
    private var findRow: some View {
        Button { model.findDevice(!model.findingDevice) } label: {
            PixListRowLabel(title: model.findingDevice ? "Stop ringing" : "Find T-Embed",
                            subtitle: model.findingDevice ? "Ringing at full volume · press its knob or tap here" : "Siren at full volume + flashing lights",
                            symbol: model.findingDevice ? "speaker.wave.3.fill" : "dot.radiowaves.left.and.right",
                            color: model.findingDevice ? Color.elRed : Color(hex: "#ff375f"))
        }
        .buttonStyle(.plain)
    }

    private var updateRow: some View {
        NavigationLink(value: HomeRoute.update) {
            PixListRowLabel(title: "Update", subtitle: updateSubtitle, symbol: "arrow.down.circle.fill", color: Color(hex: "#30d158"))
        }
        .buttonStyle(.plain)
    }

    private var updateSubtitle: String {
        if case .available(let p) = model.update { return "\(p.release.tag) is out · tap to install" }
        return "App + T-Embed firmware from GitHub"
    }

    private var settingsRow: some View {
        NavigationLink(value: HomeRoute.settings) {
            PixListRowLabel(title: "Storage & Settings", subtitle: "Default save: \(model.storageDefault.defaultLabel)", symbol: "gearshape.fill", color: Color(hex: "#636366"))
        }
        .buttonStyle(.plain)
    }

    private func listRow(_ route: HomeRoute, _ title: String, _ sub: String, _ hex: String, _ symbol: String) -> some View {
        NavigationLink(value: route) {
            PixListRowLabel(title: title, subtitle: sub, symbol: symbol, color: Color(hex: hex))
        }
        .buttonStyle(.plain)
    }
}
