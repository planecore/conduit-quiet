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

extension ToolbarContent {
    /// Kept in the bar when there is no room for all of it: the others go
    /// into the system's menu first. A Duo's strip is short over a keyboard
    /// with a Live Activity in it.
    @ToolbarContentBuilder
    func quietStaysInBar() -> some ToolbarContent {
        if #available(iOS 27, *) { visibilityPriority(.high) } else { self }
    }
}
