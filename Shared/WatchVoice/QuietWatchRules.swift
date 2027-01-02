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
    /// newest message from before it was sent. Its words are compared, so
    /// one sent from the iPhone meanwhile isn't taken for it. A recording
    /// nobody has made words of can't be told from that one, and stays.
    static func went(_ unsent: QuietWatchWire.Message, since lastMine: String?, in messages: [QuietWatchWire.Message]) -> Bool {
        guard let mine = messages.last(where: \.isMine), mine.id != lastMine else { return false }
        let said = letters(unsent.text)
        return !said.isEmpty && letters(mine.text).hasPrefix(said)
    }

    private static func letters(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(120))
    }

    /// Whose chat the open one is, now that the iPhone has said who the bots
    /// are; nil when its bot is gone, and it closes. A complication opens a
    /// chat at launch, before the list is there, and records in it: that one
    /// (`profile` is empty) goes on as the main bot's, the first of the list.
    static func bot(ofChatWith profile: String, in profiles: [String]) -> String? {
        profile.isEmpty ? profiles.first : profiles.contains(profile) ? profile : nil
    }

    /// Whether the iPhone knows whose chat `profile` is. Empty is its main
    /// bot, and an iPhone app from before `quietSignedOut` takes that for
    /// the bot open there: one known to have several is not told "nobody",
    /// nor is one that has yet to say anything.
    static func isNamed(_ profile: String, in context: WatchPhoneContext?) -> Bool {
        guard profile.isEmpty else { return true }
        guard let context else { return false }
        return context.quietSignedOut != nil || context.agents?.isEmpty != false
    }

    /// An answer asked for while the iPhone was signed in to `asked`, come
    /// after it left: nothing of it is shown or kept.
    static func isStale(askedOn asked: String?, now account: String?) -> Bool {
        asked != nil && asked != account
    }
}
