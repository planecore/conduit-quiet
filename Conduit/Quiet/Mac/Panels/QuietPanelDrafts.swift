#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// Where a panel's unsent words and files are kept: with the app's other
/// drafts, so they outlast a quit and go at a sign-out as those do, under
/// the bot they are for. Neither panel shares them with the main window's
/// field, nor with the same chat on another device.
enum QuietPanelDraft: String {
    case quick = "quiet/quick"
    case menu = "quiet/menu"

    func key(_ owner: QuietKitOwner) -> ComposerDraftKey {
        ComposerDraftKey(dashboard: owner.dashboard, profile: owner.bot, sessionID: rawValue)
    }
}

/// Sends whose answer never came: each may be in its chat all the same.
@MainActor
final class QuietLostSends {
    static let shared = QuietLostSends()
    private let chats = NSHashTable<ChatState>.weakObjects()

    func note(_ chat: BackgroundChat, _ error: any Error) {
        if AppState.isAmbiguousPromptDelivery(error) { chats.add(chat.state) }
    }

    /// Whether the chat's last send was one, asked once.
    func take(_ chat: BackgroundChat) -> Bool {
        guard chats.contains(chat.state) else { return false }
        chats.remove(chat.state)
        return true
    }
}

/// A message that may have gone: what it was, for looking for it in the chat.
struct QuietLostSend {
    enum Verdict { case unknown, there, absent }

    let ask: QuietQuickAsk
    let draft: ComposerDraft
    /// The connection it went over, and the ids of the chat it went to.
    let line: Int
    let chat: Set<String>

    static var words: String { String(localized: "It may have gone. Check the chat.") }
    static var backWords: String { String(localized: "It didn't go. Your message is back here.") }
}

/// The menu bar window's composer: upstream's for a chat beside the open
/// one, with the panel's own draft, and with the words of a lost send kept
/// out of its field until it is known whether they went.
@MainActor
final class QuietPanelComposer: KeptComposerChat {
    private let owner: QuietKitOwner
    private let line: () -> Int
    private let lost: (QuietLostSend) -> Void

    init(_ chat: BackgroundChat, owner: QuietKitOwner, appState: AppState, line: @escaping () -> Int, lost: @escaping (QuietLostSend) -> Void) {
        self.owner = owner
        self.line = line
        self.lost = lost
        super.init(chat, appState: appState)
    }

    override var composerDraftKeyOnScreen: ComposerDraftKey { QuietPanelDraft.menu.key(owner) }
    override var durableComposerDraftKeyOnScreen: ComposerDraftKey { composerDraftKeyOnScreen }
    /// Upstream names the chat's own draft; the field here is this one.
    override var composerPrefillDraftKey: ComposerDraftKey? { super.composerPrefillDraftKey.map { _ in composerDraftKeyOnScreen } }

    override func submitComposer(
        text: String, attachments: [Attachment], context: ComposerSubmissionContext?, onBusy: (() -> Void)?,
        busyMode: BusyInputMode?, runsSlashCommands: Bool, voiceTurn: Bool = false, turnSurface: TurnSurface? = nil
    ) async -> Bool {
        let words = attachments.isEmpty && runsSlashCommands ? QuietQuickAsk.message(in: text) : text
        let ask = QuietQuickAsk(words, hasFiles: !attachments.isEmpty, in: chat.state.messages)
        let line = line(), prefill = chat.state.composerPrefillToken
        _ = QuietLostSends.shared.take(chat)
        if await super.submitComposer(text: text, attachments: attachments, context: context, onBusy: onBusy, busyMode: busyMode,
                                      runsSlashCommands: runsSlashCommands, voiceTurn: voiceTurn, turnSurface: turnSurface) {
            // A command's own message, which upstream puts in the field to
            // send again: it may have gone, as any other may.
            if chat.state.composerPrefillToken != prefill, QuietLostSends.shared.take(chat) {
                let back = chat.state.composerPrefillText
                consumeComposerPrefill(chat.state.composerPrefillToken)
                chat.state.composerNotice = nil
                lost(.init(ask: ask.asking(back), draft: ComposerDraft(text: back, attachments: []), line: line, chat: chat.sessionIDs))
            }
            return true
        }
        guard QuietLostSends.shared.take(chat) else { return false }
        lost(.init(ask: ask, draft: ComposerDraft(text: text, attachments: attachments), line: line, chat: chat.sessionIDs))
        return true
    }
}
#endif
