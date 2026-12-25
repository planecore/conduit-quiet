import SwiftUI

/// The sidebar button's two lines, with a dot while something is unread.
struct QuietSidebarGlyph: View {
    let isUnread: Bool

    var body: some View {
        Image(systemName: "equal")
            .font(.system(size: 24))
            .overlay(alignment: .topTrailing) {
                if isUnread {
                    Circle()
                        .fill(QuietTheme.accent)
                        .frame(width: 8, height: 8)
                        .offset(x: 10, y: -10)
                }
            }
    }
}

struct QuietSidebarButton: View {
    let isUnread: Bool
    /// Asked here, so only the button draws again.
    let isShown: () -> Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { QuietSidebarGlyph(isUnread: isUnread) }
            .accessibilityLabel(isShown() ? Text("Hide sidebar") : Text("Show sidebar"))
            .accessibilityValue(isUnread ? Text("Unread messages") : Text(verbatim: ""))
    }
}

struct QuietActivityButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "checklist") }
            .accessibilityLabel(Text("Activity"))
    }
}

/// One floating control of the rail where no system strip draws it.
struct QuietRailCircle<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .labelStyle(.iconOnly)
            .font(.system(size: 20))
            .foregroundStyle(QuietTheme.textPrimary)
            .frame(width: QuietTheme.controlDiameter, height: QuietTheme.controlDiameter)
            .contentShape(Circle())
            .quietGlass(in: Circle())
    }
}

/// The four tabs in a capsule at the foot of the rail.
struct QuietTabRail: View {
    let selected: QuietTab?
    let select: (QuietTab) -> Void

    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            ForEach(QuietTab.allCases) { tab in
                Button {
                    if selected != tab { Haptics.selection() }
                    select(tab)
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 20))
                        .symbolVariant(.none)
                        .foregroundStyle(QuietTheme.textPrimary)
                        .frame(width: 48, height: 60)
                        .background {
                            if selected == tab {
                                Capsule()
                                    .fill(QuietTheme.textPrimary.opacity(0.1))
                                    .padding(4)
                                    .matchedGeometryEffect(id: "selection", in: selection)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tab.title))
                .accessibilityAddTraits(selected == tab ? .isSelected : [])
                .accessibilityShowsLargeContentViewer {
                    Label(tab.title, systemImage: tab.symbol)
                }
            }
        }
        .quietGlass(in: Capsule())
        .animation(QuietTheme.motion(reduceMotion: reduceMotion), value: selected)
    }
}
