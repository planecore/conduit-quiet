import Foundation

/// A turn answered with a reaction alone. The model has nothing to add then
/// and says so with a silence marker, but Hermes takes the marker for a
/// missing reply and sends a warning about it in its place. The reaction is
/// the reply: the warning is left out. In a turn without one it stays, as the
/// person really got no answer.
enum QuietReactionReply {
    /// Hermes' warning, whatever mark it starts with.
    static func isWarning(_ text: String) -> Bool {
        text.count < 300 && text.localizedCaseInsensitiveContains("returned only a silence marker")
    }

    /// The tool a bot reacts with (`react_to_message`).
    static func isReaction(tool name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        return name.contains("react_to_message") || name.contains("message_reaction")
    }

    /// Whether the turn the next row belongs to has the bot's reaction.
    static func turnHasReaction(_ rows: [ChatMessage]) -> Bool {
        for row in rows.reversed() {
            if isReaction(tool: row.tool?.name) { return true }
            if row.startsATurn { return row.reactions.contains { !$0.isFromUser } }
        }
        return false
    }

    /// What a stored reply shows after `rows`.
    static func shown(_ text: String, after rows: [ChatMessage]) -> String {
        QuietPreference.isOn && isWarning(text) && turnHasReaction(rows) ? "" : text
    }

    /// The live turns that have a reaction, by session.
    struct Live {
        private var reacted: Set<String> = []

        /// `event` without the warning, once its turn has a reaction.
        mutating func filter(_ event: StreamEvent) -> StreamEvent {
            guard QuietPreference.isOn else { return event }
            switch event {
            case .toolStart(let session, let name, _, _), .toolComplete(let session, let name, _, _):
                if QuietReactionReply.isReaction(tool: name) { reacted.insert(session) }
            case .messageReaction(let session, _, let reactions, "user"):
                if reactions.contains(where: { !$0.isFromUser }) { reacted.insert(session) }
            case .messageComplete(let session, let id, let content, let reasoning, let alreadyShown):
                guard reacted.remove(session) != nil, let content, QuietReactionReply.isWarning(content) else { break }
                return .messageComplete(sessionId: session, messageId: id, content: "", reasoning: reasoning, alreadyShown: alreadyShown)
            case .messageError(let session, _), .messageInterrupted(let session):
                reacted.remove(session)
            default:
                break
            }
            return event
        }
    }
}
