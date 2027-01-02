#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// What was asked, and where its chat stood as it went. The answer is read
/// from what came after that alone: a chat holds many an "ok", and the last
/// turn in it may be one that ran already, or one begun since on the phone.
struct QuietQuickAsk {
    /// The message as it went; nil for a command that sent none.
    private(set) var words: String? { didSet { forms = Self.forms(of: words) } }
    /// As a row shows them: here at once, and as Hermes stores them.
    private var forms: Set<String>
    private let hasFiles: Bool
    /// The rows there were.
    private let seen: Set<String>
    /// Hermes numbers what it stores, later rows higher.
    private let lastStored: Int?
    /// Rows with these very words that had no number yet: read again from
    /// Hermes they come back under other ids.
    private let sameUnstored: Set<String>

    /// Where the message stands in line.
    private enum Turn { case waits, next, own }
    private var turn: Turn
    /// Rows of the reply it waits behind, which can end up under it.
    private var others: Set<String> = []

    /// `waits`: a reply runs, and this goes after it.
    init(_ words: String?, hasFiles: Bool = false, in rows: [ChatMessage], waits: Bool = false) {
        let forms = Self.forms(of: words)
        self.words = words
        self.forms = forms
        self.hasFiles = hasFiles
        seen = Set(rows.map(\.id))
        lastStored = rows.compactMap(\.rowId).max()
        turn = waits ? .waits : .own
        sameUnstored = Set(rows.filter { $0.role == .user && $0.rowId == nil && forms.contains(Self.said($0)) }.map(\.id))
    }

    /// The message a command sent, found out only as it ran.
    func asking(_ words: String?) -> QuietQuickAsk {
        var ask = self
        ask.words = words
        return ask
    }

    func isNew(_ row: ChatMessage) -> Bool {
        guard !seen.contains(row.id) else { return false }
        guard let number = row.rowId, let lastStored else { return true }
        return number > lastStored
    }

    /// What commands printed since.
    func notes(in rows: [ChatMessage]) -> String {
        rows.filter { $0.id.hasPrefix("slash-") && isNew($0) }.map(\.content).joined(separator: "\n\n")
    }

    /// A turn began or ended in the chat.
    mutating func turnChanged(isRunning: Bool, rows: [ChatMessage]) {
        switch (turn, isRunning) {
        case (.waits, false): turn = .next
        case (.next, true): turn = .own
        default: return
        }
        others.formUnion(rows.map(\.id))
    }

    var waits: Bool { turn != .own }
    func isOfTurnBefore(_ row: ChatMessage) -> Bool { others.contains(row.id) }

    /// Its own row, the first after it went with the whole of its words.
    func row(in rows: [ChatMessage]) -> Int? {
        guard let words else { return nil }
        let gone = sameUnstored.subtracting(rows.map(\.id)).count
        return rows.indices.filter { index in
            let row = rows[index]
            return row.role == .user && isNew(row) && (forms.contains(Self.said(row)) || hasFiles && Self.carries(row, words))
        }.dropFirst(gone).first
    }

    private static func said(_ row: ChatMessage) -> String {
        QuietBotNotes.without(row.content).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func forms(of words: String?) -> Set<String> {
        guard let words else { return [] }
        return Set([words, MessageNormalizer.visibleUserText(words), MessageNormalizer.storedUserText(words)]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    }

    /// Files' names can stand around the words, or alone.
    private static func carries(_ row: ChatMessage, _ words: String) -> Bool {
        words.isEmpty ? row.attachments?.isEmpty == false || said(row).isEmpty : said(row).contains(words)
    }

    /// The message `text` sends: itself, or x for `/queue x` and `/steer x`.
    /// Nil for any other command, which sends one of its own or none.
    @MainActor static func message(in text: String) -> String? {
        guard let command = AppState.parseSlashCommand(text) else { return text }
        guard ["steer", "s", "queue", "q"].contains(command.name),
              case .message(let words) = AppState.steerOrQueueMessage(name: command.name, argument: command.argument) else { return nil }
        return words
    }
}

/// The answer to what was asked in Quick Chat, read from its chat's rows.
struct QuietQuickAnswer: Equatable {
    var text = ""
    var isWorking = false
    /// Something only the chat itself draws: a card, a page, a picture.
    var hasMore = false
    var failed = false
    /// Nowhere in the chat, with nothing running there.
    var isMissing = false

    /// `isQueued`: Hermes lists messages waiting in the chat.
    static func read(rows: [ChatMessage], ask: QuietQuickAsk, streaming: String, isRunning: Bool, isQueued: Bool = false) -> QuietQuickAnswer {
        // Not in the chat yet, or under a reply that isn't its own: it waits
        // behind that one.
        guard !ask.waits, let start = ask.row(in: rows) else {
            let waits = ask.waits || isRunning || isQueued
            return .init(isWorking: waits, isMissing: !waits)
        }
        let after = rows[(start + 1)...]
        let end = after.firstIndex { $0.role == .user && !$0.isSteer } ?? rows.endIndex
        let isLast = end == rows.endIndex
        var answer = QuietQuickAnswer(isWorking: isLast && isRunning)
        var parts: [String] = []
        for row in after[..<end] where !ask.isOfTurnBefore(row) {
            if row.turnFailure != nil { answer.failed = true }
            if row.role == .tool, let tool = row.tool, RichBoard.board(for: tool) != nil || QuietMailRow.of(row) != nil { answer.hasMore = true }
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
