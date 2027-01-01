#if os(macOS) || targetEnvironment(macCatalyst) || DEBUG
import CoreGraphics

/// Where the two panels stand. All of it in the system's own coordinates for
/// windows: one plane for every display, its origin at the main display's
/// lower left, so a display beside or under it has negative ones.
enum QuietPanelPlacement {
    static let quickWidth: CGFloat = 640
    static let margin: CGFloat = 8
    /// How far up the screen Quick Chat's bottom edge is.
    static let quickLift: CGFloat = 0.08

    static let menuSize = CGSize(width: 420, height: 620)
    static let menuMinimum = CGSize(width: 340, height: 360)
    /// Between the menu bar and the window under it.
    static let menuGap: CGFloat = 6

    /// The display the pointer is on; between two, the nearest.
    static func display(at point: CGPoint, in frames: [CGRect]) -> Int? {
        if let inside = frames.firstIndex(where: { $0.contains(point) }) { return inside }
        func distance(_ frame: CGRect) -> CGFloat {
            let x = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let y = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return x * x + y * y
        }
        return frames.indices.min { distance(frames[$0]) < distance(frames[$1]) }
    }

    /// Quick Chat on a display whose free part is `visible`: centered, its
    /// bottom edge always at the same height, so it only ever grows upward.
    static func quick(height: CGFloat, in visible: CGRect) -> CGRect {
        let width = min(quickWidth, visible.width - 2 * margin)
        return CGRect(x: (visible.midX - width / 2).rounded(), y: quickBottom(in: visible),
                      width: width, height: min(height, quickMaximum(in: visible)))
    }

    static func quickBottom(in visible: CGRect) -> CGFloat { (visible.minY + visible.height * quickLift).rounded() }

    /// The tallest Quick Chat gets there.
    static func quickMaximum(in visible: CGRect) -> CGFloat { visible.maxY - margin - quickBottom(in: visible) }

    /// The menu bar's window, centered under its icon and whole on the
    /// icon's display.
    static func menu(size: CGSize, under icon: CGRect, in visible: CGRect) -> CGRect {
        let top = min(icon.minY, visible.maxY) - menuGap
        let width = min(max(size.width, menuMinimum.width), visible.width - 2 * margin)
        let height = min(max(size.height, menuMinimum.height), top - visible.minY - margin)
        let x = min(max(icon.midX - width / 2, visible.minX + margin), visible.maxX - margin - width)
        return CGRect(x: x.rounded(), y: (top - height).rounded(), width: width, height: height)
    }
}
#endif
