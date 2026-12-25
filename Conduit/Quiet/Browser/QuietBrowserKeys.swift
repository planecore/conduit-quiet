import SwiftUI
import UIKit

/// The phone's own keyboard for the agent's browser. It takes no room and
/// keeps nothing: each key goes straight to the page.
struct QuietBrowserKeys: UIViewRepresentable {
    let isTyping: Bool
    let press: ([String]) -> Void

    /// Each character is a key by itself; Return, Tab and Delete by name.
    static func keys(_ text: String) -> [String] {
        text.map { $0 == "\t" ? "Tab" : $0.isNewline ? "Enter" : String($0) }
    }

    func makeUIView(context: Context) -> Field { Field() }

    func updateUIView(_ field: Field, context: Context) {
        field.press = press
        guard field.isTyping != isTyping else { return }
        field.isTyping = isTyping
        // Not while SwiftUI is still drawing.
        Task { _ = isTyping ? field.becomeFirstResponder() : field.resignFirstResponder() }
    }

    final class Field: UIView, UIKeyInput {
        var press: ([String]) -> Void = { _ in }
        var isTyping = false

        override var canBecomeFirstResponder: Bool { isTyping }
        /// A touch on the page doesn't put the keyboard away.
        override var canResignFirstResponder: Bool { !isTyping }

        var hasText: Bool { true }
        func insertText(_ text: String) { press(QuietBrowserKeys.keys(text)) }
        func deleteBackward() { press(["Backspace"]) }

        // What is typed belongs to the page: nothing corrects or learns it.
        var autocorrectionType = UITextAutocorrectionType.no
        var autocapitalizationType = UITextAutocapitalizationType.none
        var spellCheckingType = UITextSpellCheckingType.no
        var smartQuotesType = UITextSmartQuotesType.no
        var smartDashesType = UITextSmartDashesType.no
        var smartInsertDeleteType = UITextSmartInsertDeleteType.no
    }
}
