#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// What Quick Chat keeps for each bot while nothing is sent: the words stay
/// with the bot they were written for.
struct QuietQuickDrafts: Equatable {
    private(set) var texts: [String: String] = [:]

    static func key(_ dashboard: UUID?, _ bot: String) -> String { "\(dashboard?.uuidString ?? "")/\(bot.lowercased())" }

    func text(_ key: String) -> String { texts[key] ?? "" }

    mutating func keep(_ text: String, for key: String) { texts[key] = text.isEmpty ? nil : text }

    /// A message that didn't go comes back to its own field, over what was
    /// typed there meanwhile.
    mutating func giveBack(_ text: String, to key: String) {
        let now = self.text(key)
        keep([text, now].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n"), for: key)
    }

    static let storageKey = "quiet.mac.quickChat.drafts"

    static func stored(in defaults: UserDefaults) -> QuietQuickDrafts {
        QuietQuickDrafts(texts: defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:])
    }

    func store(in defaults: UserDefaults) { defaults.set(texts, forKey: Self.storageKey) }
}

/// The answer to what was asked in Quick Chat, read from its chat's rows.
struct QuietQuickAnswer: Equatable {
    var text = ""
    var isWorking = false
    /// Something only the chat itself draws: a card, a page, a picture.
    var hasMore = false
    var failed = false

    /// `question`: what was sent, to find its own turn by. The chat's last
    /// turn may be another: one that ran already as this was sent, or one
    /// begun since on another device.
    static func read(rows: [ChatMessage], question: String, streaming: String, isRunning: Bool) -> QuietQuickAnswer {
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        func isMine(_ row: ChatMessage) -> Bool {
            row.role == .user && (asked.isEmpty || QuietBotNotes.without(row.content).contains(asked))
        }
        // Not in the chat yet: it waits behind a reply under way.
        guard let start = rows.lastIndex(where: isMine) else { return .init(isWorking: isRunning) }
        let after = rows[(start + 1)...]
        let end = after.firstIndex { $0.role == .user && !$0.isSteer } ?? rows.endIndex
        let isLast = end == rows.endIndex
        var answer = QuietQuickAnswer(isWorking: isLast && isRunning)
        var parts: [String] = []
        for row in after[..<end] {
            if row.turnFailure != nil { answer.failed = true }
            if row.role == .tool, let tool = row.tool, RichBoard.board(for: tool) != nil { answer.hasMore = true }
            guard row.role == .partial || row.isAssistantReply, row.aside == nil else { continue }
            let (words, more) = shown(row.content)
            if more { answer.hasMore = true }
            if !words.isEmpty { parts.append(words) }
        }
        if isLast {
            let (words, more) = shown(streaming)
            if more, !isRunning { answer.hasMore = true }
            if !words.isEmpty { parts.append(words) }
        }
        answer.text = parts.joined(separator: "\n\n")
        return answer
    }

    /// The words alone, and whether anything was left out.
    static func shown(_ content: String) -> (words: String, more: Bool) {
        var more = false
        var text = TranscriptDirectives.writtenCardsSaid(content) { _ in
            more = true
            return nil
        }
        let boards = TranscriptDirectives.removingBoards(from: text)
        if boards != text { more = true }
        text = boards
        var kept: [Substring] = []
        var isCode = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") { isCode.toggle() }
            // A file's line, and a page drawn in the message.
            if !isCode, bare.hasPrefix("MEDIA:") || isPage(bare) {
                more = true
                // A page runs to its end, and may hold empty lines.
                if isPage(bare) { break }
                continue
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), more)
    }

    private static func isPage(_ line: String) -> Bool {
        ["<div", "<!doctype", "<html", "<svg", "<style", "<section"].contains { line.lowercased().hasPrefix($0) }
    }
}
#endif
