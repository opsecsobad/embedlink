import SwiftUI
import EmbedLinkCore

/// Bottom tab bar with room for six tabs (UITabBar shows five on an iPhone and hides the rest behind "More").
/// Looks like the system bar: material background, hairline, SF Symbols, accent tint.
struct ElTabBar: View {
    @Binding var selection: AppModel.Tab
    var agentActive: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppModel.Tab.allCases, id: \.self) { tab in
                Button {
                    if selection != tab { UISelectionFeedbackGenerator().selectionChanged() }
                    selection = tab
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 20, weight: .medium))
                                .symbolEffect(.bounce, value: selection == tab)
                                .frame(height: 26)
                            if tab == .agent && agentActive {
                                Circle()
                                    .fill(Color.elGreen)
                                    .frame(width: 8, height: 8)
                                    .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
                                    .offset(x: 5, y: -1)
                            }
                        }
                        Text(tab.title)
                            .font(Pix.font(10, .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(selection == tab ? AnyShapeStyle(Color.elAccent) : AnyShapeStyle(Color.elMute))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.top, 7)
        .padding(.bottom, 2)
        .background(Pix.ink)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5) }
    }
}

extension AppModel.Tab {
    var title: String {
        switch self {
        case .home: return "Home"
        case .remotes: return "Remotes"
        case .finder: return "Finder"
        case .wardrive: return "Wardrive"
        case .terminal: return "Terminal"
        case .screen: return "Screen"
        case .agent: return "Agent"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .remotes: return "av.remote.fill"
        case .finder: return "dot.radiowaves.left.and.right"
        case .wardrive: return "mappin.and.ellipse"
        case .terminal: return "terminal.fill"
        case .screen: return "display"
        case .agent: return "sparkles"
        }
    }
}
