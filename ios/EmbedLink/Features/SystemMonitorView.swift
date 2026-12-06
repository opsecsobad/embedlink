import SwiftUI
import EmbedLinkCore

/// Task manager for the T-Embed: CPU, RAM, storage, link, services and FreeRTOS tasks, live (1 s).
/// Data: `sys` (firmware dev build); older firmware → reduced view from `meminfo`.
struct SystemMonitorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page(title: "System Monitor") {
            if let s = model.sysSnapshot {
                overview(s)
                cpuCard(s)
                memoryCard(s)
                storageCard(s)
                if !s.legacy { linkCard(s) }
                if !s.services.isEmpty { servicesSection(s) }
                tasksSection(s)
                if s.legacy {
                    Footnote("This firmware has no live monitor yet, so CPU, services and per-task CPU are missing. Flash the EmbedLink dev firmware for the full view.")
                }
            } else {
                Card {
                    HStack(spacing: 10) {
                        if model.isConnected { ProgressView() }
                        Text(model.sysError ?? (model.isConnected ? "Reading the T-Embed…" : "T-Embed not connected"))
                            .foregroundStyle(Color.elMute)
                    }
                }
            }
            if let e = model.sysError, model.sysSnapshot != nil {
                Footnote("⚠️ \(e) · showing the last reading")
            }
        }
        .onAppear { model.startSystemMonitor() }
        .onDisappear { model.stopSystemMonitor() }
    }

    // MARK: overview

    private func overview(_ s: SystemSnapshot) -> some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.screen ?? "T-Embed").font(.headline)
                    Text(subtitle(s)).font(.footnote).foregroundStyle(Color.elMute)
                    if let fw = model.deviceInfo?.firmware, !fw.isEmpty {
                        Text(fw).font(.caption2.monospaced()).foregroundStyle(Color.elMute.opacity(0.8))
                            .lineLimit(2).minimumScaleFactor(0.7)
                    }
                }
                Spacer()
                PressureBadge(pressure: s.memoryPressure)
            }
        }
    }

    private func subtitle(_ s: SystemSnapshot) -> String {
        var p: [String] = []
        if s.uptime != nil { p.append("up \(SysFormat.uptime(s.uptime))") }
        if let b = s.battery { p.append("🔋 \(b)%") }
        if let t = s.temperature { p.append(String(format: "%.1f °C", t)) }
        if let m = s.cpuMHz { p.append("\(m) MHz") }
        return p.isEmpty ? "Live" : p.joined(separator: " · ")
    }

    // MARK: CPU

    private func cpuCard(_ s: SystemSnapshot) -> some View {
        Card {
            HStack {
                Label("CPU", systemImage: "cpu").font(.subheadline.weight(.semibold))
                Spacer()
                Text(SysFormat.percent(s.cpuLoad)).font(.title3.monospacedDigit().weight(.semibold))
            }
            if s.coreLoad.isEmpty {
                Text("Per-core load needs the dev firmware").font(.footnote).foregroundStyle(Color.elMute).padding(.top, 6)
            } else {
                ForEach(Array(s.coreLoad.enumerated()), id: \.offset) { i, load in
                    LabeledMeter(label: "Core \(i)", value: (load ?? 0) / 100, text: SysFormat.percent(load),
                                 color: i == 0 ? .elBlue : .elPurple)
                        .padding(.top, 8)
                }
                Sparkline(series: [
                    (model.sysHistory.map { $0.core0 }, Color.elBlue),
                    (model.sysHistory.map { $0.core1 }, Color.elPurple),
                ], maxValue: 100)
                .frame(height: 54)
                .padding(.top, 10)
                Text("Core 0 runs Bluetooth and the phone link, core 1 runs Bruce's UI.")
                    .font(.caption2).foregroundStyle(Color.elMute).padding(.top, 4)
            }
        }
    }

    // MARK: memory

    private func memoryCard(_ s: SystemSnapshot) -> some View {
        Card {
            HStack {
                Label("Memory", systemImage: "memorychip").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(SysFormat.bytes(s.internalFree)) free").font(.subheadline.monospacedDigit()).foregroundStyle(Color.elMute)
            }
            LabeledMeter(label: "Internal RAM", value: s.internalUsedFraction ?? 0,
                         text: s.internalTotal.map { "\(SysFormat.bytes($0 - (s.internalFree ?? 0))) / \(SysFormat.bytes($0))" } ?? SysFormat.bytes(s.internalFree) + " free",
                         color: pressureColor(s.memoryPressure))
                .padding(.top, 8)
            LabeledMeter(label: "PSRAM", value: s.psramUsedFraction ?? 0,
                         text: s.psramTotal.map { "\(SysFormat.bytes($0 - (s.psramFree ?? 0))) / \(SysFormat.bytes($0))" } ?? SysFormat.bytes(s.psramFree) + " free",
                         color: .elGreen)
                .padding(.top, 8)
            Sparkline(series: [(model.sysHistory.map { sample in sample.internalFree.map { Double($0) } }, pressureColor(s.memoryPressure))], maxValue: nil)
                .frame(height: 44)
                .padding(.top, 10)
            Text("Internal free over time").font(.caption2).foregroundStyle(Color.elMute).padding(.top, 2)
            VStack(spacing: 4) {
                KV("Largest internal block", SysFormat.bytes(s.internalLargestBlock))
                KV("Largest DMA block", SysFormat.bytes(s.dmaLargestBlock))
                KV("Lowest free since boot", SysFormat.bytes(s.internalMinFree))
                if let b = s.blePsram, b > 0 { KV("Bluetooth buffers moved to PSRAM", SysFormat.bytes(b)) }
            }
            .padding(.top, 10)
        }
    }

    // MARK: storage

    private func storageCard(_ s: SystemSnapshot) -> some View {
        Card {
            Label("Storage", systemImage: "internaldrive").font(.subheadline.weight(.semibold))
            LabeledMeter(label: "LittleFS", value: s.littlefsFraction ?? 0,
                         text: "\(SysFormat.bytes(s.littlefsUsed)) / \(SysFormat.bytes(s.littlefsTotal))", color: .elYellow)
                .padding(.top, 8)
            if s.sdTotal != nil {
                LabeledMeter(label: "SD card", value: s.sdFraction ?? 0,
                             text: "\(SysFormat.bytes(s.sdUsed)) / \(SysFormat.bytes(s.sdTotal))", color: .elAccent)
                    .padding(.top, 8)
            } else {
                Text("No SD card").font(.footnote).foregroundStyle(Color.elMute).padding(.top, 6)
            }
        }
    }

    // MARK: link

    private func linkCard(_ s: SystemSnapshot) -> some View {
        Card {
            HStack {
                Label("Phone link", systemImage: "antenna.radiowaves.left.and.right").font(.subheadline.weight(.semibold))
                Spacer()
                Text(s.link.state).font(.footnote).foregroundStyle(Color.elMute)
            }
            VStack(spacing: 4) {
                KV("Signal", s.link.rssi.map { "\($0) dBm" } ?? "–")
                KV("MTU", s.link.mtu.map(String.init) ?? "–")
                if let r = s.link.radioSummary { KV("Radio", r) }
                KV("Encrypted", (s.link.encrypted ?? false) ? "yes" : "no")
                KV("Connected for", SysFormat.uptime(s.link.connectedSeconds))
                KV("Sent", "\(SysFormat.bytes(s.link.txBytes)) · \(s.link.txMessages ?? 0) msgs")
                KV("Received", "\(SysFormat.bytes(s.link.rxBytes)) · \(s.link.rxMessages ?? 0) msgs")
                if let f = s.link.txFailures, f > 0 { KV("Send failures", "\(f)") }
                if let q = s.link.rxBacklogMax, q > 0 { KV("Largest receive backlog", SysFormat.bytes(q)) }
            }
            .padding(.top, 8)
        }
    }

    // MARK: services

    private func servicesSection(_ s: SystemSnapshot) -> some View {
        VStack(spacing: 0) {
            SectionHeader("Services · \(s.services.filter(\.on).count) running")
            Rows {
                ForEach(Array(s.services.sorted { $0.on && !$1.on }.enumerated()), id: \.element.id) { i, svc in
                    if i > 0 { RowDivider() }
                    HStack(spacing: 10) {
                        Circle().fill(svc.on ? Color.elGreen : Color.elCard2).frame(width: 8, height: 8)
                        Text(svc.name).foregroundStyle(svc.on ? Color.white : Color.elMute)
                        Spacer()
                        Text(svc.detail.isEmpty ? (svc.on ? "running" : "off") : svc.detail)
                            .font(.footnote).foregroundStyle(Color.elMute).lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: tasks

    private func tasksSection(_ s: SystemSnapshot) -> some View {
        VStack(spacing: 0) {
            SectionHeader("Tasks · \(s.tasks.count)")
            if !s.legacy {
                Seg(options: SystemSnapshot.TaskSort.allCases.map { ($0, $0.rawValue) }, selection: model.sysTaskSort) {
                    model.sysTaskSort = $0
                }
                .padding(.bottom, 8)
            }
            Rows {
                ForEach(Array(s.sortedTasks(s.legacy ? .name : model.sysTaskSort).enumerated()), id: \.element.id) { i, t in
                    if i > 0 { RowDivider() }
                    TaskRowView(task: t)
                }
            }
            Footnote("CPU is % of one core over the last second. Stack is what the task never used; below 512 B it is close to overflowing.")
        }
    }

    private func pressureColor(_ p: SystemSnapshot.Pressure) -> Color {
        switch p {
        case .ok, .unknown: return .elGreen
        case .high: return .elYellow
        case .critical: return .elRed
        }
    }
}

private struct TaskRowView: View {
    var task: SystemSnapshot.TaskInfo

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.name).font(.system(.subheadline, design: .monospaced))
                Text(detail).font(.caption).foregroundStyle(Color.elMute).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                if let cpu = task.cpu {
                    Text(SysFormat.percent(cpu)).font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(cpu >= 50 && !task.name.hasPrefix("IDLE") ? Color.elAccent : Color.white)
                }
                if let st = task.stackFree {
                    Text("stack \(SysFormat.bytes(st))").font(.caption.monospacedDigit())
                        .foregroundStyle(st < 512 ? Color.elRed : Color.elMute)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var detail: String {
        var p: [String] = []
        if let r = task.role { p.append(r) }
        if task.priority != nil || task.core != nil || !task.state.isEmpty {
            p.append("core \(task.core.map(String.init) ?? "any")")
            if let pr = task.priority { p.append("prio \(pr)") }
            if !task.stateLabel.isEmpty { p.append(task.stateLabel) }
        }
        return p.joined(separator: " · ")
    }
}

private struct PressureBadge: View {
    var pressure: SystemSnapshot.Pressure
    var body: some View {
        let (text, color): (String, Color) = {
            switch pressure {
            case .ok: return ("RAM OK", .elGreen)
            case .high: return ("RAM LOW", .elYellow)
            case .critical: return ("RAM CRITICAL", .elRed)
            case .unknown: return ("…", .elMute)
            }
        }()
        Text(text)
            .font(.system(size: 10, weight: .bold)).kerning(0.4)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

private struct LabeledMeter: View {
    var label: String
    var value: Double
    var text: String
    var color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.footnote)
                Spacer()
                Text(text).font(.footnote.monospacedDigit()).foregroundStyle(Color.elMute)
            }
            Meter(value: value, color: color)
        }
    }
}

private struct KV: View {
    var k: String
    var v: String
    init(_ k: String, _ v: String) {
        self.k = k
        self.v = v
    }
    var body: some View {
        HStack {
            Text(k).font(.footnote).foregroundStyle(Color.elMute)
            Spacer()
            Text(v).font(.footnote.monospacedDigit())
        }
    }
}

/// Minimal line chart: each series is drawn over the same x range; nil points are gaps.
private struct Sparkline: View {
    var series: [([Double?], Color)]
    /// Fixed top of the scale (e.g. 100 for %), nil = fit the data.
    var maxValue: Double?

    var body: some View {
        GeometryReader { g in
            let all = series.flatMap { $0.0.compactMap { $0 } }
            let top = maxValue ?? max(1, (all.max() ?? 1) * 1.1)
            let bottom: Double = maxValue == nil ? max(0, (all.min() ?? 0) * 0.9) : 0
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.elCard2.opacity(0.5))
                ForEach(Array(series.enumerated()), id: \.offset) { _, s in
                    path(s.0, size: g.size, top: top, bottom: bottom)
                        .stroke(s.1, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func path(_ values: [Double?], size: CGSize, top: Double, bottom: Double) -> Path {
        var p = Path()
        let n = max(values.count, 2)
        let span = max(top - bottom, 0.0001)
        var drawing = false
        for (i, v) in values.enumerated() {
            guard let v else {
                drawing = false
                continue
            }
            let x = size.width * CGFloat(i) / CGFloat(n - 1)
            let y = size.height * CGFloat(1 - (min(max(v, bottom), top) - bottom) / span)
            if drawing { p.addLine(to: CGPoint(x: x, y: y)) } else { p.move(to: CGPoint(x: x, y: y)) }
            drawing = true
        }
        return p
    }
}
