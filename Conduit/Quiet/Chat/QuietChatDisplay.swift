import Foundation

/// How Quiet's chat draws, whatever the full UI is set to. Applied where the
/// chat reads its settings and never saved, here or on Hermes.
enum QuietChatDisplay {
    /// A turn's steps, thoughts and progress notes fold behind one row.
    static func applied(to saved: ProfileDisplayPreferences) -> ProfileDisplayPreferences {
        var shown = saved
        shown.foldsProgressNotes = true
        shown.openRunningSteps = false
        shown.expandToolsByDefault = false
        shown.openThinking = .never
        return shown
    }

    /// Folds what the agent said on the way to more work, where upstream's
    /// rule leaves it out: words a step followed while they were written, and
    /// words of a turn that went on to a step and then to a reply. The reply
    /// itself, a question's or a board's lead-in and pictures stay. While the
    /// last turn has no reply yet its words all stay: folding them as a step
    /// begins would pull the chat out from under whoever is reading them.
    static func foldingInBetween(_ flags: [Bool], in messages: [ChatMessage]) -> [Bool] {
        var folded = flags
        // Only the newest row of an email draft is its card.
        let earlier = QuietMailRow.superseded(in: messages)
        if !earlier.isEmpty { for index in messages.indices where earlier.contains(messages[index].id) { folded[index] = true } }
        var stepFollows = false
        var replyFollows = false
        var leadsIn = false
        for index in messages.indices.reversed() {
            let message = messages[index]
            if message.startsATurn { (stepFollows, replyFollows, leadsIn) = (false, false, false) }
            switch message.role {
            case .assistant, .partial:
                guard !folded[index], message.content.contains(where: { !$0.isWhitespace }) else { continue }
                let isDone = message.role == .assistant && (!replyFollows || message.turnDuration != nil)
                if stepFollows, !leadsIn, !isDone, message.turnFailure == nil,
                   !message.content.contains("::conduit-board"),
                   !ChatImageGallery.mayHoldPictures(message.content) {
                    folded[index] = true
                } else {
                    replyFollows = true
                }
            case .clarify:
                leadsIn = true
            default:
                if folded[index] { stepFollows = true }
                if let tool = message.tool {
                    // A board still being drawn isn't one yet.
                    let isDrawing = tool.status == .running && tool.name.lowercased() == RichCard.toolName
                    leadsIn = !folded[index] || isDrawing
                }
            }
        }
        let turn = (messages.lastIndex { $0.startsATurn }).map { $0 + 1 } ?? 0
        let lastStep = messages.lastIndex { $0.role == .tool || $0.role == .reasoning } ?? -1
        let isAnswered = messages.indices[turn...].contains { index in
            let message = messages[index]
            return message.role == .assistant && (message.turnDuration != nil || index > lastStep && message.aside == nil
                && !folded[index] && message.content.contains { !$0.isWhitespace })
        }
        if !isAnswered {
            for index in messages.indices[turn...] where messages[index].role == .assistant || messages[index].role == .partial {
                folded[index] = false
            }
        }
        return folded
    }
}
