import SwiftUI
import UIKit

/// Moves the bot's face aside when the navigation bar's buttons reach it.
///
/// The face stands in the bar's own row, between its buttons, and the system
/// moves those: on an open Duo held upright each Live Activity beside the
/// clock pushes the trailing ones further in, onto a face that kept to the
/// middle. The system builds a bar's buttons itself, so nothing put inside
/// one says where it is: the bar is asked (`QuietBarButtons`).
struct QuietClearsBarItems: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    /// The middle of the face where the page puts it, in the window.
    @State private var middle: CGFloat?
    /// Where the bar's trailing buttons start.
    @State private var buttonsStart: CGFloat?
    @State private var mark = QuietBarMark()

    static let faceRadius: CGFloat = 34
    static let gap: CGFloat = 10

    /// How far the face moves: never toward the buttons, and no further
    /// than keeps it whole on the screen.
    nonisolated static func shift(middle: CGFloat, buttonsStart: CGFloat) -> CGFloat {
        let wanted = min(0, buttonsStart - gap - (middle + faceRadius))
        return max(wanted, min(0, faceRadius + gap - middle))
    }

    func body(content: Content) -> some View {
        // Left to right only: the bar's own order turns in the other.
        let shift: CGFloat = {
            guard direction == .leftToRight, let middle, let buttonsStart else { return 0 }
            return Self.shift(middle: middle, buttonsStart: buttonsStart)
        }()
        content
            .offset(x: shift)
            .animation(.easeOut(duration: 0.2), value: shift)
            // Outside the offset: where the page puts it, not where it was moved to.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX.rounded() } action: {
                middle = $0
                read()
            }
            .background { QuietBarMarkView(mark: mark, moved: read).accessibilityHidden(true) }
            // The system slides the bar's buttons as a Live Activity comes
            // or goes, and tells nobody: read as the app comes back, and
            // again as the move ends.
            .task(id: middle) { await readAgainSoon() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await readAgainSoon() }
            }
    }

    private func read() {
        guard let view = mark.view, let middle else { return }
        let start = QuietBarButtons.trailingStart(near: view, after: middle)
        if start != buttonsStart { buttonsStart = start }
    }

    private func readAgainSoon() async {
        read()
        for pause in [0.3, 0.7, 1.5] {
            guard (try? await Task.sleep(for: .seconds(pause))) != nil else { return }
            read()
        }
    }
}

/// Where a navigation bar's buttons are, read off the bar itself.
@MainActor
enum QuietBarButtons {
    /// The leading edge, in the window, of the first bar button that
    /// starts past `middle` in the bar over `view`. Nil with none there.
    static func trailingStart(near view: UIView, after middle: CGFloat) -> CGFloat? {
        guard let window = view.window else { return nil }
        let row = view.convert(view.bounds, to: nil)
        var starts: [CGFloat] = []
        for bar in bars(in: window) where bar.window != nil && !bar.isHidden && bar.alpha > 0 {
            let barFrame = bar.convert(bar.bounds, to: nil)
            // The bar this face stands in, not one of a page behind it.
            guard barFrame.minY < row.maxY, barFrame.maxY > row.minY, barFrame.minX <= middle, barFrame.maxX >= middle else { continue }
            starts += controls(in: bar).map { $0.convert($0.bounds, to: nil) }
                .filter { $0.width > 0 && $0.minX > middle - faceReach }
                .map(\.minX)
        }
        return starts.min().map { start(ofButtonAt: $0) }
    }

    /// A button that starts under the face's own half counts: it is the one in the way.
    private static let faceReach: CGFloat = QuietClearsBarItems.faceRadius
    /// The glass around a bar button, past the button itself.
    private static let platter: CGFloat = 4

    nonisolated static func start(ofButtonAt minX: CGFloat) -> CGFloat { (minX - 4).rounded() }

