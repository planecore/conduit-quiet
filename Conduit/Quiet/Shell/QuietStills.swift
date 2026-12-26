import UIKit
import WebKit

/// Stands a picture in for each web page in the chat while the drawer moves
/// and stays open. A live page draws in a process of its own, so sliding one
/// about, clipped by its bubble and the card, had it drawn again every frame.
@MainActor
final class QuietStills {
    private struct Still {
        weak var page: WKWebView?
        let picture: UIView
    }

    private var stills: [Still] = []

    func hold(in window: UIWindow?) {
        guard stills.isEmpty, let window else { return }
        #if DEBUG
        // To compare with the live pages.
        if UserDefaults.standard.bool(forKey: "QUIET_UI_TEST_NO_STILLS") { return }
        #endif
        for page in Self.pages(under: window) {
            guard let holder = page.superview, let picture = page.snapshotView(afterScreenUpdates: false) else { continue }
            picture.frame = page.frame
            picture.isUserInteractionEnabled = false
            picture.isAccessibilityElement = false
            holder.insertSubview(picture, aboveSubview: page)
            page.isHidden = true
            stills.append(Still(page: page, picture: picture))
        }
    }

    func release() {
        for still in stills {
            still.page?.isHidden = false
            still.picture.removeFromSuperview()
        }
        stills = []
    }

    /// The ones in the chat's rows, which take no touches there, and on the
    /// screen now.
    private static func pages(under root: UIView) -> [WKWebView] {
        var found: [WKWebView] = []
        func look(_ view: UIView, inRows: Bool) {
            if let page = view as? WKWebView {
                if inRows, !page.isHidden, !page.isUserInteractionEnabled, page.window != nil,
                   page.convert(page.bounds, to: nil).intersects(root.bounds) { found.append(page) }
                return
            }
            guard !view.isHidden else { return }
            for child in view.subviews { look(child, inRows: inRows || view is UICollectionView) }
        }
        look(root, inRows: false)
        return found
    }
}

extension UIApplication {
    /// The window being used.
    var quietKeyWindow: UIWindow? {
        connectedScenes.compactMap { $0 as? UIWindowScene }
            .sorted { $0.activationState == .foregroundActive && $1.activationState != .foregroundActive }
            .lazy.compactMap(\.keyWindow).first
    }
}
