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
    private var trying: Task<Void, Never>?
    /// Messages from here that may have gone, by where they went.
    private var lost: [QuietPanelChats.Place: QuietLostSend] = [:]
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
        .init(appState.quietPanelOwner(bot.bot))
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
        guard let chat, let place, !files.isEmpty else { return }
        let owner = composer(for: chat, at: place).composerDraftKeyOnScreen
        let pending = chat.state.composerDropRequest?.owner == AnyHashable(owner) ? chat.state.composerDropRequest?.providers ?? [] : []
        chat.state.composerDropRequest = AttachmentDropRequest(owner: owner, providers: pending + files)
    }

    // MARK: Its field

    /// What the field writes to. The words in it are kept for the place on
    /// screen, not for the main window's bot.
    func composer(for chat: BackgroundChat, at place: QuietPanelChats.Place) -> QuietPanelComposer {
        QuietPanelComposer(chat, owner: place.owner, appState: appState, line: { [chats] in chats.epoch }, lost: { [weak self] send in
            self?.lost[place] = send
            self?.settle()
        })
    }

    /// The field was made anew: the cursor goes back in.
    func takeCursor() {
        wantsField = true
        settle()
    }

    /// A message from here whose answer never came.
    var mayHaveGone: Bool { place.map { lost[$0] != nil } ?? false }

    private func lookForLost(in chat: BackgroundChat, at place: QuietPanelChats.Place) {
        lost = lost.filter { appState.isSignedInStill($0.key.owner) }
        guard let send = lost[place] else { return }
        switch chats.verdict(on: send, at: place) {
        case .unknown: return
        case .there: break
        case .absent:
            chat.state.composerRestoreRequests.append(ComposerRestoreRequest(
                dashboardID: place.dashboard, key: QuietPanelDraft.menu.key(place.owner), draft: send.draft, focuses: false, pending: nil
            ))
            chat.state.composerNotice = QuietLostSend.backWords
        }
        lost[place] = nil
    }

    /// What mail has to say to this chat's bot is said here too, while the
    /// window shows it at rest: otherwise the next time the main window does.
    func tellAboutMail(_ outbox: QuietMailOutbox = .shared) async {
        guard let (chat, key) = chatForMailWords else { return }
        let app = appState
        // Its own task: a say cut short would be taken for one that failed.
        await Task {
            await outbox.tell(in: key, isSame: app.richCardChatsAreSame) { words in
                // Another bot may be here by now, or a reply under way.
                guard let now = self.chatForMailWords, now.chat == chat else { return false }
                _ = QuietLostSends.shared.take(chat)
                // One whose answer got lost may be there: never said twice.
                return await app.sendInKeptChat(chat, text: words, returnsWordsIfItsPaneWent: false) || QuietLostSends.shared.take(chat)
            }
        }.value
    }

    private var chatForMailWords: (chat: BackgroundChat, key: String)? {
        guard isOpen, let place, let chat, chats.isLive(place), appState.canSendInKeptChat(chat), !chat.isRunning, !chats.isQueued(chat),
              lost[place] == nil, chat.state.predictive.isEmpty, let key = appState.quietMailChat(in: chat) else { return nil }
        return (chat, key)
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
            do { _ = try await chats.open(place, makes: true) } catch { failure = error as? QuietPanelChats.Problem ?? .offline }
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

    /// Not over and over, and not given up on either: nothing else may happen
    /// that would ask again.
    private func loadAgain() {
        guard !isOpening, trying == nil else { return }
        let wait = 2 - Date().timeIntervalSince(triedAt)
        guard wait > 0 else { return load() }
        trying = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.trying = nil
            self?.settle()
        }
    }

    /// The chat is there and live, and read: it is on screen.
    private func settle() {
        objectWillChange.send()
        guard isOpen, let place else { return }
        guard let chat else {
            if problem == nil { loadAgain() }
            return
        }
        if !chats.isLive(place), appState.isConnected { loadAgain() }
        lookForLost(in: chat, at: place)
        if wantsField, !isOpening {
            wantsField = false
            if let id = composer(for: chat, at: place).activeSessionId { chat.state.composerFocusRequest = ComposerFocusRequest(sessionID: id) }
        }
        guard turnState !== chat.state else { return }
        turnState = chat.state
        turn = chat.state.turnStateValues.map(\.isRunning).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] isRunning in
                if !isRunning { self?.noteSeen() }
            }
    }

    private func noteSeen() {
        if isOpen, let place { chats.noteSeen(place) }
    }

    func look(for chat: BackgroundChat?) -> QuietKitStatus.Look {
        let app = appState
        let name = bot.bot
        let live = app.botLiveChats(name)
        // A copy that no longer hears its chat stands where it stood then.
        let chat = place.flatMap { chats.isLive($0) ? chat : nil }
        if let chat, app.quietPanelWait(chat, name: "") != nil { return .waiting }
        if (live?.waiting ?? 0) > 0 { return .waiting }
        if chat?.isRunning == true || (live?.working ?? 0) > 0 { return .working }
        if let bot = AppState.linkedBot(named: name, in: app.shownBotRoster), app.isBotChatUnread(bot), !isOpen { return .unread }
        return .calm
    }
}
#endif
