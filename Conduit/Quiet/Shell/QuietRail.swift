import SwiftUI

/// Something is unread behind the sidebar button: a dot on its rim. It lies
/// over the glass, since iOS cuts what is inside to the glass's shape while
/// it's pressed.
struct QuietUnreadDot: View {
    var body: some View {
        Circle().fill(QuietTheme.accent).frame(width: 8, height: 8)
    }

    /// From the middle of a button this wide.
    static func offset(diameter: CGFloat) -> CGSize {
        CGSize(width: diameter * 0.4375, height: diameter * -0.29)
    }
}

/// The two lines that open the sidebar.
struct QuietSidebarButton: View {
    let isUnread: Bool
    /// The button's own glass, with the dot over it. Nil where the toolbar
    /// draws the button.
    let diameter: CGFloat?
    /// Asked here, so only the button draws again.
    let isShown: () -> Bool
    /// Told, where the toolbar draws the button, whether it has room for it.
    var isInBar: (Bool) -> Void = { _ in }
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let lines = Image(systemName: "equal").font(.system(size: 24))
            if let diameter {
                lines
                    .foregroundStyle(QuietTheme.textPrimary)
                    .frame(width: diameter, height: diameter)
                    .contentShape(Circle())
                    .quietGlass(in: Circle())
                    .overlay {
                        if isUnread { QuietUnreadDot().offset(QuietUnreadDot.offset(diameter: diameter)) }
                    }
            } else {
                lines.background {
                    QuietBarMenuEntry(
                        title: isShown() ? String(localized: "Hide sidebar") : String(localized: "Show sidebar"),
                        symbol: "equal", action: action, isInBar: isInBar
                    )
                }
            }
        }
        .modifier(QuietOwnGlassPress(isOn: diameter != nil))
        .accessibilityLabel(isShown() ? Text("Hide sidebar") : Text("Show sidebar"))
        .accessibilityValue(isUnread ? Text("Unread messages") : Text(verbatim: ""))
    }
}

/// A button that is its own glass: the glass answers the press, so the button
/// doesn't fade as well.
private struct QuietOwnGlassPress: ViewModifier {
    let isOn: Bool

    private struct Style: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label }
    }

    func body(content: Content) -> some View {
        if isOn { content.buttonStyle(Style()) } else { content }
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
