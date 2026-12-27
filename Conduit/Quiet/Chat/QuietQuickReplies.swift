import SwiftUI

/// Answers to tap, under the words they answer and in the same bubble: full
/// width, a thin dashed line, no fill. Ignoring them and typing is fine.
struct QuietQuickReplies: View {
    let replies: [String]
    let send: (String) -> Void
    /// Puts it in the composer to change first (long press). Nil where the
    /// answer must be sent as it is.
    var edit: ((String) -> Void)?

    static let maxWidth: CGFloat = 480

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Array(replies.enumerated()), id: \.offset) { _, text in
                QuietQuickReply(text: text, send: send, edit: edit)
            }
        }
        .frame(maxWidth: Self.maxWidth)
        .padding(.top, 2)
    }
}

private struct QuietQuickReply: View {
    let text: String
    let send: (String) -> Void
    let edit: ((String) -> Void)?

    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        Text(verbatim: text)
            .font(.body)
            .foregroundStyle(QuietTheme.textPrimary)
            .quietNaturalSide(of: text)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 50)
            .overlay {
                shape.strokeBorder(
                    QuietTheme.textSecondary.opacity(0.7),
                    style: StrokeStyle(lineWidth: 1, dash: [3.5, 2.5])
                )
            }
            .contentShape(shape)
            .onTapGesture { send(text) }
            .onLongPressGesture(minimumDuration: 0.4) { edit?(text) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Sends this as your reply"))
            .accessibilityAction { send(text) }
            .accessibilityActions { if let edit { Button("Edit") { edit(text) } } }
    }
}

/// Upstream's suggested replies for `messageID`, once they arrive. Which ones
/// show, and when, is upstream's PredictiveStore's to say; Settings > Chat >
/// Predictive turns them on.
struct QuietSuggestedReplies: View {
    let messageID: String
    @ObservedObject var store: PredictiveStore
    let appState: AppState

    @ObservedObject private var kept = QuietKeptReplies.shared
    @AppStorage(Predictive.repliesKey) private var isOn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chatRowState) private var rowState
    /// Upstream takes the replies away while the chat is covered, reconnects
    /// or was left, and may ask for them again. What this message had stays
    /// meanwhile, so the chat doesn't jump.
    @State private var held: [String]

    init(messageID: String, store: PredictiveStore, appState: AppState) {
        self.messageID = messageID
        self.store = store
        self.appState = appState
        _held = State(initialValue: QuietKeptReplies.shared.replies[messageID] ?? [])
    }

    /// Whether replies from before can stand in: nothing is being written or
    /// was sent since, and the chat didn't hide them.
    private var mayHold: Bool {
        isOn && store.isEmpty && !store.isFolded
            && !rowState.isBusy && rowState.retryableReplyID == messageID
            && !store.hiddenSessions.contains(appState.activeSessionId ?? "")
    }

    static func shown(_ store: PredictiveStore, for messageID: String, isOn: Bool) -> [String] {
        guard isOn, store.isEmpty, store.isShowing, !store.isFolded, store.screen?.messageID == messageID else {
            return []
        }
        var seen = Set<String>()
        return store.currentReplies.map(\.text).filter { seen.insert($0).inserted }
    }

    var body: some View {
        let current = Self.shown(store, for: messageID, isOn: isOn)
        let replies = kept.sending > 0 ? [] : current.isEmpty && mayHold ? held : current
        Group {
            if !replies.isEmpty {
                QuietQuickReplies(
                    replies: replies,
                    send: { ask(.send, $0) },
                    edit: {
                        Haptics.light()
                        ask(.edit, $0)
                    }
                )
                .transition(.opacity)
            }
        }
        .animation(QuietTheme.motion(reduceMotion: reduceMotion), value: replies)
        .onChange(of: current, initial: true) { _, now in
            guard !now.isEmpty else { return }
            held = now
            QuietKeptReplies.shared.keep(now, for: messageID)
        }
    }

    private func ask(_ action: PredictiveComposerRequest.Action, _ text: String) {
        guard !store.tapIsGuarded() else { return }
        appState.requestPredictiveComposer(action, text: text)
    }
}

/// The replies last offered under each message, for as long as the app runs.
@MainActor
final class QuietKeptReplies: ObservableObject {
    static let shared = QuietKeptReplies()
    static let limit = 40

    private(set) var replies: [String: [String]] = [:]
    private var order: [String] = []
    /// Messages on their way out. The field is empty at once and the chat
    /// only hears of the message a moment later: in between, the replies
    /// offered before it would show again.
    @Published private(set) var sending = 0

    func sendBegan() { sending += 1 }
    func sendEnded() { sending = max(0, sending - 1) }

    func keep(_ texts: [String], for messageID: String) {
        order.removeAll { $0 == messageID }
        order.append(messageID)
        replies[messageID] = texts
        while order.count > Self.limit { replies[order.removeFirst()] = nil }
    }
}

/// A question the agent waits on, with answers to choose from: its words and
/// its choices in one bubble. Forms and questions with several answers keep
/// upstream's card.
struct QuietQuestionMessage: View {
    let message: ChatMessage

    @Environment(\.chatRowActions) private var rowActions

    static func draws(_ clarify: ClarifyActivity) -> Bool {
        guard let question = clarify.questions.first, clarify.questions.count == 1, !clarify.isForm else { return false }
        return !question.multiSelect && !question.choices.isEmpty && question.status != .expired
    }

    var body: some View {
        if let clarify = message.clarify, Self.draws(clarify), let question = clarify.questions.first {
            QuietAgentRow {
                VStack(alignment: .leading, spacing: 14) {
                    HugsIdealWidth { MarkdownText(source: question.question) }
                    if question.isAnswerable {
                        QuietQuickReplies(replies: question.choices.map(Self.words)) { picked in
                            guard let choice = question.choices.first(where: { Self.words($0) == picked }) else { return }
                            answer(choice.value, question, clarify)
                        }
                        if clarify.mayLeaveBlank(question) {
                            Button("Skip") { answer(nil, question, clarify) }
                                .font(.subheadline)
                                .foregroundStyle(QuietTheme.textSecondary)
                                .buttonStyle(.plain)
                                .frame(minHeight: 32)
                        }
                    } else if question.status == .submitting {
                        ProgressView().controlSize(.small)
                    } else if let answer = question.resolvedAnswer {
                        Label { Text(verbatim: answer) } icon: { Image(systemName: "checkmark") }
                            .font(.subheadline)
                            .foregroundStyle(QuietTheme.textSecondary)
                    }
                    if let error = question.error ?? clarify.error, !error.isEmpty {
                        Text(verbatim: error).font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                    }
                }
            }
        } else {
            ClarifyCard(message: message)
        }
    }

    private static func words(_ choice: ClarifyChoice) -> String {
        choice.label.isEmpty ? choice.value : choice.label
    }

    private func answer(_ value: String?, _ question: ClarifyQuestion, _ clarify: ClarifyActivity) {
        Haptics.selection()
        guard let appState = rowActions?.appState else { return }
        Task { await appState.respondToClarify(requestId: clarify.requestId, questionId: question.id, answer: value) }
    }
}
