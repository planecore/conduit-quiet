import Foundation

/// While a call runs on the Watch, the chat it talks in counts as on screen.
///
/// What is asked in a Watch call runs as a turn in the bot's own chat, and
/// Hermes sends "reply ready" for each one that ends: the iPhone is locked in
/// a pocket, so no chat is on its screen, and the Watch shows the iPhone's
/// notifications. The answer just spoken on the wrist then buzzed it again as
/// a notification, turn after turn.
///
/// Hermes already keeps a reply quiet for a chat a device holds on screen
/// (`ChatOnScreen`). The iPhone holds the call's chats that way for as long
/// as the call lasts, renewed as an open chat's hold is: the bot's own chat,
/// and the chat of each job the call starts. Approvals and questions
/// still come, and so does every other chat. The hold is not let go when the
/// call ends: the answer to what was said last may land after it, and the
/// hold runs out by itself a minute and a half later.
@MainActor
final class QuietWatchCallHold {
    static let shared = QuietWatchCallHold()

    private var renewing: Task<Void, Never>?
    /// The bot's own chat, looked up once a call.
    private var botChat: ChatOnScreen.Claim?
    private var chatBot: String?
    /// The chats of the jobs the call started, as the Watch names them
    /// (`QuietWatchCallChats`): a request in a GPT-Live or Grok call runs as
    /// a job in a chat of its own, which only the Watch hears of.
    private var jobChats: [String] = []
    private var bot: String?

    func set(_ active: Bool, in appState: AppState) {
        guard QuietPreference.isOn else { return }
        guard active else {
            // The chats stay known: the last answer may land after the call,
            // and one more hold then still covers it.
            renewing?.cancel()
            renewing = nil
            return
        }
        guard renewing == nil else { return }
        (botChat, chatBot, jobChats) = (nil, nil, [])
        renewing = Task { @MainActor [weak self, weak appState] in
            while !Task.isCancelled, let self, let appState, appState.isWatchVoiceCallActive {
                await self.hold(in: appState)
                try? await Task.sleep(for: .seconds(ChatOnScreen.renewal))
            }
        }
    }

    /// The Watch named a job's chat: held at once, since the job may be done
    /// in a few seconds.
    func add(_ sessions: [String], in appState: AppState) {
        guard QuietPreference.isOn else { return }
        for session in sessions where !session.isEmpty && !jobChats.contains(session) { jobChats.append(session) }
        jobChats = Array(jobChats.suffix(Self.mostJobChats))
        Task { await hold(in: appState) }
    }

    private func hold(in appState: AppState) async {
        let call = WatchVoiceLink.shared.direct
        if let running = call.quietCallProfile { bot = running }
        // A call to a bot of another dashboard runs there, by its own bridge:
        // left as it was.
        guard ChatOnScreen.isTaken(by: appState.notifierPlugin), call.farDashboardID == nil,
              let bot, let bridge = appState.dashboardTicketBridge else { return }
        if chatBot != bot {
            botChat = await appState.watchCallBotChat(profile: bot).map { Self.claim(for: $0, bot: bot) }
            // Looked up once a call, found or not: a bot may have no chat yet.
            chatBot = bot
        }
        let claim = ChatOnScreen.Claim(profile: botChat?.profile ?? bot, sessionIDs: (botChat?.sessionIDs ?? []) + jobChats)
        guard !claim.sessionIDs.isEmpty else { return }
        let path = DashboardPath.withProfile(ChatOnScreen.path, profile: claim.profile)
        // As the Watch's own hold, where Hermes knows that device; an older
        // plugin refuses it, and the iPhone's hold stands in.
        for device in refusesWatch ? [ChatOnScreen.device] : [Self.device, ChatOnScreen.device] {
            let body = ChatOnScreen.body(device: device, claim: claim, holdSeconds: Self.holdSeconds)
            do {
                _ = try await bridge.requestJSON(path: path, method: "PUT", body: body,
                                                 timeoutMilliseconds: ChatOnScreen.timeoutMilliseconds)
                return
            } catch {
                if device == Self.device { refusesWatch = true }
            }
        }
    }

    private var refusesWatch = false

    /// As long as an open chat's hold: three renewals, so one lost on the way
    /// doesn't end it.
    static var holdSeconds: Int { Int(ChatOnScreen.renewal) * ChatOnScreen.renewalsPerHold }
    /// The Watch's own hold at Hermes (chat_on_screen.py keeps one a device
    /// kind), so the chat open on the iPhone and the call's never replace
    /// each other.
    nonisolated static let device = "watch"
    /// With the bot's chat, within what Hermes takes in one hold.
    nonisolated static let mostJobChats = 12

    /// The chat's own ids, under the profile it lives in.
    nonisolated static func claim(for chat: VoiceThreadTarget, bot: String) -> ChatOnScreen.Claim {
        ChatOnScreen.Claim(profile: chat.profile ?? bot, sessionIDs: [chat.runtimeSessionID, chat.storedSessionID ?? ""])
    }
}
