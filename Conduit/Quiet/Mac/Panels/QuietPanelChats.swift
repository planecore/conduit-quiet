#if targetEnvironment(macCatalyst) || DEBUG
import Combine
import Foundation

/// The chats the Mac's two panels show, Quick Chat's and the menu bar
/// window's. AppState has one open chat, and it is the main window's: a
/// panel never opens one there. It follows its chat as upstream's pane and
/// chat windows do (`BackgroundChat`, `windowChatIDs`): a copy with its own
/// rows and turn, which the chat's events reach whatever else is open, and
/// its own send, which names the chat by its id. So a panel changes nothing
/// the main window shows, and a message goes where the panel says.
@MainActor
final class QuietPanelChats: ObservableObject {
    static let shared = QuietPanelChats()

    enum Holder: Hashable { case quick, menu }

    struct Place: Hashable {
        let owner: QuietKitOwner
        let dashboard: UUID
        /// A side chat; nil for the bot's main chat, whichever that is now.
        let session: String?

        init?(_ owner: QuietKitOwner, session: String? = nil) {
            guard let dashboard = owner.dashboard else { return nil }
            self.owner = owner
            self.dashboard = dashboard
            self.session = session
        }

        var bot: String { owner.bot }
        /// What the copy is held under, as a chat window's is under its key.
        /// Another sign-in's is another.
        var key: String {
            "quiet/\(dashboard.uuidString)/\(owner.account)/\(bot.lowercased())/\(session ?? "main")"
        }
    }

    enum Problem: Error, Equatable {
        case signedOut, offline
        /// Hermes has no such bot or chat.
        case unavailable
        /// The bot has no main chat yet. Its first message makes one.
        case noChat
    }

    private struct Attachment {
        /// The connection its events come over.
        var epoch: Int
        /// When Hermes last said this is the chat.
        var checkedAt: Date
    }

    private let appStateNow: @MainActor () -> AppState
    private var appState: AppState { appStateNow() }
    private var held: [Holder: Place] = [:]
    private var leaving: [Holder: Task<Void, Never>] = [:]
    private var attached: [Place: Attachment] = [:]
    private var opening: [Place: Task<BackgroundChat, any Error>] = [:]
    /// Connections so far: a copy's events stop with the one it was made on.
    private(set) var epoch = 0
    /// The line went since the app opened.
    private var hasDropped = false
    private var connection: AnyCancellable?
    /// A chat is let go this long after its panel closed, so opening it
    /// again shows it at once.
    static let linger: Duration = .seconds(600)

    init(appState: @escaping @MainActor () -> AppState = { AppStateRuntimeRegistry.shared.appState }) { appStateNow = appState }

    func watch() {
        guard connection == nil else { return }
        var wasConnected = appState.isConnected
        connection = appState.isConnectedValues.removeDuplicates().dropFirst().sink { [weak self] isConnected in
            guard let self else { return }
            self.epoch += 1
            if !isConnected { QuietChatWaits.shared.forgetAll() }
            if wasConnected, !isConnected { self.hasDropped = true }
            wasConnected = isConnected
            self.objectWillChange.send()
        }
    }

    // MARK: Which chat

    /// The place's chat as it is followed now. Never another bot's: a copy
    /// that turns out to be one is no copy of this place.
    func chat(_ place: Place) -> BackgroundChat? {
        guard isHere(place), let chat = appState.windowChat(place.key),
              AppState.profilesMatch(appState.keptChatRunsIn(chat), place.bot) else { return nil }
        return chat
    }

    /// On the Hermes the app is on, signed in as it was.
    func isHere(_ place: Place) -> Bool { appState.quietPanelOwner(place.bot) == place.owner }

    /// Whether its copy still gets the chat's events.
    func isLive(_ place: Place) -> Bool {
        appState.isConnected && attached[place]?.epoch == epoch && chat(place) != nil
    }

    func hold(_ place: Place, by holder: Holder) {
        leaving.removeValue(forKey: holder)?.cancel()
        guard held[holder] != place else { return }
        let before = held.updateValue(place, forKey: holder)
        // A message may still be on its way there.
        if let before { release(before, after: Self.linger) }
    }

