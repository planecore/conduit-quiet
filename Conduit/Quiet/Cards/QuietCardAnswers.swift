import CryptoKit
import SwiftUI

/// What the person answered on the cards of a chat, read back from the chat
/// itself: a tapped button sends a message, and that message under the card
/// is the answer. So it is the same after a relaunch and on every device.
/// Only where two cards could have sent the same words does the chat not say
/// whose they are: then the device that was tapped knows, and elsewhere both
/// stay open.
enum QuietCardAnswers {
    /// By the card's JSON, the words of the button or option.
    typealias Answers = [String: String]

    /// By the row that showed the cards. The last answer counts. Words this
    /// device didn't see tapped (`told`) answer a card only if no other could
    /// have sent them. And if they say nothing of their card ("Yes"), only as
    /// the next thing the person says: later they are about something else.
    @MainActor
    static func of(_ rows: [ChatMessage], told: Set<Tap>? = nil) -> [String: Answers] {
        guard QuietPreference.isOn else { return [:] }
        let told = told ?? QuietCardTaps.shared.told
        var asked: [String: [Asked]] = [:]
        var found: [String: Answers] = [:]
        var isNext: Set<String> = []
        for row in rows {
            if let source = source(row), let tool = row.tool {
                for way in ways(tool) { asked[way.message, default: []].append(Asked(row: row.id, source: source, way: way)) }
                isNext.insert(row.id)
            } else if row.role == .user, !asked.isEmpty {
                let message = plain(row.content)
                if let cards = asked[message] {
                    let open = cards.filter { found[$0.row]?[$0.way.card] != $0.way.answer }
                    let known = told.isEmpty ? nil : cards.last { told.contains(Tap(source: $0.source, card: $0.way.card, message: message, nth: $0.said)) }
                    let only = open.count == 1 ? open.first { $0.way.namesCard || isNext.contains($0.row) } : nil
                    if let card = known ?? only { found[card.row, default: [:]][card.way.card] = card.way.answer }
                    asked[message] = cards.map { Asked(row: $0.row, source: $0.source, way: $0.way, said: $0.said + 1) }
                }
                isNext = []
            }
        }
        return found
    }

    /// A tap as this device remembers it, with nothing of the chat's words:
    /// the card's row, the card, what it said, and how many times that had
    /// been said since the row.
    struct Tap: Hashable, Codable {
        let id: String

        init(source: String, card: String, message: String, nth: Int) {
            let text = [source, card, message, String(nth)].joined(separator: "\u{1F}")
            id = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }

        /// The tap about to send `message` from a card in the row `id`.
        init?(_ message: String, on card: RichCard, row id: String, in rows: [ChatMessage]) {
            guard let at = rows.lastIndex(where: { $0.id == id }), let source = QuietCardAnswers.source(rows[at]) else { return nil }
            let message = QuietCardAnswers.plain(message)
            let nth = rows[at...].count { $0.role == .user && QuietCardAnswers.plain($0.content) == message }
            self.init(source: source, card: card.normalizedJSON, message: message, nth: nth)
        }
    }

    private struct Asked {
        let row: String
        let source: String
        let way: Way
        var said = 0
    }

    /// What a row of cards is known by: its call's id, which a row read back
    /// from Hermes keeps, as it doesn't keep its own.
    private static func source(_ row: ChatMessage) -> String? {
        guard row.role == .tool, let tool = row.tool, tool.name.lowercased() == RichCard.toolName else { return nil }
        return tool.id ?? row.id
    }

    private static func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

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
    var actions: ChatRowActions?
    /// Its chat, when that isn't the open one.
    var keptChat: BackgroundChat?

    /// What a tap is about to send, so the answer is known to be this card's.
    @MainActor
    func tap(_ message: String, on card: RichCard) -> QuietCardAnswers.Tap? {
        (keptChat?.state.messages ?? actions?.appState.chatRowsOnScreen).flatMap { QuietCardAnswers.Tap(message, on: card, row: id, in: $0) }
    }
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
    @Environment(\.chatRowActions) private var actions
    @Environment(\.chatRowsKeptChat) private var keptChat

    func body(content: Content) -> some View {
        let isOn = QuietPreference.isOn, isBubble = isOn && !isInBubble
        content
            .environment(\.quietCardRow, isOn ? QuietCardRow(id: row, answers: answers[row] ?? [:], actions: actions, keptChat: keptChat) : nil)
            .padding(.trailing, isBubble ? QuietBubbleMetrics.agentTrailingGap + QuietBubbleMetrics.rowInset : 0)
            .padding(.leading, isBubble ? QuietBubbleMetrics.rowInset : 0)
    }
}

/// What buttons did: which cards have a message on its way, which taps didn't
/// arrive, which answered cards are open again, and, kept over a relaunch,
/// which card each answer came from.
@MainActor
final class QuietCardTaps: ObservableObject {
    static let shared = QuietCardTaps()
    static let toldKey = "quiet.card.taps"

    @Published private(set) var failed: Set<String> = []
    @Published private(set) var held: Set<String> = []
    @Published var open: Set<String> = []
    private(set) var told: Set<QuietCardAnswers.Tap> = []

    private let defaults: UserDefaults
    /// A message needs a moment to show in the chat and free its card.
    private let hold: Duration
    private var turns: [String: Int] = [:]

    init(defaults: UserDefaults = .standard, hold: Duration = .seconds(4)) {
        self.defaults = defaults
        self.hold = hold
        told = Set(kept)
    }

    static func key(_ button: RichButton, on card: RichCard, chat: String) -> String {
        RichCardTapMemory.key(card: card, button: button.id ?? button.label, chat: chat)
    }

    /// The whole card: one answer is given at a time, whichever it is.
    static func key(_ card: RichCard, chat: String) -> String { "\(chat) \(card.normalizedJSON)" }

    /// Whether a tap may send. One tap is one message: a second can come in
    /// the same moment, before the buttons are seen to be off. `tap` is what
    /// it says, for a card in a chat.
    func begins(_ key: String, on card: String, _ tap: QuietCardAnswers.Tap? = nil) -> Bool {
        guard QuietPreference.isOn else { return true }
        guard !held.contains(card) else { return false }
        failed.remove(key)
        held.formUnion([key, card])
        let turn = turns[card, default: 0] + 1
        turns[card] = turn
        Task { [weak self, hold] in
            try? await Task.sleep(for: hold)
            // Not one a later tap began.
            if let self, turns[card] == turn { held.subtract([key, card]) }
        }
        if let tap { tell(tap) }
        return true
    }

    /// Nothing was sent, so it can be tapped again at once.
    func failed(_ key: String, on card: String, _ tap: QuietCardAnswers.Tap? = nil) {
        failed.insert(key)
        held.subtract([key, card])
        if let tap { tell(tap, isSent: false) }
    }

    private var kept: [QuietCardAnswers.Tap] {
        defaults.data(forKey: Self.toldKey).flatMap { try? JSONDecoder().decode([QuietCardAnswers.Tap].self, from: $0) } ?? []
    }

    private func tell(_ tap: QuietCardAnswers.Tap, isSent: Bool = true) {
        let all = Array((kept.filter { $0 != tap } + (isSent ? [tap] : [])).suffix(200))
        told = Set(all)
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.toldKey)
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
