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
        let dashboard: UUID
        let bot: String
        /// A side chat; nil for the bot's main chat, whichever that is now.
        var session: String?

        /// What the copy is held under, as a chat window's is under its key.
        var key: String { "quiet/\(dashboard.uuidString)/\(bot.lowercased())/\(session ?? "main")" }
    }

    enum Problem: Error, Equatable {
        case signedOut, offline
        /// Hermes has no such bot or chat.
        case unavailable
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
    private var epoch = 0
    private var connection: AnyCancellable?
    /// A chat is let go this long after its panel closed, so opening it
    /// again shows it at once.
    static let linger: Duration = .seconds(600)

    init(appState: @escaping @MainActor () -> AppState = { AppStateRuntimeRegistry.shared.appState }) { appStateNow = appState }

    private func watch() {
        guard connection == nil else { return }
        connection = appState.isConnectedValues.removeDuplicates().dropFirst().sink { [weak self] _ in
            guard let self else { return }
            self.epoch += 1
            self.objectWillChange.send()
        }
    }

    // MARK: Which chat

    /// The place's chat as it is followed now. Never another bot's: a copy
    /// that turns out to be one is no copy of this place.
    func chat(_ place: Place) -> BackgroundChat? {
        guard appState.activeDashboardID == place.dashboard, let chat = appState.windowChat(place.key),
              AppState.profilesMatch(appState.keptChatRunsIn(chat), place.bot) else { return nil }
        return chat
    }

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
    /// asked for again once that old, as a bot's moves on with a /new, here
    /// or on another device.
    func open(_ place: Place, checkedWithin limit: TimeInterval = 15) async throws -> BackgroundChat {
        watch()
        if isLive(place), let chat = chat(place), place.session != nil || fresh(place, limit) { return chat }
        if let under = opening[place] { return try await under.value }
        // Its own task: a view that goes away mid-open doesn't cut it off.
        let task = Task { try await self.follow(place) }
        opening[place] = task
        defer { opening[place] = nil }
        let chat = try await task.value
        objectWillChange.send()
        return chat
    }

    /// A command sent there may have moved the bot to a new chat.
    func askAgain(_ place: Place) { attached[place]?.checkedAt = .distantPast }

    private func fresh(_ place: Place, _ limit: TimeInterval) -> Bool {
        attached[place].map { Date().timeIntervalSince($0.checkedAt) < limit } ?? false
    }

    private func follow(_ place: Place) async throws -> BackgroundChat {
        let app = appState
        guard app.activeDashboardID == place.dashboard else { throw Problem.unavailable }
        guard !app.isSignedOutForBackgroundRun else { throw Problem.signedOut }
        return try await QuietWatchChats.whileConnecting(app) {
            guard await app.connectForBackgroundRun(deadline: Date().addingTimeInterval(20)) else {
                throw app.isSignedOutForBackgroundRun ? Problem.signedOut : Problem.offline
            }
            // Locked, or its sign-in ran out.
            guard !app.showLogin else { throw Problem.signedOut }
            guard app.activeDashboardID == place.dashboard else { throw Problem.unavailable }
            let now = epoch
            let (target, title) = try await target(of: place)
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
        guard appState.activeDashboardID == place.dashboard else { throw Problem.unavailable }
        guard self.epoch == epoch, appState.isConnected else { throw Problem.offline }
    }

    /// The chat's stored id. A main chat's is found by its bot, as the
    /// bot's row in the app finds it.
    private func target(of place: Place) async throws -> (id: String, title: String) {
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
            throw error as? ShortcutSendError == .chatUnavailable ? Problem.unavailable : Problem.offline
        }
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
        // What it was waiting on already.
        if state.turnState.isRunning, let last = resumed.messages.last(where: { $0.role != .reasoning }) {
            if let approval = last.approval { QuietChatWaits.shared.note(.approval(sessionId: resumed.sessionId, activity: approval)) }
            if let question = last.clarify { QuietChatWaits.shared.note(.clarify(sessionId: resumed.sessionId, activity: question)) }
        }
        let chat = adopt([target, resumed.sessionId, stored], runtime: resumed.sessionId, stored: stored,
                         title: title, state: state, for: place)
        await app.rereadFollowedTurn(resumed, seeded: state, on: runtime, profile: place.bot)
        return chat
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

    // MARK: A side chat

    /// A new side chat with the bot, for the message about to go there.
    func makeSideChat(with bot: String, on dashboard: UUID) async throws -> Place {
        watch()
        let app = appState
        guard !app.isSignedOutForBackgroundRun else { throw Problem.signedOut }
        return try await QuietWatchChats.whileConnecting(app) {
            guard await app.connectForBackgroundRun(deadline: Date().addingTimeInterval(20)), let client = app.client else {
                throw app.isSignedOutForBackgroundRun ? Problem.signedOut : Problem.offline
            }
            guard !app.showLogin else { throw Problem.signedOut }
            guard app.activeDashboardID == dashboard else { throw Problem.unavailable }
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
            let place = Place(dashboard: dashboard, bot: bot, session: made.storedSessionId ?? made.sessionId)
            try stillThere(place, now)
            _ = adopt([made.sessionId, place.session ?? made.sessionId], runtime: made.sessionId, stored: made.storedSessionId,
                      title: "", state: ChatState(), for: place)
            attached[place] = .init(epoch: now, checkedAt: Date())
            return place
        }
    }
}
#endif
