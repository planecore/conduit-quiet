import SwiftUI

/// What the person answered on the cards of a chat, read back from the chat
/// itself: a tapped button sends a message, and that message under the card
/// is the answer. So it is the same after a relaunch and on every device,
/// with nothing kept beside the chat.
enum QuietCardAnswers {
    /// By the card's JSON, the words of the button or option.
    typealias Answers = [String: String]

    /// By the row that showed the cards. The last answer counts. Words that
    /// say nothing of their card ("Yes") answer it only as the next thing the
    /// person says: later they are about something else.
    static func of(_ rows: [ChatMessage]) -> [String: Answers] {
        guard QuietPreference.isOn else { return [:] }
        var asked: [String: (row: String, way: Way)] = [:]
        var found: [String: Answers] = [:]
        var isNext: Set<String> = []
        for row in rows {
            if row.role == .tool, let tool = row.tool, tool.name.lowercased() == RichCard.toolName {
                for way in ways(tool) { asked[way.message] = (row.id, way) }
                isNext.insert(row.id)
            } else if row.role == .user, !asked.isEmpty {
                if let (id, way) = asked[row.content.trimmingCharacters(in: .whitespacesAndNewlines)], way.namesCard || isNext.contains(id) {
                    found[id, default: [:]][way.card] = way.answer
                }
                isNext = []
            }
        }
        return found
    }

    private struct Way {
        let message: String
        let card: String
        let answer: String
        /// It has a word of the card's title in it.
        let namesCard: Bool
    }
    private static let memo = FinishedToolMemo<[Way]>()

    private static func ways(_ tool: ToolActivity) -> [Way] {
        memo.value(for: tool) {
            (RichBoard.board(for: tool)?.cards ?? []).flatMap { card in
                let title = words(card.title ?? "").filter { $0.count > 2 }
                return messages(card).map {
                    Way(message: $0.key, card: card.normalizedJSON, answer: $0.value, namesCard: !title.isDisjoint(with: words($0.key)))
                }
            }
        }
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    /// Each message `card` can send, and the words it stands for.
    static func messages(_ card: RichCard) -> [String: String] {
        var all: [String: String] = [:]
        for button in buttons(card) {
            switch button.action {
            case .tap: all[RichCardActionContext.message(label: button.label, title: card.title)] = button.label
            case .send: if let target = button.target { all[target.trimmingCharacters(in: .whitespacesAndNewlines)] = button.label }
            case .open, .copy, .run: break
            }
        }
        for option in card.options { if let message = choice(option, in: card) { all[message] = option.name } }
        return all
    }

    static func buttons(_ card: RichCard) -> [RichButton] {
        card.sections.flatMap(\.elements).compactMap(\.button) + card.actions
    }

    /// What choosing `option` says, or nil when it can't be said plainly.
    static func choice(_ option: RichOption, in card: RichCard) -> String? {
        let message = RichCardActionContext.message(label: option.name, title: card.title)
        return RichCardSchema.isPlainMessage(message) ? message : nil
    }

    /// The side a card of words reads from: a Hebrew one from the right, its
    /// table and its buttons too. Nil with Quiet off, and for pictures, maps,
    /// charts, code and whatever draws itself.
    static func side(_ card: RichCard) -> LayoutDirection? {
        guard QuietPreference.isOn, !card.runsCode else { return nil }
        switch card.kind {
        case .composed, .comparison, .stats, .steps, .contact, .status, .table, .timeline, .checklist, .list, .progress, .callout: break
        default: return nil
        }
        let words = card.title ?? card.options.first?.name ?? card.timeline.first?.stops.first?.text ?? card.list.first?.title
            ?? card.stats.first?.label ?? card.progress.first?.label ?? card.callout?.text ?? card.table?.columns.first ?? ""
        return QuietTextDirection.isRightToLeft(words).map { $0 ? .rightToLeft : .leftToRight }
    }

    /// Whether an answered card has done its work and folds: one that asked
    /// for a decision. Anything to read or play with stays, however many
    /// buttons it has.
    static func folds(_ card: RichCard) -> Bool {
        if card.kind == .comparison { return true }
        guard card.kind == .composed, !card.runsCode else { return false }
        let answers = buttons(card).filter { $0.action == .tap || $0.action == .send }
        return answers.contains { $0.action == .tap } || answers.count > 1
    }
}

/// The row whose cards these are, and what was answered on them.
struct QuietCardRow: Equatable {
    let id: String
    let answers: QuietCardAnswers.Answers
}

extension EnvironmentValues {
    /// Nil outside a chat, and with Quiet off.
    @Entry var quietCardRow: QuietCardRow?
    /// Inside a reply's bubble, where a card stands out from it a little
    /// rather than being one itself.
    @Entry var quietInBubble = false
    /// What a card stands on.
    @Entry var quietCardFill = QuietTheme.agentBubble
}

/// A board in Quiet's chat: as wide as the bot's other bubbles, and told
/// what was answered on it.
struct QuietBoardRow: ViewModifier {
    let row: String
    let answers: [String: QuietCardAnswers.Answers]

