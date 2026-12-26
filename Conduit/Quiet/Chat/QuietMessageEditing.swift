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

extension AppState {
    /// Takes down the notes that say a message is waiting in the composer,
    /// once it no longer is. They are saved with the chat, so an edit made
    /// before Quiet had its own bar left one there for good.
    func quietDropStaleNotes() {
        for id in Self.quietStaleNotes(in: messages) { removeLocalNote(id: id) }
    }

    static func quietStaleNotes(in messages: [ChatMessage]) -> [String] {
        // An edit's words wait in Quiet's bar, which says so itself.
        let edited = [
            AppLocalization.string("Took back your message."),
            AppLocalization.string("Took back your message and everything after it. It's in the composer to edit."),
            AppLocalization.string("Took back your message. It's in the composer to edit.")
        ]
        let undone = AppLocalization.string("Took back your last message. It's in the composer to edit.")
        return messages.indices.compactMap { index in
            let note = messages[index]
            guard isLocalNote(note) else { return nil }
            if edited.contains(note.content) { return note.id }
            guard note.content.hasPrefix(undone) else { return nil }
            let wroteAt = MessageTimestampFormatter.date(from: note.timestamp)
            let wentOn = messages.enumerated().contains { place, message in
                guard message.role == .user else { return false }
                if place > index { return true }
                guard let wroteAt, let sentAt = MessageTimestampFormatter.date(from: message.timestamp) else { return false }
                return sentAt > wroteAt
            }
            return wentOn ? note.id : nil
        }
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
