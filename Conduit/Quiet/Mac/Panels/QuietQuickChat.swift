#if targetEnvironment(macCatalyst) || DEBUG
import Combine
import UIKit
import UniformTypeIdentifiers

/// Quick Chat: what its panel shows and where its messages go. The panel
/// itself is AppKit's (`QuietMacKit`) and holds nothing of its own but the
/// field's words while they are typed.
@MainActor
final class QuietQuickChat {
    static let shared = QuietQuickChat()

    /// The question asked last here, and its answer.
    private struct Exchange {
        let id = UUID()
        let bot: String
        let dashboard: UUID
        /// Nil until its side chat is made.
        var place: QuietPanelChats.Place?
        let isSide: Bool
        let question: String
        let label: String
        var isSending = true
        var answer = QuietQuickAnswer(isWorking: true)
    }

    /// Draws the panel. Set by what owns it.
    var show: (QuietKitQuick) -> Void = { _ in }
    /// Brings the main window to the chat.
    var openInApp: (_ place: QuietPanelChats.Place) -> Void = { _ in }

    private let appStateNow: @MainActor () -> AppState
    private var appState: AppState { appStateNow() }
    private let chats: QuietPanelChats
    private let pick: QuietPanelBotPick
    private let defaults: UserDefaults

    private(set) var isOpen = false
    private var closedAt: Date?
    private var isSide = false
    private var drafts: QuietQuickDrafts
    private var files: [String: [Attachment]] = [:]
    private var pictures: [String: Data] = [:]
    private var exchange: Exchange?
    private var problem: String?
    private var revision = 0
    private var isReading = 0

    private var seen: [AnyCancellable] = []
    private var answering: AnyCancellable?
    private weak var answeringState: ChatState?
    private var reopening: Task<Void, Never>?
    private var reopenedAt = Date.distantPast

    /// An exchange older than this, with the panel closed, is over: the next
    /// question starts afresh, in the main chat.
    static let kept: TimeInterval = 600
    private static let line = "Quick Chat"

    init(appState: @escaping @MainActor () -> AppState = { AppStateRuntimeRegistry.shared.appState }, chats: QuietPanelChats? = nil,
         pick: QuietPanelBotPick? = nil, defaults: UserDefaults = .standard) {
        appStateNow = appState
        self.chats = chats ?? .shared
        self.pick = pick ?? .quick
        self.defaults = defaults
        drafts = .stored(in: defaults)
    }

    // MARK: Which bot

    private var shownBot: QuietPanelBot { pick.shown(in: appState) }
    private func key(_ bot: String) -> String { QuietQuickDrafts.key(appState.activeDashboardID, bot) }

    /// Where a message sent now goes; nil for a side chat not made yet.
    private func destination(_ bot: String, _ dashboard: UUID) -> QuietPanelChats.Place? {
        guard isSide else { return .init(dashboard: dashboard, bot: bot) }
        // Follow-ups stay in the side chat the first message made.
        return exchange.flatMap { $0.isSide && $0.bot == bot && $0.dashboard == dashboard ? $0.place : nil }
    }

    // MARK: What the panel tells

    func opened(at now: Date = Date()) {
        isOpen = true
        if let closedAt, now.timeIntervalSince(closedAt) > Self.kept, exchange?.isSending != true {
            exchange = nil
            isSide = false
        }
        problem = nil
        if appState.savedDashboardRegistry.dashboards.isEmpty { drafts = .init() }
        pick.panelOpened()
        chats.keepLine(true, for: Self.line)
        watch()
        refresh()
        prepare()
    }

    func closed(at now: Date = Date()) {
        isOpen = false
        closedAt = now
        drafts.store(in: defaults)
        chats.leave(by: .quick)
        restIfDone()
    }

    func typed(_ text: String) {
        drafts.keep(text, for: key(shownBot.bot))
        // What went wrong is over once they write on.
        if problem != nil {
            problem = nil
            push()
        }
    }

    func picked(bot: String) {
        guard !AppState.profilesMatch(bot, shownBot.bot) || shownBot.notice != nil else { return }
        pick.pick(bot, in: appState)
        problem = nil
        // Its answer goes on in its own chat.
        if exchange?.isSending != true { exchange = nil }
        revision += 1
        refresh()
        prepare()
    }

    func picked(side: Bool) {
        guard side != isSide || (side && exchange?.isSide == true) else { return }
        isSide = side
        // A new side chat, each time it is asked for.
        if exchange?.isSending != true { exchange = nil }
        problem = nil
        refresh()
        prepare()
    }

