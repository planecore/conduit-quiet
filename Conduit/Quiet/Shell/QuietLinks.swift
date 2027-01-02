import SafariServices
import SwiftUI

/// Web links open in Safari's page inside the app, over whatever is showing.
/// Its own buttons share the page or move it to Safari. One of the person's own
/// apps opens as it does from Library.
@MainActor
enum QuietLinks {
    /// True when the page opened here; false leaves the link to the system.
    static func openInside(_ url: URL) -> Bool {
        guard QuietPreference.isOn, staysInside(url), let top = WindowInUse.topViewController else { return false }
        if !isUnderCover(top), let space = QuietAppLinks.shared.space(at: url) {
            QuietPlaceRequests.shared.space = space
            return true
        }
        // A second tap while the page is on its way in.
        if top is SFSafariViewController { return true }
        top.present(SFSafariViewController(url: url), animated: true)
        return true
    }

    /// A call fills the screen, and a page under it wouldn't be seen.
    private static func isUnderCover(_ top: UIViewController) -> Bool {
        sequence(first: top, next: \.presentingViewController).contains {
            $0.presentingViewController != nil && [.fullScreen, .overFullScreen].contains($0.modalPresentationStyle)
        }
    }

    /// For the web views, whose links don't pass through SwiftUI.
    static func open(_ url: URL) {
        if !openInside(url) { UIApplication.shared.open(url) }
    }

    /// Safari itself, for a page the person asked to have there.
    static let outside = OpenURLAction { url in
        UIApplication.shared.open(url)
        return .handled
    }

    /// Pages only, and not those that are doors to one of Apple's apps.
    nonisolated static func staysInside(_ url: URL) -> Bool {
        guard ["https", "http"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased() else { return false }
        return !appHosts.contains(host)
    }

    private nonisolated static let appHosts: Set = [
        "apps.apple.com", "itunes.apple.com", "testflight.apple.com", "maps.apple.com", "maps.apple", "facetime.apple.com"
    ]
}

/// For what a row in the chat opens in the main window. Tapped in a Mac
/// panel, that window comes forward first: behind it, or closed, the tap
/// seemed to do nothing.
@MainActor
enum QuietMainWindow {
    static func show(from panel: BackgroundChat?, _ act: @escaping () -> Void) {
        #if targetEnvironment(macCatalyst)
        if panel != nil { return QuietMacPanels.shared.leave(then: act) }
        #endif
        act()
    }
}
