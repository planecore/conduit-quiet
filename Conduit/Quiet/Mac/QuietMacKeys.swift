import SwiftUI
import UIKit

/// What a Mac's keys do when no field has them.
@MainActor
enum QuietMacKeys {
    /// The field has the cursor and nothing selected, and words are
    /// selected in the chat: ⌘C is for those. A selection drawn across
    /// several blocks of a reply belongs to no one text view, and the field
    /// kept the keys, so Copy did nothing.
    static func fieldCopiesTheChat(_ field: UITextView) -> Bool {
        QuietMac.isMac && QuietPreference.isOn && field.selectedRange.length == 0
            && MarkdownSelectionCoordinator.quietHasVisibleSelection
    }

    /// Whether a key with these characters writes something. A dead key, which
    /// waits for the next, has none yet, and neither has Shift alone: `usage`,
    /// the key's own number, tells them apart.
    nonisolated static func writes(_ characters: String, usage: Int) -> Bool {
        guard !characters.isEmpty else { return (0x04...0x27).contains(usage) || (0x2D...0x38).contains(usage) || usage == 0x64 }
        return characters.unicodeScalars.allSatisfy { scalar in
            // Arrows and function keys come as private-use characters.
            !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
        }
    }

    #if targetEnvironment(macCatalyst)
    /// A letter typed with the cursor nowhere, after a click in the chat or
    /// Esc in the search field, goes to the message field, as it does in
    /// any Mac app with one place to type. True when the key was taken.
    ///
    /// The field has the cursor before this returns, and the key goes on to it
    /// as it came. Put in later as text, a second letter typed fast came
    /// before it, and an input method never saw it.
    static func typeIntoTheChat(_ presses: Set<UIPress>, with event: UIPressesEvent?) -> Bool {
        guard QuietPreference.isOn, presses.count == 1, let key = presses.first?.key,
              key.modifierFlags.intersection([.command, .control]).isEmpty, writes(key.characters, usage: key.keyCode.rawValue) else { return false }
        let appState = AppState.quiet
        guard QuietPlaceGuard.shared.chatShows, !appState.isModalSheetPresented, appState.composerIsEnabled,
              let window = QuietMacMain.shared.scene?.windows.first(where: \.isKeyWindow),
              // A sheet, an alert or a cover is up over the chat: its own
              // fields take no cursor until one is clicked, and the letters
              // went into the message field under it, where Return sent them.
              !isCovered(window.rootViewController),
              !takesText(UIResponder.quietFirst),
              let field = messageField(in: window), field.becomeFirstResponder() else { return false }
        if !QuietMacPanels.shared.sendKeyAgain() { field.pressesBegan(presses, with: event) }
        return true
    }

    /// The chat's field, where it is there to type in.
    private static func messageField(in view: UIView) -> ReturnKeyTextView? {
        if let field = view as? ReturnKeyTextView { return field.isEditable && !field.isHidden ? field : nil }
        return view.subviews.lazy.compactMap(messageField).first
    }

    /// Whoever has the keys writes with them. Not a reply's text, which
    /// only lets its words be selected.
    static func takesText(_ responder: UIResponder?) -> Bool {
        switch responder {
        case let view as UITextView: view.isEditable
        case let field as UITextField: field.isEnabled
        default: responder is UIKeyInput
        }
    }

    /// Something is presented over this controller or one inside it.
    static func isCovered(_ controller: UIViewController?) -> Bool {
        guard let controller else { return false }
        return controller.presentedViewController != nil || controller.children.contains(where: isCovered)
    }
    #endif
}

#if targetEnvironment(macCatalyst)
extension ConduitAppDelegate {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)), QuietPreference.isOn, MarkdownSelectionCoordinator.quietHasVisibleSelection { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// ⌘C with the cursor nowhere and words selected across a reply's blocks.
    override func copy(_ sender: Any?) {
        if QuietPreference.isOn { MarkdownSelectionCoordinator.quietCopyVisibleSelection() }
    }
}

/// Holds a Mac's keys while no field does, in the main window. A key no
/// view takes ends at SwiftUI's own app delegate, which hands on only what
/// it doesn't answer itself: the stop for it on Conduit's delegate was never
/// reached, and a letter typed after a click in the chat still went nowhere.
struct QuietMacKeyCatcher: UIViewRepresentable {
    func makeUIView(context: Context) -> Catcher { Catcher() }
    func updateUIView(_ view: Catcher, context: Context) {}

    final class Catcher: UIView {
        private var watches: [NSObjectProtocol] = []

        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            watches.forEach(NotificationCenter.default.removeObserver)
            watches = []
            guard window != nil else { return }
            // A field let go of the keys, or the window has them again.
            let moments: [Notification.Name] = [
                UITextView.textDidEndEditingNotification, UITextField.textDidEndEditingNotification, UIWindow.didBecomeKeyNotification,
            ]
            watches = moments.map { moment in
                NotificationCenter.default.addObserver(forName: moment, object: nil, queue: .main) { [weak self] _ in
                    // Once whoever is taking them has.
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.takeKeysIfFree() } }
                }
            }
        }

        private func takeKeysIfFree() {
            guard let window, window.isKeyWindow, UIResponder.quietFirst == nil else { return }
            becomeFirstResponder()
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if QuietMacKeys.typeIntoTheChat(presses, with: event) { return }
            super.pressesBegan(presses, with: event)
        }
    }
}

extension UIResponder {
    private static weak var quietFound: UIResponder?

    /// Whoever has the keys now.
    @MainActor static var quietFirst: UIResponder? {
        quietFound = nil
        UIApplication.shared.sendAction(#selector(quietReportFirst), to: nil, from: nil, for: nil)
        return quietFound
    }

    @objc private func quietReportFirst() { UIResponder.quietFound = self }
}
#endif