    /// The bar item `view` is drawn in. Folded into the menu, the item is
    /// still its bar's, but its view is in no window.
    static func item(holding view: UIView) -> UIBarButtonItem? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for page in windows.flatMap(bars).flatMap({ $0.items ?? [] }) {
            let groups = page.leadingItemGroups + page.centerItemGroups + page.trailingItemGroups
            let found = groups.flatMap(\.barButtonItems).first { $0.customView.map(view.isDescendant) ?? false }
            if let found { return found }
        }
        return nil
    }

    private static func bars(in view: UIView) -> [UINavigationBar] {
        if let bar = view as? UINavigationBar { return [bar] }
        return view.subviews.flatMap(bars)
    }

    private static func controls(in view: UIView) -> [UIControl] {
        if let control = view as? UIControl, !control.isHidden, control.alpha > 0 { return [control] }
        return view.subviews.flatMap(controls)
    }
}

/// A plain view in the page, to find the window and the bar from.
@MainActor
final class QuietBarMark {
    weak var view: UIView?
}

private struct QuietBarMarkView: UIViewRepresentable {
    let mark: QuietBarMark
    let moved: () -> Void

    final class MarkView: UIView {
        var moved: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { moved?() }
        }
    }

    func makeUIView(context: Context) -> MarkView {
        let view = MarkView()
        view.isUserInteractionEnabled = false
        mark.view = view
        return view
    }

    func updateUIView(_ view: MarkView, context: Context) {
        mark.view = view
        view.moved = moved
    }
}

/// Names a bar button that a page draws itself, for the menu a short strip
/// folds its buttons into: one the system can't name is left out of it. A
/// `Label` would do, but the system draws that one its own way, smaller,
/// and then nothing says where it stands for the dot over it.
struct QuietBarMenuEntry: UIViewRepresentable {
    let title: String
    let symbol: String
    let action: () -> Void
    /// Whether the button stands in the bar, and not in the menu.
    var isInBar: (Bool) -> Void = { _ in }

    final class Mark: UIView {
        var entry: UIAction?
        var isInBar: (Bool) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            nameSoon()
        }

        /// After SwiftUI is done with the item: it takes off a name it didn't give.
        func nameSoon() {
            DispatchQueue.main.async { [weak self] in
                // A button the bar has let go of has nothing to say about the next one.
                guard let self, let item = QuietBarButtons.item(holding: self) else { return }
                item.menuRepresentation = entry
                isInBar(window != nil)
            }
        }
    }

    func makeUIView(context: Context) -> Mark {
        let mark = Mark()
        mark.isUserInteractionEnabled = false
        return mark
    }

    func updateUIView(_ mark: Mark, context: Context) {
        let action = action
        mark.entry = UIAction(title: title, image: UIImage(systemName: symbol)) { _ in action() }
        mark.isInBar = isInBar
        mark.nameSoon()
    }
}

/// Says when a Duo's strip has room for two buttons over the keyboard, and
/// not for the three iOS stands there.
struct QuietWatchesStrip: ViewModifier {
    /// The middle of the first button, kept from when it last stood there.
    let buttonY: CGFloat?
    /// False while iOS has that button in its own menu.
    let hasButton: Bool
    /// Where the two start, on the screen.
    @Binding var pairTop: CGFloat?

    nonisolated static let pairHeight: CGFloat = 108
    private nonisolated static let threeHeight: CGFloat = 168
    private nonisolated static let margin: CGFloat = 7

    /// With a Live Activity come or gone meanwhile the first button's place
    /// isn't the last one seen: the two keep to the keyboard, where it is free.
    nonisolated static func pairTop(buttonY: CGFloat, keyboardTop: CGFloat, hasButton: Bool) -> CGFloat? {
        let top = buttonY - 24
        let room = keyboardTop - top
        guard room >= pairHeight, !hasButton || room < threeHeight else { return nil }
        return max(top, keyboardTop - margin - pairHeight)
    }

    private struct Place: Equatable {
        let buttonY: CGFloat?
        let keyboardTop: CGFloat?
        let hasButton: Bool
    }

    func body(content: Content) -> some View {
        content.onChange(of: Place(buttonY: buttonY, keyboardTop: QuietKeyboard.shared.top, hasButton: hasButton), initial: true) { _, now in
            let next = now.keyboardTop.flatMap { keyboard in
                now.buttonY.flatMap { Self.pairTop(buttonY: $0, keyboardTop: keyboard, hasButton: now.hasButton) }
            }
            if pairTop != next { pairTop = next }
        }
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
