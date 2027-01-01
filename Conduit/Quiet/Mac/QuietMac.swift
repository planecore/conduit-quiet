import SwiftUI

/// Whether this is the Mac app, built with Mac Catalyst for the Mac idiom.
enum QuietMac {
    #if targetEnvironment(macCatalyst)
    static let isMac = true
    #else
    static let isMac = false
    #endif

    /// An empty field's caret stands at its placeholder, whatever the
    /// keyboard's language; words then go by their own.
    @MainActor
    static func alignCaret(in field: UITextView) {
        guard isMac, field.markedTextRange == nil else { return }
        let start: NSTextAlignment = field.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
        let alignment = field.text.isEmpty ? start : .natural
        if field.textAlignment != alignment { field.textAlignment = alignment }
    }
}

/// A sidebar opening gives a Mac's chat its new width at once, as the
/// composer takes it. The window's own animation would slide each row there
/// and fade the ones it moved past into each other.
@MainActor
final class QuietMacWidth {
    private var width: CGFloat = 0
    private var changedAt: TimeInterval = 0

    func layOut(_ list: UICollectionView, _ pass: () -> Void) {
        guard QuietMac.isMac else { return pass() }
        let now = ProcessInfo.processInfo.systemUptime
        if list.bounds.width != width {
            width = list.bounds.width
            changedAt = now
        }
        // The rows are measured again in the passes after it.
        guard now - changedAt < 0.5 else { return pass() }
        UIView.performWithoutAnimation(pass)
        for view in [list] + list.subviews {
            for key in view.layer.animationKeys() ?? [] where key.hasPrefix("position") || key.hasPrefix("bounds") {
                view.layer.removeAnimation(forKey: key)
            }
        }
    }
}

/// Quiet's interface for the device it runs on.
struct QuietShell: View {
    var body: some View {
        #if targetEnvironment(macCatalyst)
        QuietMacRootView()
        #else
        QuietRootView()
        #endif
    }
}

extension View {
    /// Keeps a menu's own look where the Mac's shell doesn't reach, as over it.
    @ViewBuilder
    func quietPlainMenu() -> some View {
        #if targetEnvironment(macCatalyst)
        menuStyle(QuietMacMenuStyle())
        #else
        self
        #endif
    }

    /// The Mac shell's switches and menus, for a page it opens elsewhere.
    @ViewBuilder
    func quietPageControls() -> some View {
        #if targetEnvironment(macCatalyst)
        toggleStyle(QuietMacSwitchStyle()).quietMacControls()
        #else
        self
        #endif
    }

    /// A chat's buttons draw themselves; the Mac idiom would put each one on
    /// a push button of its own.
    @ViewBuilder
    func quietPlainButtons() -> some View {
        #if targetEnvironment(macCatalyst)
        buttonStyle(.borderless)
        #else
        self
        #endif
    }

    /// A sheet's grabber, where a finger can drag it. A Mac's sheet closes
    /// with its button or Esc, and its grabber did nothing but say
    /// "Double tap to dismiss sheet."
    func quietGrabber(_ visibility: Visibility = .automatic) -> some View {
        presentationDragIndicator(QuietMac.isMac ? .hidden : visibility)
    }

    /// A Mac's segmented control is as wide as its words.
    @ViewBuilder
    func quietSegments() -> some View {
        if QuietMac.isMac { fixedSize().frame(maxWidth: .infinity) } else { self }
    }
}

extension EnvironmentValues {
    /// The page stands beside the chat for good, with nothing to close.
    @Entry var quietStandsBeside = false
}
