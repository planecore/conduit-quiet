#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// The menu bar window's transcript: what was said, with the work between
/// folded into one line, as the chat itself folds it.
enum QuietMenuRows {
    enum Item: Identifiable, Equatable {
        case row(ChatMessage)
        case work([ChatMessage])

        var id: String {
            switch self {
            case .row(let row): row.id
            case .work(let rows): "work-\(rows.first?.id ?? "")"
            }
        }
    }

    static let limit = 60

    /// The chat's newest rows, `newest` of its own, with what the person
    /// allowed and answered between them, which upstream's copy leaves out.
    static func rows(_ newest: [ChatMessage], among all: [ChatMessage]) -> [ChatMessage] {
        guard let first = newest.first, let start = all.firstIndex(where: { $0.id == first.id }) else { return newest }
        // Hermes' own row of a question takes the place of the one kept here.
        let told = Set(newest.compactMap(answered).map(\.displayQuestion))
        let kept = all[start...].filter { row in
            guard row.approval != nil || row.clarify != nil, AppState.quietWait(row) == nil else { return false }
            return row.clarify.map { !told.contains($0.displayQuestion) } ?? true
        }
        guard !kept.isEmpty else { return newest }
        let settled = Dictionary((newest + kept).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return all[start...].compactMap { settled[$0.id] }
    }

    private static func answered(_ row: ChatMessage) -> ClarifyActivity? {
        row.tool.flatMap { ClarifyActivity.historyRecord(for: $0, rowID: row.id) }
    }

    /// `hidden`: rows whose board a reply draws in its own words.
    /// `showsBoard`: a tool's row that is a card to look at. An answered
    /// question is one too, and the newest row of each email draft.
    static func items(_ rows: [ChatMessage], hidden: Set<String> = [], showsBoard: (ChatMessage) -> Bool = { _ in false }) -> [Item] {
        let drafts = Set(rows.filter { QuietMailRow.of($0) != nil }.map(\.id)).subtracting(QuietMailRow.superseded(in: rows))
        func isCard(_ row: ChatMessage) -> Bool { showsBoard(row) || drafts.contains(row.id) || answered(row) != nil }
        var items: [Item] = []
        var work: [ChatMessage] = []
        func close() {
            if !work.isEmpty { items.append(.work(work)) }
            work = []
        }
        for row in rows where !hidden.contains(row.id) {
            let isWork = row.role == .reasoning || (row.role == .tool && !isCard(row)) || (row.role == .assistant && row.aside != nil)
            if isWork {
                work.append(row)
            } else {
                close()
                items.append(.row(row))
            }
        }
        close()
        return items
    }

    /// A failed turn and a call's mark: their buttons act on the open chat.
    static func isForMainWindow(_ row: ChatMessage) -> Bool {
        row.turnFailure != nil || [VoiceCallChatLink.displayKind, VoiceCallChatLink.originDisplayKind].contains(row.displayKind)
    }

    static func seconds(_ rows: [ChatMessage]) -> TimeInterval? {
        let all = rows.compactMap { $0.tool?.duration ?? $0.stepDuration }
        return all.isEmpty ? nil : all.reduce(0, +)
    }
}
#endif
