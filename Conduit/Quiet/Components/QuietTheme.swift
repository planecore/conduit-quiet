import SwiftUI

/// Quiet's colors, spacing and motion. Upstream's `Theme.swift` keeps its
/// own; the few upstream views Quiet shows get the accent and the flat
/// background through the hooks listed in docs/quiet/UPSTREAM_TOUCHES.md.
enum QuietTheme {
    static let background = Color("Quiet/background")
    /// Behind the groups of a form.
    static let formBackground = Color(uiColor: .systemGroupedBackground)
    static let agentBubble = Color("Quiet/surfaceAgentBubble")
    static let userBubble = Color("Quiet/surfaceUserBubble")
    static let selection = Color("Quiet/selection")
    static let separator = Color("Quiet/separator")
    static let textPrimary = Color("Quiet/textPrimary")
    static let textSecondary = Color("Quiet/textSecondary")
    static let accent = Color("Quiet/accent")
    static let positive = Color("Quiet/positive")
    static let negative = Color("Quiet/negative")
    /// Behind the agent's picture.
    static let faceBackground = Color("Quiet/faceBackground")
    static let warmCard = Color("Quiet/warmCard")
    /// Behind an app that has no picture yet; each app keeps its own.
    static let covers = ["Clay", "Sun", "Leaf", "Sea", "Sky", "Plum"].map { Color("Quiet/cover\($0)") }
    /// The same one each time for the same words.
    static func cover(for key: String) -> Color {
        let sum = key.unicodeScalars.reduce(UInt32(5381)) { $0 &* 33 &+ $1.value }
        return covers[Int(sum % UInt32(covers.count))]
    }

    /// The accent handed to upstream's views, whatever Settings holds. The
    /// saved choice is never written, so the full UI keeps it.
    static let conduitAccent: ConduitAccent = CustomAccentColor(hex: "#2962CD").map(ConduitAccent.custom)
        ?? .preset(.blue)

    static let bubbleRadius: CGFloat = 26
    static let coverRadius: CGFloat = 22
    /// The page's corners beside the open drawer, close to the screen's own.
    static let cardRadius: CGFloat = 54
    /// Bubbles and the composer sit this far in from the content's edges.
    static let chatMargin: CGFloat = 16
    static let pageMargin: CGFloat = 20

    static let controlDiameter: CGFloat = 48
    static let controlGap: CGFloat = 12

    static let motion: Animation = .smooth(duration: 0.35)

    /// `motion`, or a plain short fade when Reduce Motion is on.
    static func motion(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : motion
    }
}

extension View {
    /// Floating chrome only: rail buttons, the tab capsule, the composer,
    /// the drawer's bottom bar and the name pill. Content stays flat.
    @ViewBuilder
    func quietGlass(in shape: some Shape, interactive: Bool = true) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(QuietTheme.background, in: shape)
                .overlay { shape.stroke(QuietTheme.separator, lineWidth: 1) }
        }
    }
}
