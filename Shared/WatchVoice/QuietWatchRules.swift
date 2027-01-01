import Foundation

/// What Quiet's Watch app makes of the chat the iPhone sends it: when the
/// wrist is tapped, when a message that seemed lost has gone after all, and
/// when an open chat is no longer anyone's.
struct QuietWatchRules: Equatable {
    /// The newest reply the wrist was tapped for, or that was there already.
    private(set) var lastReply: String?
    private var hasRead = false

    /// True when these rows are worth a tap on the wrist: one for each
    /// reply. What the bot says on its way to more work is a row of its own
    /// each time, and each got a tap: five in a turn with four steps.
    mutating func taps(for messages: [QuietWatchWire.Message]) -> Bool {
        defer { hasRead = true }
        guard let last = messages.last, !last.isMine, last.isAside != true, last.id != lastReply else { return false }
        lastReply = last.id
        // Not for what was there when the chat opened.
        return hasRead
    }

    /// A message the Watch gave up on is in the chat: the iPhone closed
    /// Conduit as it went out, and Hermes had it. `lastMine` is the person's
    /// newest message from before it was sent. Its words are compared where
    /// the Watch knows them, so one sent from the iPhone meanwhile isn't
    /// taken for it.
    static func went(_ unsent: QuietWatchWire.Message, since lastMine: String?, in messages: [QuietWatchWire.Message]) -> Bool {
        guard let mine = messages.last(where: \.isMine), mine.id != lastMine else { return false }
        let said = letters(unsent.text)
        return said.isEmpty || letters(mine.text).hasPrefix(said)
    }

    private static func letters(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(120))
    }

    /// The open chat's bot is gone from the iPhone's list. Not the one that
    /// stands in before the list arrives: a complication opens that chat at
    /// launch and records in it, and the list arriving closed it and threw
    /// the recording away.
    static func closes(chatWith profile: String, bots profiles: [String]) -> Bool {
        !profile.isEmpty && !profiles.contains(profile)
    }

    /// An answer asked for while the iPhone was signed in to `asked`, come
    /// after it left: nothing of it is shown or kept.
    static func isStale(askedOn asked: String?, now account: String?) -> Bool {
        asked != nil && asked != account
    }
}
