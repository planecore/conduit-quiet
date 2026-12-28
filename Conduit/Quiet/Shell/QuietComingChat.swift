import SwiftUI

/// A chat picked in the phone's menu, while the menu slides away. The chat
/// left isn't drawn meanwhile: the menu uncovered it for a moment before the
/// one picked took its place.
@MainActor @Observable
final class QuietComingChat {
    static let shared = QuietComingChat()

    private(set) var isComing = false
    /// The one coming is a new chat: its empty page shows at the tap, where
    /// upstream's shows once Hermes has the chat, a third of a second later.
    private(set) var isNew = false
    /// New Chat was tapped: the field takes the keyboard at the tap, turns to
    /// the new chat's own words, and stays on while Hermes makes the chat
    /// (ComposerBar). Upstream brings the keyboard once the chat is there,
    /// and has the composer off until then.
    private(set) var holdsField = false
    private var wait: Task<Void, Never>?
    private var fieldWait: Task<Void, Never>?

    func askKeyboard() {
        holdsField = true
        releaseField(after: .seconds(3))
    }

    /// Another chat was picked instead.
    func dropKeyboardAsk() {
        fieldWait?.cancel()
        if holdsField { holdsField = false }
    }

    private func releaseField(after delay: Duration) {
        fieldWait?.cancel()
        fieldWait = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            self?.holdsField = false
        }
    }

    /// Until the chat is open (`arrived`), or it never does.
    func begin(new: Bool = false) {
        isComing = true
        if isNew != new { isNew = new }
        wait?.cancel()
        wait = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(900))) != nil else { return }
            self?.arrived()
        }
    }

    func arrived() {
        wait?.cancel()
        wait = nil
        if isComing { isComing = false }
        if isNew { isNew = false }
        // The chat is there, and read for a moment yet.
        if holdsField { releaseField(after: .milliseconds(500)) }
    }
}
