import SwiftUI

/// A sent message being changed. Hermes hears of it only once it is sent
/// again: until then the chat stays whole, and cancelling changes nothing.
@MainActor
final class QuietMessageEditing: ObservableObject {
    static let shared = QuietMessageEditing()

    struct Edit: Equatable {
        let message: ChatMessage
        /// The chat it is in, by its draft.
        let key: ComposerDraftKey
        /// What was in the field before, which comes back after.
        let kept: ComposerDraft
        var isSending = false
    }

    /// Asked for on a bubble, for the composer to take up.
    @Published var request: ChatMessage?
    @Published private(set) var edit: Edit?

    func begin(_ message: ChatMessage, key: ComposerDraftKey, keeping draft: ComposerDraft, sameChat: Bool) {
        // From one message to another: the draft from before the first stays.
        edit = Edit(message: message, key: key, kept: sameChat ? edit?.kept ?? draft : draft)
    }

    func setSending(_ isSending: Bool) { edit?.isSending = isSending }

    /// Over, sent or not: what the field held before.
    func end() -> ComposerDraft? {
        defer { edit = nil }
        return edit?.kept
    }
}

/// A message's new words, on their way to take its place.
@MainActor
final class QuietReplacement {
    enum Outcome { case nothingChanged, tookBack, sent }

    let text: String
    let attachments: [Attachment]
    var outcome = Outcome.nothingChanged

    init(text: String, attachments: [Attachment]) {
        self.text = text
        self.attachments = attachments
    }
}

extension AppState {
    /// Takes `message` back with all that follows it, and sends `text` in its place.
    func quietResend(_ message: ChatMessage, as text: String, attachments: [Attachment]) async -> QuietReplacement.Outcome {
        if let done = await onChatRuntime(unreachable: .nothingChanged, {
            await self.quietResend(message, as: text, attachments: attachments)
        }) { return done }
        let context = composerSubmissionContext()
        guard isCurrentComposerSubmission(context), let client, let sessionID = activeSessionId else { return .nothingChanged }
        cancelChatResumeRestoration()
        let later = messages.drop { $0.id != message.id }.dropFirst()
        let replacement = QuietReplacement(text: text, attachments: attachments)
        let isSupported = await rewindLastTurns(
            retry: false, argument: "", editing: message,
            editingConfirmsLaterTurns: later.contains { $0.role == .user },
            replacement: replacement, client: client, sessionID: sessionID, context: context
        )
        if !isSupported {
            appendSlashOutput(
                AppLocalization.string("This Hermes can't take a message back. Update Hermes to edit and resend."), context: context
            )
        }
        return replacement.outcome
    }
}

/// Over the field while a message is being changed.
struct QuietEditingBar: View {
    let edit: QuietMessageEditing.Edit
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil").foregroundStyle(QuietTheme.textSecondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(edit.isSending ? "Sending the new version…" : "Editing message").font(.subheadline.weight(.semibold))
                if !edit.isSending {
                    Text("Replaces everything after it")
                        .font(.footnote)
                        .foregroundStyle(QuietTheme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if edit.isSending {
                ProgressView().frame(width: 44, height: 44)
            } else {
                Button(action: cancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Cancel editing"))
            }
        }
        .padding(.leading, 16)
        .padding(.top, 8)
    }
}