    func stop() {
        guard let place = exchange?.place, let chat = chats.chat(place) else { return }
        Task {
            _ = await KeptComposerChat(chat, appState: appState).cancelCurrent(stopsWorkstream: false)
            refresh()
        }
    }

    func openChat() {
        guard let dashboard = appState.activeDashboardID else { return }
        openInApp(exchange?.place ?? .init(dashboard: dashboard, bot: shownBot.bot))
    }

    // MARK: Files

    func attach(_ added: [QuietKitFile]) {
        let key = key(shownBot.bot)
        let limit = defaults.object(forKey: AttachmentSizeLimit.preferenceKey) as? Int ?? AttachmentSizeLimit.defaultMegabytes
        isReading += 1
        Task {
            var failures: [String] = []
            for file in added {
                let result = await Task.detached(priority: .userInitiated) { () -> (AttachmentStaging.StagedImport, Data?) in
                    let url = URL(fileURLWithPath: file.path)
                    defer { if file.isCopy { try? FileManager.default.removeItem(at: url) } }
                    let staged = AttachmentStaging.stageCopy(of: url, name: file.name, type: UTType(filenameExtension: url.pathExtension),
                                                             limitMegabytes: limit)
                    guard case .staged(let attachment) = staged, attachment.kind == .image else { return (staged, nil) }
                    let small = URL(string: attachment.uri).flatMap { UIImage(contentsOfFile: $0.isFileURL ? $0.path : attachment.uri) }
                    return (staged, small?.preparingThumbnail(of: CGSize(width: 48, height: 48))?.pngData())
                }.value
                switch result.0 {
                case .staged(let attachment):
                    files[key, default: []].append(attachment)
                    pictures[attachment.id] = result.1
                case .tooLarge(let name): failures.append(AttachmentSizeLimit.tooLargeMessage(names: [name], megabytes: limit))
                case .failed(let name): failures.append(String(localized: "Couldn't attach \(name)."))
                }
            }
            isReading -= 1
            problem = failures.isEmpty ? nil : failures.joined(separator: "\n")
            push()
        }
    }

    func noPicture() {
        problem = String(localized: "Couldn't take the screenshot.")
        push()
    }

    func detach(_ id: String) {
        files[key(shownBot.bot)]?.removeAll { $0.id == id }
        pictures[id] = nil
        push()
    }

    // MARK: Sending

