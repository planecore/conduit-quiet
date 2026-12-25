import CoreGraphics

enum QuietComposerMetrics {
    /// The composer's foot and the tab rail's stand this far above the
    /// screen's edge: into the home indicator's margin, as the system's own
    /// floating bars do.
    static let edgeMargin: CGFloat = 24

    static func bottomMargin(safeArea: CGFloat) -> CGFloat {
        safeArea > 0 ? edgeMargin : 12
    }
}
