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
    private var wait: Task<Void, Never>?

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
    }
}
