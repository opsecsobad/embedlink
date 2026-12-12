import SwiftUI
import EmbedLinkCore

// Colors and small building blocks matching emulator.html (`:root`, .card, .rows, .tile, .pill, .chip, .seg, .badge).

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b: Double
        if s.count == 3 {
            r = Double((v >> 8) & 0xF) / 15
            g = Double((v >> 4) & 0xF) / 15
            b = Double(v & 0xF) / 15
        } else {
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    static let elBG = Pix.night
    static let elCard = Pix.dusk
    static let elCard2 = Pix.shellEdge
    static let elAccent = Color(hex: "#ff7a1a")
    static let elBlue = Color(hex: "#0a84ff")
    static let elGreen = Pix.mint
    static let elRed = Pix.rose
    static let elPurple = Color(hex: "#bf5af2")
    static let elYellow = Color(hex: "#ffd60a")
    static let elMute = Pix.haze

    /// Finder heat 0…1 → blue…red (emulator `heatCol`).
    static func heat(_ q: Double) -> Color {
        Color(hue: Heat.hue(q) / 360, saturation: 0.9, brightness: 0.95)
    }

    static func security(_ s: String) -> Color {
        switch s {
        case "OPEN": return .elGreen
        case "WEP": return .elRed
        case "WPA3": return .elPurple
        default: return .elYellow
        }
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(Color.elCard, in: PixelFrame(step: 3))
    }
}

/// Grouped rows container (`.rows`). Put `RowDivider()` between rows or use `RowsList`.
struct Rows<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.elCard, in: PixelFrame(step: 3))
            .clipShape(PixelFrame(step: 3))
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(Color.elCard2).frame(height: 0.5).padding(.leading, 14) }
}

struct RowView<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle, !subtitle.isEmpty { Text(subtitle).font(Pix.font(14)).foregroundStyle(Color.elMute) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 46)
    }
}

extension RowView where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct IconSquare: View {
    var symbol: String
    var color: Color
    var size: CGFloat = 32
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: PixelFrame(step: 3))
    }
}

struct SectionHeader: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(Pix.font(14, .semibold))
            .foregroundStyle(Color.elMute)
            .padding(.horizontal, 4)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Footnote: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Pix.font(14)).foregroundStyle(Color.elMute).padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PillButton: View {
    var title: String
    var accent = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Pix.font(14, .semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(accent ? Color.elAccent : Pix.cream)
                .background(accent ? Color.elAccent.opacity(0.16) : Color.elCard2, in: PixelFrame(step: 2))
        }
        .buttonStyle(.plain)
    }
}

/// The visual of a full-width button, without the Button wrapper — use inside a NavigationLink.
struct BigButtonLabel: View {
    var title: String
    var color: Color = .elAccent
    var secondary = false
    var systemImage: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let systemImage { Image(systemName: systemImage) }
            Text(title)
        }
        .font(Pix.font(17, .semibold))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .foregroundStyle(secondary ? Color.elAccent : Pix.night)
        .background(secondary ? Color.elCard : color, in: PixelFrame(step: 3))
    }
}

/// Full-width button (`.btn` / `.btn.sec`).
struct BigButton: View {
    var title: String
    var color: Color = .elAccent
    var secondary = false
    var systemImage: String? = nil
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            BigButtonLabel(title: title, color: color, secondary: secondary, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }
}

struct Chip: View {
    var title: String
    var on = false
    var action: (() -> Void)? = nil
    var body: some View {
        let label = Text(title)
            .font(Pix.font(14))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .foregroundStyle(on ? Pix.ink : Pix.cream)
            .background(on ? Color.elAccent : Color.elCard2, in: PixelFrame(step: 2))
        if let action {
            Button(action: action) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

/// Segmented control styled like `.seg`.
struct Seg<T: Hashable>: View {
    var options: [(T, String)]
    var selection: T
    var onSelect: (T) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                Button { onSelect(opt.0) } label: {
                    Text(opt.1)
                        .font(Pix.font(14, .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .background(opt.0 == selection ? Color(hex: "#636366") : Color.clear,
                                    in: PixelFrame(step: 3))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.elCard, in: PixelFrame(step: 3))
    }
}

/// Storage badge (`.badge.b-*`); tappable to move the file.
struct WhereBadge: View {
    var location: StorageLocation
    var busy = false
    var onTap: (() -> Void)? = nil

    var colors: (Color, Color) {
        switch location {
        case .device: return (Color.elYellow.opacity(0.15), Color.elYellow)
        case .phone: return (Color.elBlue.opacity(0.18), Color(hex: "#64b5ff"))
        case .both: return (Color.elGreen.opacity(0.16), Color(hex: "#4ce37a"))
        case .sd: return (Color.white.opacity(0.1), Color(hex: "#cccccc"))
        }
    }

    var body: some View {
        let label = Group {
            if busy {
                ProgressView().controlSize(.mini).frame(width: 30)
            } else {
                Text(location.badge).font(.system(size: 10, weight: .bold)).kerning(0.4)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(colors.1)
        .background(colors.0, in: PixelFrame(step: 3))
        if let onTap, location != .sd {
            Button(action: onTap) { label }.buttonStyle(.plain).accessibilityHint("Move file")
        } else {
            label
        }
    }
}

struct Meter: View {
    var value: Double
    var color: Color = .white
    var gradient: [Color]? = nil
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.elCard2)
                Group {
                    if let gradient {
                        Capsule().fill(LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing))
                    } else {
                        Capsule().fill(color)
                    }
                }
                .frame(width: max(0, min(1, value)) * g.size.width)
            }
        }
        .frame(height: 6)
    }
}

/// Wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width {
                x = 0
                y += lineH + spacing
                lineH = 0
            }
            x += s.width + spacing
            maxX = max(maxX, x - spacing)
            lineH = max(lineH, s.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                x = bounds.minX
                y += lineH + spacing
                lineH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}

/// Scrollable page with the large title (`.lt`) used by every tab.
struct Page<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
        }
        .background(Color.elBG)
        .navigationTitle(title)
    }
}

extension StorageLocation {
    /// Seg labels used in Settings and the save sheet.
    static let segOptions: [(StorageLocation, String)] = [(.device, "💾 Device"), (.phone, "📱 iPhone"), (.both, "Both")]
}

/// v0.11 list theme row: small pixel icon, title, subtitle, chevron (Flipper-style lists).
struct PixListRowLabel: View {
    var title: String
    var subtitle: String
    var symbol: String
    var color: Color
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(Pix.ink, in: PixelFrame(step: 3))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Pix.font(17, .semibold)).foregroundStyle(Pix.cream)
                Text(subtitle).font(Pix.font(13)).foregroundStyle(Pix.haze).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(">").font(Pix.font(18, .bold)).foregroundStyle(Pix.haze)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}
