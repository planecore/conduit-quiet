import SwiftUI
import UIKit.UIGestureRecognizerSubclass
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

extension V2StatusStrip {
    /// Whether a button is there, under the clock. One that iOS has put in
    /// its menu still says where it is, by its own corner and not the screen's.
    func holds(_ middle: CGPoint, in width: CGFloat) -> Bool {
        middle.y > 60 && (edge == .trailing ? middle.x > width - self.width : middle.x < self.width)
    }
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
            guard let pan = gestureRecognizer as? QuietSidewaysPan else { return false }
            let isTaken = VoiceMessageRecorder.shared.isActive || ChatTextSelection.isShowing
                || MarkdownSelectionCoordinator.activeCoordinator?.isSelectionGestureActive == true
            return !isTaken && start.opens(
                pan.moved, at: ProcessInfo.processInfo.systemUptime, isRightToLeft: isRightToLeft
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

    func makeUIGestureRecognizer(context: Context) -> QuietSidewaysPan {
        let pan = QuietSidewaysPan()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.isRightToLeft = isRightToLeft
        pan.isRightToLeft = isRightToLeft
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: QuietSidewaysPan, context: Context) {
        context.coordinator.isRightToLeft = isRightToLeft
        pan.isRightToLeft = isRightToLeft
        pan.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ pan: QuietSidewaysPan, context: Context) {
        let sign: CGFloat = isRightToLeft ? -1 : 1
        // The page leaves from where it is, not from how far the finger had
        // to go first.
        if pan.state == .began { pan.setTranslation(.zero, in: pan.view) }
        let moved = pan.translation(in: pan.view).x * sign
        switch pan.state {
        case .began, .changed: onChange(.moved(moved))
        case .ended: onChange(.ended(moved, velocity: pan.velocity(in: pan.view).x * sign))
        case .cancelled, .failed: onChange(.ended(0, velocity: 0))
        default: break
        }
    }
}

/// A pan that keeps still until the finger has gone clearly sideways. A plain
/// one begins after ten points, which a thumb covers while it scrolls or taps.
/// It gives up the moment the finger goes another way, so a scroll that waits
/// for it isn't held.
final class QuietSidewaysPan: UIPanGestureRecognizer {
    var isRightToLeft = false
    private(set) var moved = CGPoint.zero
    private var origin = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first, numberOfTouches <= 1 else { return }
        origin = touch.location(in: nil)
        moved = .zero
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let touch = touches.first {
            let point = touch.location(in: nil)
            moved = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            switch QuietPanStart.verdict(moved, isRightToLeft: isRightToLeft) {
            case .wait: return
            case .notOurs:
                state = .failed
                return
            case .swipe: break
            }
        }
        super.touchesMoved(touches, with: event)
    }
}

/// How a touch began, and whether moving it opens the drawer.
struct QuietPanStart {
    enum Verdict { case wait, notOurs, swipe }

    var belongsToContent = false
    var began: TimeInterval = 0

    /// Held this long first, it is a hold: a menu, a selection, a recording.
    static let longestRest: TimeInterval = 0.5
    /// How far out the finger goes before the page follows it.
    static let distance: CGFloat = 24
    /// A finger resting on the glass wanders this far.
    static let slack: CGFloat = 8
    /// How much more sideways than up or down it goes.
    static let flatness: CGFloat = 2
    /// The part of a web page, from its leading edge, where the swipe is the
    /// drawer's. The rest is the page's own: its maps, charts and carousels.
    static let webShare: CGFloat = 0.45
    /// A web page with somewhere to go back to does so from its rim.
    static let webBackEdge: CGFloat = 24

    /// Out of the leading edge, far enough and nearly level.
    static func verdict(_ movement: CGPoint, isRightToLeft: Bool) -> Verdict {
        let out = isRightToLeft ? -movement.x : movement.x
        let across = abs(movement.y)
        guard max(abs(out), across) > slack else { return .wait }
        guard out > across * flatness else { return .notOurs }
        return out >= distance ? .swipe : .wait
    }

    func opens(_ movement: CGPoint, at now: TimeInterval, isRightToLeft: Bool) -> Bool {
        !belongsToContent && now - began < Self.longestRest
            && Self.verdict(movement, isRightToLeft: isRightToLeft) == .swipe
    }

    /// Let go of, the drawer opens when the finger flicked it out, or had
    /// taken it far enough and wasn't on its way back.
    static func staysOpen(after distance: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        if velocity > 500 { return distance > 24 }
        return velocity > -200 && distance > width * 0.4
    }

    /// Whether a web page keeps a swipe that starts `lead` points from its
    /// leading edge.
    static func webKeeps(_ lead: CGFloat, width: CGFloat, canGoBack: Bool) -> Bool {
        lead > width * webShare || (canGoBack && lead < webBackEdge)
    }

    /// Something under the finger moves sideways itself: a table scrolled
    /// along, a slider, the field being typed in, the far side of a web page,
    /// or a page that this swipe goes back from.
    @MainActor
    static func belongsToContent(_ touched: UIView?, at point: CGPoint, in window: UIWindow) -> Bool {
        if SidewaysScrollTouch.holdsBackSwipe(under: touched, at: point, in: window) { return true }
        var responder: UIResponder? = touched
        while let current = responder {
            switch current {
            case is UISlider, is UISwitch, is UISegmentedControl, is UITextField: return true
            case let text as UITextView where text.isEditable && text.isFirstResponder: return true
            case let stack as UINavigationController
                where stack.viewControllers.count > 1 && stack.interactivePopGestureRecognizer?.isEnabled == true:
                return true
            case let web as WKWebView:
                let x = web.convert(point, from: window).x
                let isRightToLeft = window.effectiveUserInterfaceLayoutDirection == .rightToLeft
                if webKeeps(isRightToLeft ? web.bounds.width - x : x, width: web.bounds.width,
                            canGoBack: web.allowsBackForwardNavigationGestures && web.canGoBack) { return true }
                responder = current.next
            default: responder = current.next
            }
        }
        return false
    }
}
