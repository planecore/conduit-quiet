import SwiftUI

/// How the window splits: three columns on a Duo's open screen and an iPad,
/// content plus a drawer on a cover screen, and a system tab bar with
/// toolbars on a regular iPhone.
struct QuietLayout: Equatable {
    /// The sidebar stands beside the content instead of in a drawer.
    let isOpen: Bool
    /// A Duo's strip beside the clock, where the rail stands. Nil elsewhere,
    /// and the rail takes a column of its own.
    let strip: V2StatusStrip?
    let width: CGFloat
    /// A regular iPhone: the system's tab bar and navigation bar stand in
    /// for the rail.
    let usesTabBar: Bool
    /// A Duo: iOS stands the toolbar buttons and the tab bar in its strip.
    let isDuo: Bool
    /// An open Duo held upright: iOS has no strip there, and stands the
    /// buttons in a bar at the top and the tabs at the foot.
    let isUpright: Bool
    /// What the bars take on the leading side, measured inside them. The left
    /// of two apps has no clock, so there its window tells of no strip.
    private let leadingBar: CGFloat

    static let uprightMinimumWidth: CGFloat = 600
    static let openMinimumWidth: CGFloat = 700
    static let openMinimumHeight: CGFloat = 500
    static let railMargin: CGFloat = 12

    /// `isFoldable`: this phone has shown a strip before. Part way through a
    /// fold it can be missing, and the shell must not change then.
    init(size: CGSize, insets: EdgeInsets, isPhone: Bool, isFoldable: Bool = false, leadingBar: CGFloat = 0) {
        self.leadingBar = leadingBar
        strip = V2StatusStrip(insets: insets, isPhone: isPhone)
        width = size.width + insets.leading + insets.trailing
        let height = size.height + insets.top + insets.bottom
        isOpen = width >= Self.openMinimumWidth && height >= Self.openMinimumHeight
        // No other phone is this wide upright, so a launch there is known too.
        isUpright = isPhone && strip == nil && !isOpen && width >= Self.uprightMinimumWidth && height > width
        isDuo = strip != nil || isUpright || (isPhone && isFoldable)
        usesTabBar = isPhone && !isDuo && !isOpen
    }

    /// The room the rail keeps clear at the content's trailing edge. The
    /// strip is already outside the safe area.
    var railInset: CGFloat {
        !isDuo && !usesTabBar ? QuietTheme.controlDiameter + Self.railMargin : 0
    }

    /// iOS stands the tab bar in the strip: the pages move for the drawer,
    /// and the tab view under them stays (see QuietDrawerStack).
    var pagesSlide: Bool { isDuo && !isUpright && !isOpen }

    var railTrailing: CGFloat {
        strip.map { $0.columnOuterMargin } ?? Self.railMargin
    }

    /// The left of two apps side by side on a Duo: its strip is on the side
    /// the drawer opens from, and stays where it is.
    var leadingStrip: CGFloat {
        guard pagesSlide else { return 0 }
        if let strip { return strip.edge == .leading ? strip.width : 0 }
        return Self.isStrip(leadingBar) ? leadingBar : 0
    }

    static func isStrip(_ leadingBar: CGFloat) -> Bool { leadingBar >= V2StatusStrip.minimumWidth }

    var drawerWidth: CGFloat { min(360, ((width - leadingStrip) * (leadingStrip > 0 ? 0.74 : 0.65)).rounded()) }

    var sidebarWidth: CGFloat { min(340, (width * 0.30).rounded()) }
}

/// The page as a card over the drawer: out to the screen's edges, which a
/// plain clip would stop short of.
struct QuietCardShape: Shape {
    var radius: CGFloat
    let insets: EdgeInsets
    /// How far the card is out. Nil: the page itself, wherever it is.
    var x: CGFloat?
    /// All that the card leaves in sight (an even-odd fill). Without `x`
    /// that is everything.
    var isCutOut = false
    /// The strip at the leading edge is no part of what is cut.
    var sparesStrip = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(radius, x ?? 0) }
        set {
            radius = newValue.first
            if x != nil { x = newValue.second }
        }
    }

    func path(in rect: CGRect) -> Path {
        // Mirrored with the layout, so leading is always the left here.
        let out = CGRect(
            x: rect.minX - insets.leading, y: rect.minY - insets.top,
            width: rect.width + insets.leading + insets.trailing, height: rect.height + insets.top + insets.bottom
        )
        let card = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .continuous)
            .path(in: out.offsetBy(dx: x ?? 0, dy: 0))
        guard isCutOut else { return card }
        let left = sparesStrip ? rect.minX : out.minX
        var path = Path(CGRect(x: left, y: out.minY, width: out.maxX - left, height: out.height))
        if x != nil { path.addPath(card) }
        return path
    }
}

/// Moves the content aside for the drawer without laying it out again: a
/// plain offset changes the safe area under it, and the transcript reflows.
struct QuietSlide: GeometryEffect {
    var x: CGFloat

    var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// The swipe in from the leading edge that opens the drawer. UIKit's own
/// edge recognizer, so the transcript under it goes on scrolling.
struct QuietEdgePan: UIGestureRecognizerRepresentable {
    enum Phase { case moved(CGFloat), ended(CGFloat, velocity: CGFloat) }

    let isRightToLeft: Bool
    let isEnabled: Bool
    let onChange: (Phase) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let pan = UIScreenEdgePanGestureRecognizer()
        pan.edges = isRightToLeft ? .right : .left
        pan.isEnabled = isEnabled
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        pan.edges = isRightToLeft ? .right : .left
        pan.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        let sign: CGFloat = isRightToLeft ? -1 : 1
        let moved = pan.translation(in: pan.view).x * sign
        switch pan.state {
        case .began, .changed: onChange(.moved(moved))
        case .ended: onChange(.ended(moved, velocity: pan.velocity(in: pan.view).x * sign))
        case .cancelled, .failed: onChange(.ended(0, velocity: 0))
        default: break
        }
    }
}