    /// `bot`: whom the panel named as Return was pressed.
    @discardableResult
    func send(_ text: String, to bot: String) -> Task<Void, Never>? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = shownBot.bot
        let key = key(shown)
        let attachments = files[key] ?? []
        guard let dashboard = appState.activeDashboardID, !appState.isSignedOutForBackgroundRun else {
            return refuse(String(localized: "Open Conduit to sign in first. Your message is still here."))
        }
        // The list of bots changed under the panel: nothing goes until it
        // says whom it is with.
        guard AppState.profilesMatch(bot, shown) else { return refuse(nil) }
        guard !words.isEmpty || !attachments.isEmpty else { return nil }
        guard exchange?.isSending != true, isReading == 0 else {
            return refuse(isReading > 0 ? String(localized: "Still reading the file. Try again in a moment.")
                          : String(localized: "Your last message is still on its way."))
        }
        let place = destination(shown, dashboard)
        let label = words.isEmpty ? attachments.map(\.name).joined(separator: ", ") : words
        let now = Exchange(bot: shown, dashboard: dashboard, place: place, isSide: isSide, question: words, label: label)
        exchange = now
        problem = nil
        drafts.keep("", for: key)
        drafts.store(in: defaults)
        files[key] = nil
        revision += 1
        refresh()
        let isOver = QuietSendsUnderWay.begin()
        return Task {
            defer { isOver() }
            do {
                try await deliver(words, attachments, for: now, place: place)
                if exchange?.id == now.id { exchange?.isSending = false }
                attachments.forEach { pictures[$0.id] = nil }
            } catch {
                // Back to the bot it was written for, whoever shows now.
                drafts.giveBack(words, to: key)
                drafts.store(in: defaults)
                if !attachments.isEmpty { files[key, default: []].insert(contentsOf: attachments, at: 0) }
                if exchange?.id == now.id { exchange = nil }
                let isShown = AppState.profilesMatch(shownBot.bot, now.bot)
                let why = (error as? Refusal)?.words ?? Self.words(for: error)
                problem = isShown ? why : String(localized: "Your message to \(appState.quietPanelName(now.bot)) didn't go. It's waiting there.")
                revision += 1
            }
            refresh()
            restIfDone()
        }
    }

    private struct Refusal: Error { let words: String }

    private func refuse(_ why: String?) -> Task<Void, Never>? {
        problem = why
        push()
        return nil
    }

    private func deliver(_ words: String, _ attachments: [Attachment], for now: Exchange, place: QuietPanelChats.Place?) async throws {
        let place = if let place { place } else { try await chats.makeSideChat(with: now.bot, on: now.dashboard) }
        if exchange?.id == now.id { exchange?.place = place }
        chats.hold(place, by: .quick)
        if !isOpen { chats.leave(by: .quick) }
        let chat = try await chats.open(place)
        let composer = KeptComposerChat(chat, appState: appState)
        guard await composer.submitComposer(text: words, attachments: attachments, context: nil, onBusy: nil, busyMode: nil,
                                            runsSlashCommands: true) else {
            throw Refusal(words: chat.state.composerNotice ?? Self.words(for: QuietPanelChats.Problem.offline))
        }
        if attachments.isEmpty, AppState.parseSlashCommand(words) != nil { chats.askAgain(place) }
    }

    static func words(for error: any Error) -> String {
        switch error as? QuietPanelChats.Problem {
        case .signedOut: String(localized: "Open Conduit to sign in first. Your message is still here.")
        case .unavailable: String(localized: "Couldn't find that chat. Your message is still here.")
        case .offline, nil: String(localized: "Couldn't reach Hermes. Your message is still here.")
        }
    }

    // MARK: The chat behind it

    /// Opens the chat while the words are typed, so Return finds it there.
    private func prepare() {
        guard let dashboard = appState.activeDashboardID, !appState.isSignedOutForBackgroundRun else { return }
        let bot = shownBot.bot
        guard let place = destination(bot, dashboard) else { return }
        chats.hold(place, by: .quick)
        Task {
            do { _ = try await chats.open(place) } catch QuietPanelChats.Problem.unavailable {
                guard isOpen, AppState.profilesMatch(bot, shownBot.bot), !AppState.profilesMatch(bot, appState.quietPanelMainBot),
                      exchange == nil else { return }
                // Words written for it stay there: the panel doesn't leave them.
                if drafts.text(key(bot)).isEmpty, files[key(bot)]?.isEmpty != false {
                    pick.noteFailed(bot)
                    revision += 1
                    prepare()
                } else {
                    problem = String(localized: "Couldn't open \(appState.quietPanelName(bot))'s chat. Your message is still here.")
                }
                push()
            } catch {
                // Said once something is sent: it may be back by then.
            }
        }
    }

    private func watch() {
        guard seen.isEmpty else { return }
        appState.objectWillChange.throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.refresh() }.store(in: &seen)
        chats.objectWillChange.merge(with: QuietChatWaits.shared.objectWillChange).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &seen)
    }

    /// Nothing is watched, and no connection kept, for a closed panel whose
    /// answer is in.
    private func restIfDone() {
        guard !isOpen, exchange?.isSending != true, exchange?.answer.isWorking != true else { return }
        seen = []
        answering = nil
        answeringState = nil
        chats.keepLine(false, for: Self.line)
    }

    private func refresh() {
        read()
        push()
        restIfDone()
    }

    private func read() {
        guard let now = exchange, let place = now.place else { return }
        guard let chat = chats.chat(place) else { return follow(place, if: now.answer.isWorking) }
        if answeringState !== chat.state {
            answeringState = chat.state
            answering = appState.besideChatLive.notice(for: chat).objectWillChange
                .throttle(for: .milliseconds(60), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] _ in
                    // A closed panel needs the end alone.
                    guard let self, self.isOpen || self.answeringState?.turnState.isRunning != true else { return }
                    self.refresh()
                }
        }
        guard !now.isSending else { return }
        let state = chat.state
        exchange?.answer = .read(rows: state.messages, question: now.question, streaming: state.streamingBuffer, isRunning: chat.isRunning)
        if !chats.isLive(place) { follow(place, if: exchange?.answer.isWorking == true) }
    }

    /// The main window took the chat over, or the connection was another.
    private func follow(_ place: QuietPanelChats.Place, if needed: Bool) {
        guard needed || isOpen, reopening == nil, appState.isConnected, Date().timeIntervalSince(reopenedAt) > 2 else { return }
        reopenedAt = Date()
        reopening = Task {
            chats.hold(place, by: .quick)
            if !isOpen { chats.leave(by: .quick) }
            _ = try? await chats.open(place)
            reopening = nil
            refresh()
        }
    }

    // MARK: What it shows

    func push() { show(state()) }

    func state() -> QuietKitQuick {
        let app = appState
        let shown = shownBot
        let name = app.quietPanelName(shown.bot)
        let key = key(shown.bot)
        var state = QuietKitQuick()
        state.bots = app.quietKitBots
        state.bot = shown.bot
        state.isSide = isSide
        state.isSideMade = isSide && exchange?.isSide == true
        state.placeholder = isSide
            ? (exchange?.isSide == true ? String(localized: "Reply to \(name) in the side chat") : String(localized: "New chat with \(name)"))
            : String(localized: "Message \(name)")
        state.draft = drafts.text(key)
        state.draftRevision = revision
        state.files = (files[key] ?? []).map { .init(id: $0.id, name: $0.name, picture: pictures[$0.id]) }
        // Nothing of a chat while the app asks who is there.
        if let now = exchange, AppState.profilesMatch(now.bot, shown.bot), !app.showLogin {
            state.question = now.label
            state.answer = now.answer.text
            state.isWorking = now.isSending || now.answer.isWorking
            state.waiting = now.place.flatMap(waiting)
            if !state.isWorking, state.waiting == nil {
                if now.answer.hasMore { state.note = String(localized: "The rest is in Conduit.") }
                if now.answer.failed, now.answer.text.isEmpty { state.note = String(localized: "The reply didn't come through.") }
            } else if state.isWorking, !app.isConnected {
                state.note = String(localized: "Connecting…")
            }
        }
        state.problem = problem ?? shown.notice.map { Self.words(for: $0, main: name) }
        if state.problem == nil, app.isSignedOutForBackgroundRun { state.problem = String(localized: "Open Conduit to sign in first.") }
        state.textScale = ChatTypography.stored(in: defaults).scale * UIFontMetrics(forTextStyle: .body).scaledValue(for: 100) / 100
        state.look = app.quietPanelLook
        state.words = .init(
            send: AppLocalization.string("Send"), stop: AppLocalization.string("Stop"), open: String(localized: "Open in Conduit"),
            attachmentRemove: AppLocalization.string("Remove"), attach: String(localized: "Attach files"),
            screenshot: String(localized: "Attach a screenshot"), chooseBot: String(localized: "Change bot"),
            chooseChat: String(localized: "Choose where it goes"), mainChat: String(localized: "Main chat"),
            newChat: String(localized: "New chat"), sideChat: String(localized: "Side chat"), you: AppLocalization.string("You"),
            working: AppLocalization.string("Working…"), unread: String(localized: "Unread")
        )
        return state
    }

    static func words(for notice: QuietPanelBot.Notice, main: String) -> String {
        switch notice {
        case .removed(let name): String(localized: "\(name) is no longer there. This is \(main).")
        case .unreachable(let name): String(localized: "Couldn't open \(name)'s chat. This is \(main).")
        }
    }

    private func waiting(_ place: QuietPanelChats.Place) -> String? {
        guard let chat = chats.chat(place) else { return nil }
        return appState.quietPanelWait(chat, name: appState.quietPanelName(place.bot))
    }
}

