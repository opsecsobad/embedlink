import SwiftUI
import UIKit
import EmbedLinkCore

/// v0.14 Update: one button updates the T-Embed (over the link) and then the app (through SideStore), from the
/// newest GitHub release.
struct UpdateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        Page(title: "Update") {
            versionsCard
            stepCard
            if let rel = model.latestRelease, !rel.notes.isEmpty {
                SectionHeader("What's new in \(rel.tag)")
                Text(rel.notes)
                    .font(Pix.font(14)).foregroundStyle(Color.elMute)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.elCard, in: PixelFrame(step: 3))
            }
            Text("The T-Embed gets its update over Bluetooth (or the cable) and restarts. If the new firmware doesn't come up, it goes back to the old one by itself. The app update opens SideStore, which installs it.")
                .font(Pix.font(13)).foregroundStyle(Color.elMute)
        }
        .task { if case .idle = model.update { await model.checkForUpdates() } }
        .onChange(of: model.update.busy) { _, busy in UIApplication.shared.isIdleTimerDisabled = busy }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var versionsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("App", EmbedLinkProtocol.appVersion)
            row("T-Embed", model.isConnected ? (model.deviceFirmwareVersion?.description ?? "older than 0.4") : "not connected")
            if let rel = model.latestRelease { row("Newest", rel.tag) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.elCard, in: PixelFrame(step: 3))
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(Pix.font(15)).foregroundStyle(Color.elMute)
            Spacer()
            Text(v).font(Pix.font(15, .semibold))
        }
    }

    @ViewBuilder private var stepCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.update {
            case .idle, .checking:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Checking GitHub…").font(Pix.font(16))
                }
            case .upToDate(let msg):
                Label(msg, systemImage: "checkmark.seal.fill").font(Pix.font(16)).foregroundStyle(Color.elGreen)
                checkAgain
            case .available(let plan):
                Text(planText(plan)).font(Pix.font(16))
                if plan.firmwareNeeded && !model.deviceCanUpdateOverLink {
                    Text("This T-Embed firmware is from before Bluetooth updates. Flash \(plan.release.tag) over USB once (web flasher or esptool). That one time wipes its files and Bluetooth pairing.")
                        .font(Pix.font(13)).foregroundStyle(Color.elRed)
                }
                PillButton(title: "Update now", accent: true) { Task { await model.runUpdate(plan) } }
                checkAgain
            case .downloading(let p):
                Text("Downloading the firmware…").font(Pix.font(16))
                ProgressView(value: p).tint(Color.elAccent)
            case .sending(let p):
                Text("Sending to the T-Embed · \(Int(p.fraction * 100))%").font(Pix.font(16))
                ProgressView(value: p.fraction).tint(Color.elAccent)
                Text("\(p.sent / 1024) of \(p.total / 1024) KB\(p.resends > 0 ? " · \(p.resends) chunks resent" : "") · keep the phone close and EmbedLink open")
                    .font(Pix.font(13)).foregroundStyle(Color.elMute)
            case .rebooting(let msg):
                HStack(spacing: 10) {
                    ProgressView()
                    Text(msg).font(Pix.font(16))
                }
            case .installApp(let sideStore, let page):
                Text("T-Embed done. Now the app: SideStore opens and installs it (EmbedLink closes while it does).")
                    .font(Pix.font(16))
                PillButton(title: "Install app in SideStore", accent: true) { openURL(sideStore) }
                if let page {
                    Button("Open the release page instead") { openURL(page) }
                        .font(Pix.font(14)).foregroundStyle(Color.elAccent)
                }
            case .done(let msg):
                Label(msg, systemImage: "checkmark.seal.fill").font(Pix.font(16)).foregroundStyle(Color.elGreen)
                checkAgain
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle.fill").font(Pix.font(15)).foregroundStyle(Color.elRed)
                checkAgain
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.elCard, in: PixelFrame(step: 3))
    }

    private var checkAgain: some View {
        Button("Check again") { Task { await model.checkForUpdates() } }
            .font(Pix.font(14)).foregroundStyle(Color.elAccent)
    }

    private func planText(_ p: UpdatePlan) -> String {
        var parts: [String] = []
        if p.firmwareNeeded { parts.append("T-Embed \(p.firmwareFrom?.description ?? "?") → \(p.release.version?.description ?? p.release.tag)") }
        if p.appNeeded { parts.append("App \(p.appFrom?.description ?? "?") → \(p.release.version?.description ?? p.release.tag)") }
        if !model.isConnected && p.release.firmware != nil { parts.append("(connect the T-Embed to check its firmware too)") }
        return parts.joined(separator: "\n")
    }
}
