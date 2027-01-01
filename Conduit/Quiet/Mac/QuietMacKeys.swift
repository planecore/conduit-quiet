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

    #if targetEnvironment(macCatalyst)
    /// A letter typed with the cursor nowhere, after a click in the chat or
    /// Esc in the search field, goes to the message field, as it does in
    /// any Mac app with one place to type. True when the key was taken.
    static func typeIntoTheChat(_ presses: Set<UIPress>) -> Bool {
        guard QuietPreference.isOn, presses.count == 1, let key = presses.first?.key,
              key.modifierFlags.intersection([.command, .control]).isEmpty,
              let words = words(of: key.characters) else { return false }
        let appState = AppState.quiet
        guard QuietPlaceGuard.shared.chatShows, !appState.isModalSheetPresented, appState.composerIsEnabled,
              let chat = appState.activeSessionId,
              let window = QuietMacMain.shared.scene?.windows.first(where: \.isKeyWindow),
              // A sheet, an alert or a cover is up over the chat: its own
              // fields take no cursor until one is clicked, and the letters
              // went into the message field under it, where Return sent them.
              !isCovered(window.rootViewController),
              !(UIResponder.quietFirst is UIKeyInput) else { return false }
        appState.requestComposerFocus(on: chat)
        // The key that asked goes in once the field has the cursor.
        Task {
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(25))
                if let field = UIResponder.quietFirst as? UITextView, field.isEditable {
                    field.insertText(words)
                    return
                }
            }
        }
        return true
    }

    /// Something is presented over this controller or one inside it.
    static func isCovered(_ controller: UIViewController?) -> Bool {
        guard let controller else { return false }
        return controller.presentedViewController != nil || controller.children.contains(where: isCovered)
    }

    /// The key's own words, for one that writes something.
    nonisolated static func words(of characters: String) -> String? {
        guard !characters.isEmpty, characters.unicodeScalars.allSatisfy({ scalar in
            // Arrows and function keys come as private-use characters.
            !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
        }) else { return nil }
        return characters
    }
    #endif
}

#if targetEnvironment(macCatalyst)
extension ConduitAppDelegate {
    /// The last stop for a key no view took.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if QuietMacKeys.typeIntoTheChat(presses) { return }
        super.pressesBegan(presses, with: event)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)), QuietPreference.isOn, MarkdownSelectionCoordinator.quietHasVisibleSelection { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// ⌘C with the cursor nowhere and words selected across a reply's blocks.
    override func copy(_ sender: Any?) {
        if QuietPreference.isOn { MarkdownSelectionCoordinator.quietCopyVisibleSelection() }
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