extension AppState {
    var quietKitBots: [QuietKitBot] {
        quietPanelBots.map { .init(id: $0.name, name: $0.displayLabel, isUnread: isBotChatUnread($0)) }
    }

    /// `light`, `dark`, or nil for the system's.
    var quietPanelLook: String? {
        switch themePreference.colorScheme {
        case .dark: "dark"
        case .light: "light"
        default: nil
        }
    }

    /// What a chat waits on the person for, in a line.
    func quietPanelWait(_ chat: BackgroundChat, name: String) -> String? {
        let ids = chat.sessionIDs.union(keptChatSendTarget(chat).map { [$0] } ?? [])
        if let wait = QuietChatWaits.shared.wait(in: ids) {
            switch wait {
            case .approval(let what) where !what.isEmpty: return String(localized: "\(name) needs your OK: \(what)")
            case .approval: return String(localized: "\(name) needs your OK.")
            case .question(let question) where !question.isEmpty: return String(localized: "\(name) asks: \(question)")
            case .question: return String(localized: "\(name) has a question.")
            case .entry: return String(localized: "\(name) needs something typed in the chat.")
            }
        }
        guard chat.isRunning, let item = needsYou.items.first(where: { $0.roomID == nil && $0.asked == nil && !ids.isDisjoint(with: $0.sessionIDs) })
        else { return nil }
        return item.summary.isEmpty ? String(localized: "\(name) is waiting for you.") : String(localized: "\(name) is waiting for you: \(item.summary)")
    }
}
#endif
