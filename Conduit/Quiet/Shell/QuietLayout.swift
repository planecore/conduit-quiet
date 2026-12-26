import SwiftUI
import WebKit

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

    /// The toolbar's buttons stand beside the clock.
    var isInStrip: Bool { isDuo && !isUpright }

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

/// The sideways swipe that opens the drawer, from anywhere on the page: iOS's
/// own edge recognizer takes only touches that begin on the screen's rim.
/// Whatever else the touch could be for goes first (`QuietPanStart`).
struct QuietDrawerPan: UIGestureRecognizerRepresentable {
    enum Phase { case moved(CGFloat), ended(CGFloat, velocity: CGFloat) }

    let isRightToLeft: Bool
    let isEnabled: Bool
    let onChange: (Phase) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isRightToLeft = false
        private var start = QuietPanStart()

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = touch.window else { return false }
            let point = touch.location(in: window)
            start = QuietPanStart(
                belongsToContent: QuietPanStart.belongsToContent(touch.view, at: point, in: window),
                began: touch.timestamp
            )
            return !start.belongsToContent
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let isTaken = VoiceMessageRecorder.shared.isActive || ChatTextSelection.isShowing
                || MarkdownSelectionCoordinator.activeCoordinator?.isSelectionGestureActive == true
            let moved = pan.translation(in: pan.view)
            return !isTaken && start.opens(
                moved == .zero ? pan.velocity(in: pan.view) : moved,
                at: ProcessInfo.processInfo.systemUptime, isRightToLeft: isRightToLeft
            )
        }

        /// A scroll waits until this knows it isn't one of its swipes: as
        /// soon as the finger moves.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.isRightToLeft = isRightToLeft
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isRightToLeft = isRightToLeft
        pan.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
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

/// How a touch began, and whether moving it opens the drawer.
struct QuietPanStart {
    var belongsToContent = false
    var began: TimeInterval = 0

    /// Held this long first, it is a hold: a menu, a selection, a recording.
    static let longestRest: TimeInterval = 0.5

    /// Out of the leading edge, and clearly more sideways than up or down.
    func opens(_ movement: CGPoint, at now: TimeInterval, isRightToLeft: Bool) -> Bool {
        let out = isRightToLeft ? -movement.x : movement.x
        return !belongsToContent && now - began < Self.longestRest && out > abs(movement.y) * 1.2
    }

    /// Something under the finger moves sideways itself: a table scrolled
    /// along, a slider, the field being typed in, a web page, or a page that
    /// this swipe goes back from.
    @MainActor
    static func belongsToContent(_ touched: UIView?, at point: CGPoint, in window: UIWindow) -> Bool {
        if SidewaysScrollTouch.holdsBackSwipe(under: touched, at: point, in: window) { return true }
        var responder: UIResponder? = touched
        while let current = responder {
            switch current {
            case is UISlider, is UISwitch, is UISegmentedControl, is UITextField, is WKWebView: return true
            case let text as UITextView where text.isEditable && text.isFirstResponder: return true
            case let stack as UINavigationController
                where stack.viewControllers.count > 1 && stack.interactivePopGestureRecognizer?.isEnabled == true:
                return true
            default: responder = current.next
            }
        }
        return false
    }
}