    /// The panel closed.
    func leave(by holder: Holder) {
        guard let place = held[holder], leaving[holder] == nil else { return }
        leaving[holder] = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.linger)) != nil, let self else { return }
            self.leaving[holder] = nil
            self.held[holder] = nil
            self.release(place, after: .zero)
        }
    }

    private func release(_ place: Place, after delay: Duration) {
        Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard let self, !self.held.values.contains(place), self.opening[place] == nil else { return }
            self.attached[place] = nil
            self.appState.closeChatWindow(place.key)
        }
    }

    // MARK: The connection

    private var lines: [String: any NSObjectProtocol] = [:]

    /// While a panel is open, or an answer is on its way to one, Conduit may
    /// connect by itself, as it may for a shortcut's run: with the main
    /// window closed nothing else lets it. The app isn't said to be in
    /// front, which would mark the main window's chat read unseen.
    func keepLine(_ on: Bool, for reason: String) {
        if on, lines[reason] == nil {
            lines[reason] = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: reason)
            appState.shortcutSendsRunning += 1
        } else if !on, let activity = lines.removeValue(forKey: reason) {
            ProcessInfo.processInfo.endActivity(activity)
            appState.endShortcutSend()
        }
    }

    // MARK: Following it

    /// The place's chat, followed and live. `checkedWithin`: a main chat is
    /// asked for again once that old, as a bot's moves on with a /new on
    /// another device. `makes`: a bot with no main chat gets one, as the main
    /// window gives it one.
    func open(_ place: Place, checkedWithin limit: TimeInterval = 15, makes: Bool = false) async throws -> BackgroundChat {
        watch()
        if isLive(place), let chat = chat(place), place.session != nil || fresh(place, limit) { return chat }
        while let under = opening[place] {
            do { return try await under.value } catch Problem.noChat where makes {
                // Asked by one that makes none.
                if opening[place] == under { opening[place] = nil }
            }
        }
        // Its own task: a view that goes away mid-open doesn't cut it off.
        let task = Task { try await self.follow(place, makes: makes) }
        opening[place] = task
        defer { if opening[place] == task { opening[place] = nil } }
        let chat = try await task.value
        objectWillChange.send()
        return chat
    }

    private func fresh(_ place: Place, _ limit: TimeInterval) -> Bool {
        attached[place].map { Date().timeIntervalSince($0.checkedAt) < limit } ?? false
    }

    private func follow(_ place: Place, makes: Bool) async throws -> BackgroundChat {
        let app = appState
        guard isHere(place) else { throw Problem.unavailable }
        guard !app.isSignedOutForBackgroundRun else { throw Problem.signedOut }
        return try await QuietWatchChats.whileConnecting(app) {
            guard await app.connectForBackgroundRun(deadline: Date().addingTimeInterval(20)) else {
                throw app.isSignedOutForBackgroundRun ? Problem.signedOut : Problem.offline
            }
            // Locked, or its sign-in ran out.
            guard !app.showLogin else { throw Problem.signedOut }
            guard isHere(place) else { throw Problem.unavailable }
            let now = epoch
            let (target, title) = try await target(of: place, makes: makes)
            try stillThere(place, now)
            if let chat = chat(place), chat.answers(to: target), attached[place]?.epoch == now {
                attached[place]?.checkedAt = Date()
                return chat
            }
            if let chat = try await followOnScreen(target, for: place) {
                attached[place] = .init(epoch: now, checkedAt: Date())
                return chat
            }
            try stillThere(place, now)
            let chat = try await resume(target, title: title, for: place, epoch: now)
            attached[place] = .init(epoch: now, checkedAt: Date())
            return chat
        }
    }

    private func stillThere(_ place: Place, _ epoch: Int) throws {
        guard isHere(place) else { throw Problem.unavailable }
        guard self.epoch == epoch, appState.isConnected else { throw Problem.offline }
    }

    /// The chat's stored id. A main chat's is found by its bot, as the
    /// bot's row in the app finds it.
    private func target(of place: Place, makes: Bool) async throws -> (id: String, title: String) {
        if let session = place.session { return (session, chat(place)?.title ?? "") }
        let reference = WidgetConversationReference(
            kind: .bot, scopeProfile: place.bot, botName: place.bot, botLabel: nil, sessionID: place.bot, isUnverified: true
        )
        do {
            let found = try await appState.makeShortcutSendBackend().pickedChat(
                ShortcutPickedChat(dashboardID: place.dashboard, reference: reference, title: nil)
            )
            guard let owner = found.profile, AppState.profilesMatch(owner, place.bot) else { throw Problem.unavailable }
            return (found.storedSessionID ?? found.runtimeSessionID, found.title)
        } catch let problem as Problem {
            throw problem
        } catch {
            guard error as? ShortcutSendError == .chatUnavailable || HermesClient.isSessionNotFoundError(error) else { throw Problem.offline }
            return try await firstChat(of: place, makes: makes)
        }
    }

    /// The lookup found no main chat. A bot that has none yet gets one the
    /// way the main window makes it (`createAndOpenBotChat`), which opens it
    /// there as well: the hidden chat, then its title, which is what tells it
    /// from any other, and whoever took the title first has the chat.
    private func firstChat(of place: Place, makes: Bool) async throws -> (id: String, title: String) {
        let app = appState
        let now = epoch
        guard let client = app.client else { throw Problem.offline }
        // A Hermes with no list of bots says nothing of this one.
        guard !app.quietPanelBots.isEmpty else { throw Problem.noChat }
        guard let bot = app.quietPanelBots.first(where: { AppState.profilesMatch($0.name, place.bot) }) else { throw Problem.unavailable }
        func found() async throws -> String? {
            var rows: [BotChatLookupRow] = []
            var isMissing = false
            do { rows = try await app.botChatLookupRows(client, profile: bot.name) } catch {
                guard HermesClient.isSessionNotFoundError(error) else { throw Problem.offline }
                isMissing = true
            }
            try stillThere(place, now)
            switch BotChatResolver.resolve(rows: rows, rosterCanonicalID: bot.canonicalSessionID, lookupConfirmedMissing: isMissing) {
            case .success(.openExisting(_, let id)): return id
            case .success(.create): return nil
            // It had one a moment ago: not to be known now.
            case .failure: throw Problem.offline
            }
        }
        if let id = try await found() { return (id, bot.displayLabel) }
        guard makes else { throw Problem.noChat }
        let work = app.chatResumeLifecycleOperations
        var stored: String?
        do {
            let made = if let create = work.createBotChat { try await create(client, bot.name) } else {
                try await client.createBotChatSession(profile: bot.name)
            }
            try stillThere(place, now)
            if let title = work.titleBotChat {
                try await title(client, made.sessionId, BotMode.canonicalChatTitle, bot.name)
            } else {
                try await client.setSessionTitle(made.sessionId, title: BotMode.canonicalChatTitle, profile: bot.name)
            }
            stored = made.storedSessionId
        } catch where BotChatTitleCollision.isError(error) {
            // Made on another device in the same moment.
        } catch let problem as Problem { throw problem } catch { throw Problem.offline }
        try stillThere(place, now)
        if let stored { return (stored, bot.displayLabel) }
        guard let id = try await found() else { throw Problem.offline }
        return (id, bot.displayLabel)
    }

    /// The main window has this very chat open: its rows and its turn as
    /// they stand there, and the events reach both from now on.
    private func followOnScreen(_ target: String, for place: Place) async throws -> BackgroundChat? {
        let app = appState
        func ids() -> Set<String>? {
            guard app.activeRoomSurface == nil, app.farChat == nil, let open = app.activeSessionId else { return nil }
            var ids = app.followedSessionIDs(forChatOpenAs: open)
            // A bot's chat is in no list to name its stored id.
            for profile in [place.bot, app.activeProfile] {
                if let stored = app.conversationIdentityIndex.durableID(forRuntime: open, profile: profile) { ids.insert(stored) }
            }
            return ids.contains(target) ? ids : nil
        }
        // After a drop the rows there are from before it, and nothing says
        // when they no longer are: an answer that came meanwhile, or a
        // message that had arrived after all, was missing here. Hermes gives
        // the same chat under the same id, so the window loses nothing.
        guard !hasDropped else { return nil }
        // It may be opening still. An empty chat stays empty: no long wait.
        for _ in 0..<20 {
            guard ids() != nil else { return nil }
            if app.offlineChatPresentation == nil, !app.messages.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let ids = ids(), let open = app.activeSessionId, app.offlineChatPresentation == nil, !app.messages.isEmpty else { return nil }
        register(place, ids)
        app.followChatOnScreen(answering: ids, openAs: open, turnRunning: app.turnState.isRunning, staysBeside: true)
        guard let chat = chat(place) else {
            app.closeChatWindow(place.key)
            return nil
        }
        // What it waits on stands in those rows, and no event tells it again.
        note(app.openChatWaitingCards, in: open)
        return chat
    }

    /// As upstream's `resumeAndFollow`, for a bot's own chat: that one
    /// follows a workstream, and calls no chat a bot's.
    private func resume(_ target: String, title: String, for place: Place, epoch: Int) async throws -> BackgroundChat {
        let app = appState
        guard let client = app.client else { throw Problem.offline }
        let runtime = app.runtimeOnScreen
        let workspace = app.activeProfile
        let resumed: SessionResumeResult
        do { resumed = try await app.resumeFollowedChat(target, using: client, profile: place.bot) } catch { throw Problem.offline }
        try stillThere(place, epoch)
        guard app.activeProfile == workspace, app.runtimeOnScreen === runtime else { throw Problem.offline }
        let stored = resumed.storedSessionId ?? target
        runtime.conversationIdentityIndex.recordAuthoritative(
            runtimeID: resumed.sessionId, durableID: stored, profile: place.bot, source: .resume
        )
        let state = app.followedChatState(from: resumed)
        // What it was waiting on may have been answered meanwhile; what it
        // waits on now it says.
        QuietChatWaits.shared.forget([target, resumed.sessionId, stored].reduce(into: chat(place)?.sessionIDs ?? []) { $0.insert($1) })
        if state.turnState.isRunning { noteWaits(of: resumed) }
        let chat = adopt([target, resumed.sessionId, stored], runtime: resumed.sessionId, stored: stored,
                         title: title, state: state, for: place)
        await app.rereadFollowedTurn(resumed, seeded: state, on: runtime, profile: place.bot)
        return chat
    }

    /// What the chat's turn stands at, asked before anybody followed it here.
    private func noteWaits(of resumed: SessionResumeResult) {
        let waits = QuietChatWaits.shared, id = resumed.sessionId, now = resumed.snapshot
        // The rows of the last turn, and what Hermes lists beside them.
        note(resumed.messages[ChatMessage.lastTurnStart(in: resumed.messages)...], in: id)
        for asked in [now.pendingClarify].compactMap({ $0 }) + now.additionalPendingClarifies {
            waits.note(.clarify(sessionId: id, activity: asked))
        }
        for asked in ([now.pendingApprovalPayload].compactMap { $0 } + now.promptApprovalPayloads)
            .compactMap({ MessageNormalizer.approvalActivity(from: $0, sessionId: id) }) {
            waits.note(.approval(sessionId: id, activity: asked))
        }
        for asked in now.pendingInputPrompts { waits.note(.inputPrompt(sessionId: id, activity: asked)) }
        if let asked = now.pendingConnectionPayload.flatMap({ ConnectionActivity.from(payload: $0, sessionId: id) }) {
            waits.note(.connection(sessionId: id, activity: asked))
        }
    }

    private func note(_ rows: some Collection<ChatMessage>, in id: String) {
        for row in rows {
            if var asked = row.approval, AppState.quietWait(row) != nil {
                asked.status = .pending
                QuietChatWaits.shared.note(.approval(sessionId: id, activity: asked))
            }
            if let asked = row.clarify { QuietChatWaits.shared.note(.clarify(sessionId: id, activity: asked)) }
            if let asked = row.inputPrompt, asked.isAnswerable { QuietChatWaits.shared.note(.inputPrompt(sessionId: id, activity: asked)) }
            if let asked = row.connection { QuietChatWaits.shared.note(.connection(sessionId: id, activity: asked)) }
        }
    }

    private func adopt(_ ids: Set<String>, runtime: String, stored: String?, title: String,
                       state: ChatState, for place: Place) -> BackgroundChat {
        let app = appState
        let isMain = place.session == nil
        let isInUse = AppState.profilesMatch(place.bot, app.activeProfile)
        let chat = BackgroundChat(
            sessionIDs: ids,
            // Saved by it among the chats of the profile in use: another
            // bot's side chat isn't one of those.
            durableSessionID: isMain || isInUse ? stored : nil,
            title: title, dashboardID: place.dashboard, profile: app.activeProfile, runsIn: place.bot, isBotChat: isMain,
            botChatCopyOwner: isMain ? ChatResumeStore.rpcProfileName(place.bot).map { .init(bot: $0, openAs: stored ?? runtime) } : nil,
            state: state
        )
        register(place, ids)
        app.backgroundChats = BackgroundChat.adding(chat, to: app.currentBackgroundChats(), keeping: app.keptChatIDs)
        app.besideChatLive.moved(keeping: app.backgroundChats)
        // Its next message goes to the id Hermes just gave.
        app.noteKeptChatEvent(chat, sessionID: runtime)
        return chat
    }

    /// Held like a chat window's, so it is followed with no reply running.
    private func register(_ place: Place, _ ids: Set<String>) {
        let app = appState
        app.windowChatIDs.removeAll { $0.contains(place.key) }
        app.windowChatIDs.append(ids.union([place.key]))
        app.windowChatOwners[place.key] = FarChatOwner(dashboardID: place.dashboard, profile: app.activeProfile)
    }

    // MARK: What became of it

    /// Whether a message whose answer never came is in the chat after all.
    /// Hermes stores a message before it starts on it, so a chat read again
    /// over a new connection, with nothing running or waiting there, has it
    /// or never got it. A line that went is always read again over
    /// (`followOnScreen`), never taken from the main window's rows.
    func verdict(on lost: QuietLostSend, at place: Place) -> QuietLostSend.Verdict {
        guard let chat = chat(place) else { return .unknown }
        if lost.ask.row(in: chat.state.messages) != nil { return .there }
        guard isLive(place), let read = attached[place]?.epoch, read > lost.line, !chat.isRunning, !isQueued(chat),
              // A bot's main chat may be another by now.
              !chat.sessionIDs.isDisjoint(with: lost.chat), appState.reconciliation == nil else { return .unknown }
        return .absent
    }

    func isQueued(_ chat: BackgroundChat) -> Bool {
        chat.state.authorityQueue.rows.contains { $0.status == .queued || $0.status == .started }
    }

    /// Read here: no longer news in the app's own lists.
    func noteSeen(_ place: Place) {
        let app = appState
        guard let chat = chat(place) else { return }
        if place.session == nil {
            guard let bot = AppState.linkedBot(named: place.bot, in: app.shownBotRoster) else { return }
            app.noteBotChatSeen(sessionIDs: chat.sessionIDs.union(app.botChatReadIDs(bot, dashboardID: nil)), bot: bot.name)
        } else if let row = app.sessions.first(where: { !chat.sessionIDs.isDisjoint(with: $0.nestingIDs) }) {
            app.markSessionRead(row)
        }
    }

    // MARK: A side chat

    /// A new side chat with the bot, for the message about to go there.
    func makeSideChat(of owner: QuietKitOwner) async throws -> Place {
        watch()
        let app = appState
        let bot = owner.bot
        guard !app.isSignedOutForBackgroundRun else { throw Problem.signedOut }
        return try await QuietWatchChats.whileConnecting(app) {
            guard await app.connectForBackgroundRun(deadline: Date().addingTimeInterval(20)), let client = app.client else {
                throw app.isSignedOutForBackgroundRun ? Problem.signedOut : Problem.offline
            }
            guard !app.showLogin else { throw Problem.signedOut }
            guard app.quietPanelOwner(bot) == owner else { throw Problem.unavailable }
            let now = epoch
            let isInUse = AppState.profilesMatch(bot, app.activeProfile)
            let made: ChatResumeLifecycleOperations.BranchResult
            do {
                if let create = app.chatResumeLifecycleOperations.createSession {
                    made = try await create(client, nil)
                } else {
                    made = try await client.createSession(inProfile: isInUse ? nil : bot)
                }
            } catch { throw Problem.offline }
            // An older Hermes makes it in its own profile, whatever was asked.
            if let owner = made.profile, !AppState.profilesMatch(owner, bot) { throw Problem.unavailable }
            guard let place = Place(owner, session: made.storedSessionId ?? made.sessionId) else { throw Problem.unavailable }
            try stillThere(place, now)
            _ = adopt([made.sessionId, place.session ?? made.sessionId], runtime: made.sessionId, stored: made.storedSessionId,
                      title: "", state: ChatState(), for: place)
            attached[place] = .init(epoch: now, checkedAt: Date())
            return place
        }
    }
}
#endif
