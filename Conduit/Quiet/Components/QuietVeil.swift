import SwiftUI

/// The page's own color over what scrolls under a floating bar, fading out
/// at the bar's open edge. The bot's face and name, the composer and the
/// button to the latest message float over the chat: without it they stood
/// on the words passing under them.
struct QuietVeil: View {
    enum Side { case top, bottom }

    let side: Side
    /// How far past the bar's own frame it stays solid: the name's second
    /// line grows over the chat without moving it.
    var reach: CGFloat = 0
    /// The length it fades over, beyond the solid part.
    var fade: CGFloat = 22

    var body: some View {
        let solid = QuietTheme.background, clear = QuietTheme.background.opacity(0)
        VStack(spacing: 0) {
            if side == .bottom {
                LinearGradient(colors: [clear, solid], startPoint: .top, endPoint: .bottom).frame(height: fade)
                    .allowsHitTesting(false)
            }
            // What it hides can't be touched through it: a tap beside the
            // bot's name answered an approval that had scrolled under it.
            solid.contentShape(Rectangle()).onTapGesture {}
            if side == .top {
                LinearGradient(colors: [solid, clear], startPoint: .top, endPoint: .bottom).frame(height: fade)
                    .allowsHitTesting(false)
            }
        }
        .padding(side == .top ? .bottom : .top, -(reach + fade))
        .ignoresSafeArea(edges: side == .top ? [.top, .horizontal] : [.bottom, .horizontal])
        .accessibilityHidden(true)
    }
}

/// Behind the bot's face over a chat: solid down to the foot of the name's
/// pill, with its second line when one shows.
struct QuietHeaderVeil: View {
    let model: QuietShellModel
    var isOverChat = true

    @ScaledMetric(relativeTo: .footnote) private var lineHeight: CGFloat = Self.line

    /// The name's second line at the usual text size.
    static let line: CGFloat = 18
    /// The room the header keeps under the name's pill.
    static let foot: CGFloat = 8
    static let fade: CGFloat = 14

    /// How far under the header the veil ends with the second line showing,
    /// and a hair: where a sent message stops to be clear of it. It grows
    /// with the text as the line does. Fixed at the usual size's 26 pt, a
    /// sent message's first line stood under the veil at the large sizes.
    nonisolated static var clearance: CGFloat {
        UIFontMetrics(forTextStyle: .footnote).scaledValue(for: line) - foot + fade + 2
    }

    var body: some View {
        let header = model.header
        let hasLine = header.status.text != nil || (isOverChat && header.chatTitle != nil)
        // Solid to the pill's foot, which the second line moves down over
        // the chat; a sent message stops clear of the fade under that
        // (`TranscriptScroller.quietPhoneTopGap`).
        QuietVeil(side: .top, reach: (hasLine ? lineHeight : 0) - Self.foot, fade: Self.fade)
            .animation(.easeOut(duration: 0.2), value: hasLine)
    }
}

/// Behind the button to the latest message, which stands over the chat
/// above the composer: the words under it fade out instead of being cut by it.
struct QuietJumpVeil: View {
    static let height: CGFloat = 92

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: QuietTheme.background.opacity(0), location: 0),
                .init(color: QuietTheme.background.opacity(0.92), location: 0.55),
                .init(color: QuietTheme.background, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .ignoresSafeArea(edges: .horizontal)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension ToolbarContent {
    /// Kept in the bar when there is no room for all of it: the others go
    /// into the system's menu first. A Duo's strip is short over a keyboard
    /// with a Live Activity in it.
    @ToolbarContentBuilder
    func quietStaysInBar() -> some ToolbarContent {
        if #available(iOS 27, *) { visibilityPriority(.high) } else { self }
    }
}
