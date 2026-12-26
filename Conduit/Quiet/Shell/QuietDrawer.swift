import SwiftUI

/// Where the drawer stands. Only the views that move with it read it, so
/// opening it leaves the chat, the tabs and the toolbars undrawn.
@MainActor @Observable
final class QuietDrawer {
    private(set) var isOpen = false
    /// How far it is out while a finger moves it.
    private(set) var drag: CGFloat?
    /// Any part of it shows, the way in and out included.
    private(set) var isOut = false

    func offset(_ width: CGFloat) -> CGFloat { drag ?? (isOpen ? width : 0) }

    func set(open: Bool, _ animation: Animation) {
        if open, !isOut { isOut = true }
        withAnimation(animation) {
            isOpen = open
            drag = nil
        } completion: { [self] in
            if !isOpen, drag == nil, isOut { isOut = false }
        }
    }

    func move(to distance: CGFloat) {
        if !isOut { isOut = true }
        drag = distance
    }

    /// At once, where the layout has no drawer.
    func close() {
        if isOpen { isOpen = false }
        if drag != nil { drag = nil }
        if isOut { isOut = false }
    }
}

/// The sidebar in its drawer, and the page as a card that slides off it.
///
/// iOS places a tab bar in a Duo's strip by where the tab view stands on the
/// screen, and at times it does so while the drawer is out: the bar then
/// moved with the page, or fell to the foot for a moment. There the tab view
/// stays put (`pagesSlide`). Its pages move inside it (`QuietPageSlide`), and
/// the sidebar stands over them, cut along the card's edge.
struct QuietDrawerStack<Sidebar: View, Content: View>: View {
    let drawer: QuietDrawer
    let width: CGFloat
    /// The sidebar has a column of its own instead.
    let isOff: Bool
    let pagesSlide: Bool
    /// The page's empty strip on this side, which the card leaves behind.
    var leadingStrip: CGFloat = 0
    let motion: Animation
    let sidebar: (_ isShown: Bool) -> Sidebar
    let content: Content

    @Environment(\.layoutDirection) private var layoutDirection
    /// Measured on the page itself: a bar around it changes them.
    @State private var insets = EdgeInsets()

    private var offset: CGFloat { isOff ? 0 : drawer.offset(width) }
    /// The card's edge starts at the screen's and ends at the sidebar's.
    private var cardOffset: CGFloat { offset * (1 + leadingStrip / max(width, 1)) }
    private var sign: CGFloat { layoutDirection == .rightToLeft ? -1 : 1 }

    var body: some View {
        let isOut = drawer.isOut && !isOff
        // One radius all the way: the screen's own corners hide it at rest.
        let radius = isOut ? QuietTheme.cardRadius : 0
        ZStack(alignment: .leading) {
            if !isOff {
                sidebar(isOut)
                    .frame(width: width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background {
                        if pagesSlide { QuietTheme.background.ignoresSafeArea() }
                    }
                    .overlay {
                        if pagesSlide {
                            QuietCardShape(radius: radius, insets: insets, x: cardOffset)
                                .fill(QuietTheme.background)
                                .shadow(color: .black.opacity(isOut ? 0.12 : 0), radius: 18, x: -4)
                                .allowsHitTesting(false)
                        }
                    }
                    .clipShape(
                        QuietCardShape(radius: radius, insets: insets, x: pagesSlide ? cardOffset : nil, isCutOut: true,
                                       sparesStrip: leadingStrip > 0),
                        style: FillStyle(eoFill: true)
                    )
                    .allowsHitTesting(drawer.isOpen)
                    .accessibilityHidden(!drawer.isOpen)
                    // The list's rows answer VoiceOver by themselves, even
                    // under the card, so at rest it waits off the screen.
                    .offset(x: isOut ? 0 : -2_000 * sign)
                    .zIndex(pagesSlide ? 1 : 0)
            }
            content
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
                // Every page paints its own background, corners included.
                .clipShape(QuietCardShape(radius: pagesSlide ? 0 : radius, insets: insets))
                .background {
                    card(radius)
                        .fill(QuietTheme.background)
                        .shadow(color: .black.opacity(isOut && !pagesSlide ? 0.12 : 0), radius: 18, x: -4)
                        .ignoresSafeArea()
                }
                .overlay {
                    if isOut {
                        card(radius)
                            .fill(QuietTheme.background)
                            .opacity(0.5 * min(1, offset / width))
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                // The slide moves only the drawing: touches would still land
                // where the page was, over the drawer's list.
                .allowsHitTesting(!drawer.isOpen)
                .accessibilityHidden(drawer.isOpen)
                .modifier(QuietSlide(x: pagesSlide ? 0 : offset * sign).ignoredByLayout())
                .zIndex(0)
            if drawer.isOpen, !isOff {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { drawer.set(open: false, motion) }
                    .gesture(closeDrag)
                    .padding(.leading, width)
                    .ignoresSafeArea(edges: [.vertical, .trailing])
                    .accessibilityHidden(true)
                    .zIndex(2)
            }
        }
        // Behind the card's round corners too.
        .background(QuietTheme.background.ignoresSafeArea())
    }

    private func card(_ radius: CGFloat) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .continuous)
    }

    private var closeDrag: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { drawer.move(to: min(width, max(0, width + $0.translation.width * sign))) }
            .onEnded { value in
                drawer.set(open: width + value.predictedEndTranslation.width * sign > width / 2, motion)
            }
    }
}

/// A page inside the tab view, out of the drawer's way.
struct QuietPageSlide: ViewModifier {
    let drawer: QuietDrawer
    /// Nil where the whole tab view slides, or nothing does.
    let width: CGFloat?
    let motion: Animation

    @Environment(\.layoutDirection) private var layoutDirection
    /// A page drawn for the first time as the drawer closes would start where
    /// the slide ends. It starts on the card's edge, and leaves with it.
    @State private var hasStarted = false

    func body(content: Content) -> some View {
        let x = width.map { hasStarted || !drawer.isOut ? drawer.offset($0) : $0 } ?? 0
        content
            .modifier(QuietSlide(x: layoutDirection == .rightToLeft ? -x : x).ignoredByLayout())
            .onAppear {
                guard !hasStarted else { return }
                withAnimation(motion) { hasStarted = true }
            }
    }
}

/// The swipe that opens the drawer.
struct QuietDrawerSwipe: ViewModifier {
    let drawer: QuietDrawer
    let width: CGFloat
    let isEnabled: Bool
    let motion: Animation

    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        content.gesture(QuietDrawerPan(
            isRightToLeft: layoutDirection == .rightToLeft,
            isEnabled: isEnabled && !drawer.isOpen
        ) { phase in
            switch phase {
            case .moved(let distance): drawer.move(to: min(width, max(0, distance)))
            case .ended(let distance, let velocity):
                drawer.set(open: QuietPanStart.staysOpen(after: distance, velocity: velocity, width: width), motion)
            }
        })
    }
}

/// Stays in sight beside the open drawer, faint and out of reach.
struct QuietDimsBesideDrawer: ViewModifier {
    let drawer: QuietDrawer

    func body(content: Content) -> some View {
        content
            .disabled(drawer.isOpen)
            .opacity(drawer.isOpen ? 0.5 : 1)
    }
}