    @Environment(\.quietInBubble) private var isInBubble

    func body(content: Content) -> some View {
        let isOn = QuietPreference.isOn, isBubble = isOn && !isInBubble
        content
            .environment(\.quietCardRow, isOn ? QuietCardRow(id: row, answers: answers[row] ?? [:]) : nil)
            .padding(.trailing, isBubble ? QuietBubbleMetrics.agentTrailingGap + QuietBubbleMetrics.rowInset : 0)
            .padding(.leading, isBubble ? QuietBubbleMetrics.rowInset : 0)
    }
}

/// What buttons did since the app started: which taps didn't arrive, which
/// messages are on their way, and which answered cards are open again.
@MainActor
final class QuietCardTaps: ObservableObject {
    static let shared = QuietCardTaps()
    /// A message needs a moment to show in the chat and free its button.
    static let hold: TimeInterval = 4

    @Published private(set) var failed: Set<String> = []
    @Published private(set) var held: Set<String> = []
    @Published var open: Set<String> = []

    static func key(_ button: RichButton, on card: RichCard, chat: String) -> String {
        RichCardTapMemory.key(card: card, button: button.id ?? button.label, chat: chat)
    }

    /// Does `work` unless the same was done a moment ago: a second tap can
    /// come while what was tapped is on its way out.
    func once(_ key: String, _ work: () -> Void) {
        guard !held.contains(key) else { return }
        sent(key)
        work()
    }

    func began(_ key: String) { failed.remove(key) }
    func failed(_ key: String) { failed.insert(key) }

    /// One tap is one message, even before Hermes is seen to be busy with it.
    func sent(_ key: String) {
        held.insert(key)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.hold))
            self?.held.remove(key)
        }
    }
}

/// An answered card in one line that opens it again, to read it or to answer
/// otherwise. Any other card is drawn as it is.
struct QuietAnsweredCard<Content: View>: View {
    let card: RichCard
    @ViewBuilder let content: Content

    @Environment(\.quietCardRow) private var row
    @Environment(\.chatRowDisclosure) private var disclosure
    @Environment(\.layoutDirection) private var layoutDirection
    @ObservedObject private var taps = QuietCardTaps.shared

    var body: some View {
        drawn.environment(\.layoutDirection, QuietCardAnswers.side(card) ?? layoutDirection)
    }

    @ViewBuilder
    private var drawn: some View {
        if let row, let answer = row.answers[card.normalizedJSON], QuietCardAnswers.folds(card) {
            let key = "\(row.id) \(card.normalizedJSON)"
            let isOpen = taps.open.contains(key)
            VStack(alignment: .leading, spacing: 8) {
                QuietReceipt(symbol: "checkmark", title: answer, detail: card.title ?? "", isOpen: isOpen) {
                    disclosure?.willToggle(nil, row: row.id, to: !isOpen)
                    if isOpen { taps.open.remove(key) } else { taps.open.insert(key) }
                }
                .padding(.horizontal, QuietBubbleMetrics.horizontalPadding)
                .padding(.vertical, QuietBubbleMetrics.verticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .richCardSurface()
                if isOpen { content }
            }
            // Answered otherwise: done again.
            .onChange(of: answer) { taps.open.remove(key) }
        } else {
            content
        }
    }
}
