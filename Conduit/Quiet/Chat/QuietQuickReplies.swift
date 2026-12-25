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

    @AppStorage(Predictive.repliesKey) private var isOn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.v2Shell) private var shell
    /// Upstream takes the replies away while the chat is covered. Beside the
    /// open drawer the page still shows: they stay, so it doesn't jump.
    @State private var held: [String] = []

    static func shown(_ store: PredictiveStore, for messageID: String, isOn: Bool) -> [String] {
        guard isOn, store.isEmpty, store.isShowing, !store.isFolded, store.screen?.messageID == messageID else {
            return []
        }
        var seen = Set<String>()
        return store.currentReplies.map(\.text).filter { seen.insert($0).inserted }
    }

    var body: some View {
        let current = Self.shown(store, for: messageID, isOn: isOn)
        let replies = current.isEmpty && !shell.isTabActive ? held : current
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
            if !now.isEmpty || shell.isTabActive { held = now }
        }
    }

    private func ask(_ action: PredictiveComposerRequest.Action, _ text: String) {
        guard !store.tapIsGuarded() else { return }
        appState.requestPredictiveComposer(action, text: text)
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
