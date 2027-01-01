import SwiftUI

/// A chat that has just been opened is laid out over a few passes: its rows
/// come at guessed heights and take their own one by one, and its end moved
/// on screen each time, 80 to 90 pt within a tenth of a second of appearing.
/// The scroller says while that goes on (`TranscriptScroller.quietSettling`)
/// and the chat is shown once it stands still.
@MainActor @Observable
final class QuietChatSettle {
    static let shared = QuietChatSettle()

    private(set) var isSettling = false
    /// Whose chat it is: a chat's view can go while the next one's is
    /// settling already.
    @ObservationIgnored private var owner: ObjectIdentifier?

    func set(_ settling: Bool, by scroller: AnyObject) {
        let id = ObjectIdentifier(scroller)
        // The one that began is the one that ends.
        guard settling || owner == nil || owner == id else { return }
        owner = settling ? id : nil
        if isSettling != settling { isSettling = settling }
    }

    /// The chat's view went. Nothing was left to say it stands still, and
    /// the next chat, an empty one, stayed out of sight until it had a row.
    func left(_ scroller: AnyObject) { set(false, by: scroller) }
}

/// Hermes' rows for a chat whose saved copy was behind: what they add.
enum QuietFreshRows {
    /// The rows bring a message of the person's that the chat's own rows on
    /// screen didn't have. Not the first rows of a chat, not a sent message
    /// taking its stored id, and not rows that come while the chat is still
    /// being laid out (`settled`).
    static func bringAMessage(to before: [ChatMessageScrollTarget], now: [ChatMessageScrollTarget], settled: Bool) -> Bool {
        guard settled, let latest = now.last(where: { $0.message.role == .user }) else { return false }
        let known = Set(before.map(\.id))
        // The same chat: some of its rows were already there.
        guard !known.contains(latest.id), now.contains(where: { known.contains($0.id) }) else { return false }
        return !before.contains { $0.message.role == .user && $0.message.content == latest.message.content }
    }
}
