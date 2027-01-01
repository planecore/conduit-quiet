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

    /// `hidden`: rows whose board a reply draws in its own words.
    /// `showsBoard`: a tool's row that is a card to look at.
    static func items(_ rows: [ChatMessage], hidden: Set<String> = [], showsBoard: (ChatMessage) -> Bool = { _ in false }) -> [Item] {
        var items: [Item] = []
        var work: [ChatMessage] = []
        func close() {
            if !work.isEmpty { items.append(.work(work)) }
            work = []
        }
        for row in rows where !hidden.contains(row.id) {
            let isWork = row.role == .reasoning || (row.role == .tool && !showsBoard(row)) || (row.role == .assistant && row.aside != nil)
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

    static func seconds(_ rows: [ChatMessage]) -> TimeInterval? {
        let all = rows.compactMap { $0.tool?.duration ?? $0.stepDuration }
        return all.isEmpty ? nil : all.reduce(0, +)
    }
}
#endif
