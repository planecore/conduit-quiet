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

    /// The app has just been opened and hasn't settled on a chat yet: the
    /// last side chat, which upstream brings back first, isn't drawn for
    /// the moment before the main chat takes its place.
    private(set) var isLanding = QuietPreference.isOn
    private var landing: Task<Void, Never>?

    /// As long as a chat may take to come when nothing says it won't.
    private static let longestWait: Duration = .seconds(20)

    func askKeyboard() {
        holdsField = true
        releaseField(after: Self.longestWait)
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

    /// Until the chat is open (`arrived`) or Hermes gave none (`gaveUp`).
    /// A clock ended this at 0.9 s, whatever had happened: on a slow
    /// connection the chat left came back under the new one's name, and a
    /// New Chat's field went back to the old chat's words while the person
    /// typed. The clock left is for an open that never says how it ended.
    func begin(new: Bool = false) {
        isComing = true
        if isNew != new { isNew = new }
        wait?.cancel()
        wait = Task { [weak self] in
            guard (try? await Task.sleep(for: new ? Self.longestWait : .seconds(4))) != nil else { return }
            self?.arrived()
        }
    }

    func arrived() {
        wait?.cancel()
        wait = nil
        if isComing { isComing = false }
        if isNew { isNew = false }
        landed()
        // The chat is there, and read for a moment yet.
        if holdsField { releaseField(after: .milliseconds(500)) }
    }

    /// Hermes made no chat: the one left shows again, with its own words.
    func gaveUp() {
        guard isNew || holdsField else { return }
        arrived()
        dropKeyboardAsk()
    }

    // MARK: Launch

    /// The shell is up: the wait for the bots has an end.
    func launched() {
        guard isLanding, landing == nil else { return }
        landing = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
            self?.landed()
        }
    }

    /// The launch has its chat, or the person chose something.
    func landed() {
        landing?.cancel()
        if isLanding { isLanding = false }
    }

    /// The main chat is on its way in the place of the one brought back.
    func landsSoon() {
        guard isLanding else { return }
        landing?.cancel()
        landing = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            self?.landed()
        }
    }
}
