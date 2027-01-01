#if targetEnvironment(macCatalyst) || DEBUG
import Combine
import UIKit

/// The menu bar window's chat: a bot's main chat, whichever bot was picked
/// there.
@MainActor
final class QuietMenuChat: ObservableObject {
    static let shared = QuietMenuChat()

    @Published private(set) var isOpen = false
    @Published private(set) var problem: QuietPanelChats.Problem?
    @Published private(set) var isOpening = false

    private let appStateNow: @MainActor () -> AppState
    private var appState: AppState { appStateNow() }
    let chats: QuietPanelChats
    let pick: QuietPanelBotPick
    private var seen: [AnyCancellable] = []
    private var turn: AnyCancellable?
    private weak var turnState: ChatState?
    private var triedAt = Date.distantPast
    private var loads = 0
    /// The cursor goes in the field once its chat is there.
    private var wantsField = false
    private static let line = "Menu bar chat"

    init(appState: @escaping @MainActor () -> AppState = { AppStateRuntimeRegistry.shared.appState }, chats: QuietPanelChats? = nil,
         pick: QuietPanelBotPick? = nil) {
        appStateNow = appState
        self.chats = chats ?? .shared
        self.pick = pick ?? .menu
    }

    var bot: QuietPanelBot { pick.shown(in: appState) }

    /// The one place the name, the rows and the field are all drawn from: a
    /// bot picked changes the three at once, and until its chat is here there
    /// is no field to send from.
    var place: QuietPanelChats.Place? {
        guard let dashboard = appState.activeDashboardID else { return nil }
        return .init(dashboard: dashboard, bot: bot.bot)
    }
    var chat: BackgroundChat? {
        guard !appState.showLogin, let place else { return nil }
        return chats.chat(place)
    }

    func opened() {
        isOpen = true
        wantsField = true
        problem = nil
        pick.panelOpened()
        chats.keepLine(true, for: Self.line)
        if seen.isEmpty {
            chats.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.settle() }.store(in: &seen)
            appState.objectWillChange.throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] _ in self?.settle() }.store(in: &seen)
        }
        load()
    }

    func closed() {
        guard isOpen else { return }
        isOpen = false
        seen = []
        turn = nil
        turnState = nil
        chats.leave(by: .menu)
        chats.keepLine(false, for: Self.line)
    }

    func picked(_ bot: String) {
        guard !AppState.profilesMatch(bot, self.bot.bot) || self.bot.notice != nil else { return }
        pick.pick(bot, in: appState)
        problem = nil
        wantsField = true
        if isOpen { load() }
    }

    func retry() { load() }

    /// Files dropped anywhere on the window, for its composer to stage.
    func dropped(_ files: [NSItemProvider]) {
        guard let chat, !files.isEmpty else { return }
        let owner = KeptComposerChat(chat, appState: appState).composerDraftKeyOnScreen
        let pending = chat.state.composerDropRequest?.owner == AnyHashable(owner) ? chat.state.composerDropRequest?.providers ?? [] : []
        chat.state.composerDropRequest = AttachmentDropRequest(owner: owner, providers: pending + files)
    }

    private func load() {
        guard isOpen, let place else { return }
        guard !appState.isSignedOutForBackgroundRun else {
            problem = .signedOut
            return
        }
        triedAt = Date()
        chats.hold(place, by: .menu)
        isOpening = true
        loads += 1
        let this = loads
        Task {
            var failure: QuietPanelChats.Problem?
            do { _ = try await chats.open(place) } catch { failure = error as? QuietPanelChats.Problem ?? .offline }
            // Asked again since: that one says how it went.
            guard this == loads else { return }
            isOpening = false
            // The bot went away, or the Hermes changed, with nobody picking.
            guard self.place == place else { return self.load() }
            if failure == .unavailable, !AppState.profilesMatch(place.bot, appState.quietPanelMainBot) {
                pick.noteFailed(place.bot)
                load()
                return
            }
            problem = failure
            settle()
        }
    }

    /// The chat is there and live, and read: it is on screen.
    private func settle() {
        objectWillChange.send()
        guard isOpen, let place else { return }
        guard let chat else {
            if problem == nil, !isOpening, Date().timeIntervalSince(triedAt) > 2 { load() }
            return
        }
        if !chats.isLive(place), appState.isConnected, !isOpening, Date().timeIntervalSince(triedAt) > 2 { load() }
        if wantsField, !isOpening {
            wantsField = false
            let composer = KeptComposerChat(chat, appState: appState)
            if let id = composer.activeSessionId { chat.state.composerFocusRequest = ComposerFocusRequest(sessionID: id) }
        }
        guard turnState !== chat.state else { return }
        turnState = chat.state
        turn = chat.state.turnStateValues.map(\.isRunning).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] isRunning in
                if !isRunning { self?.noteSeen() }
            }
    }

    private func noteSeen() {
        guard isOpen, let chat, let bot = AppState.linkedBot(named: self.bot.bot, in: appState.shownBotRoster) else { return }
        appState.noteBotChatSeen(sessionIDs: chat.sessionIDs.union(appState.botChatReadIDs(bot, dashboardID: nil)), bot: bot.name)
    }

    func look(for chat: BackgroundChat?) -> QuietKitStatus.Look {
        let app = appState
        let name = bot.bot
        let live = app.botLiveChats(name)
        if let chat, app.quietPanelWait(chat, name: "") != nil { return .waiting }
        if (live?.waiting ?? 0) > 0 { return .waiting }
        if chat?.isRunning == true || (live?.working ?? 0) > 0 { return .working }
        if let bot = AppState.linkedBot(named: name, in: app.shownBotRoster), app.isBotChatUnread(bot), !isOpen { return .unread }
        return .calm
    }
}
#endif
