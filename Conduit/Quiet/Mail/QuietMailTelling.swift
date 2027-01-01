import SwiftUI

extension AppState {
    /// The open chat while it can take a message, and mail has something to
    /// say in one.
    var quietChatForMailWords: String? {
        guard !QuietMailOutbox.shared.untold.isEmpty, isConnected, composerIsEnabled, !chatOnScreenIsBusy, !quietTurnWaitsForHermes
        else { return nil }
        return richCardChat
    }

    /// Says what mail has to say in the open chat as the person's own
    /// message. Nothing is, while they have words of their own in the composer.
    func quietTellAboutMail() async {
        guard let chat = quietChatForMailWords, quietMaySay(in: chat) else { return }
        // Its own task: a say cut short would be taken for one that failed.
        await Task {
            await QuietMailOutbox.shared.tell(in: chat, isSame: richCardChatsAreSame) { await quietSay($0, in: chat) }
        }.value
    }

    private func quietMaySay(in chat: String) -> Bool {
        RichCardActionContext.mayFollowUp(
            tappedIn: chat, openChat: richCardChat, composerIsEnabled: composerIsEnabled,
            draft: predictive.draft, stagedAttachments: predictive.hasStagedAttachments, sameChat: richCardChatsAreSame
        )
    }

    /// Whether the chat took it: a composer that isn't there yet, or another
    /// chat opened meanwhile, leaves it unsaid.
    private func quietSay(_ words: String, in chat: String) async -> Bool {
        guard quietMaySay(in: chat) else { return false }
        let before = Set(messages.filter { $0.role == .user }.map(\.id))
        requestBoardFollowUp(.send, text: words)
        let request = predictiveComposerRequest?.id
        var tries = 0
        while tries < 60 || composerSendIsChecking {
            try? await Task.sleep(for: .milliseconds(50))
            tries += 1
            if messages.contains(where: { $0.role == .user && !before.contains($0.id) && $0.content.contains(words) }) { return true }
            let isOpen = richCardChat.map { richCardChatsAreSame(chat, $0) } == true
            // Left right after it was taken up: it went to this chat.
            if !isOpen { break }
        }
        // Never taken up: not to be sent by a composer that comes later.
        if let request, predictiveComposerRequest?.id == request {
            consumePredictiveComposerRequest(request)
            return false
        }
        // Gone with the chat, or in the composer, where the person can send it.
        return richCardChat.map { richCardChatsAreSame(chat, $0) } != true || predictive.draft.contains(words)
    }
}

/// Says what mail has to say once the chat it is for is open, whether or not
/// the email's card is on the screen.
struct QuietMailTelling: ViewModifier {
    let chatIsVisible: Bool

    @ObservedObject private var outbox = QuietMailOutbox.shared
    @State private var chat: String??

    func body(content: Content) -> some View {
        let chat = chat ?? AppState.quiet.quietChatForMailWords
        content
            .quietReads($chat) { $0.quietChatForMailWords }
            .task(id: "\(chat ?? "") \(chatIsVisible) \(outbox.held)") {
                guard chat != nil, chatIsVisible else { return }
                while !Task.isCancelled, !outbox.untold.isEmpty {
                    await AppState.quiet.quietTellAboutMail()
                    try? await Task.sleep(for: .seconds(5))
                }
            }
    }
}
