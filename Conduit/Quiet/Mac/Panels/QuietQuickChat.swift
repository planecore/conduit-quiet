#if targetEnvironment(macCatalyst) || DEBUG
import Combine
import UIKit
import UniformTypeIdentifiers

/// Quick Chat: what its panel shows and where its messages go. The panel
/// itself is AppKit's (`QuietMacKit`) and holds nothing of its own but the
/// field's words while they are typed.
///
/// One rule keeps words with the one they are for: all there is here has a
/// `QuietKitOwner`. The panel is always with one, says which with everything
/// it is asked to do, and shows that one's things alone. What is done for
/// another (the bot went, the app changed to another Hermes, someone signed
/// out) changes nothing there and sends nothing.
@MainActor
final class QuietQuickChat {
    static let shared = QuietQuickChat()

    /// The question asked last here, and its answer.
    private struct Exchange {
        enum Stage: Equatable {
            case sending, asked
            /// Its answer never came: it may be in the chat all the same.
            case lost
        }

        let id = UUID()
        let owner: QuietKitOwner
        /// The bot's, kept for when its list is gone.
        let name: String
        /// Nil until its side chat is made.
        var place: QuietPanelChats.Place?
        let isSide: Bool
        let label: String
        let draft: ComposerDraft
        var stage = Stage.sending
        var ask: QuietQuickAsk?
        var lost: QuietLostSend?
        /// What a command printed, over the answer.
        var notes = ""
        var answer = QuietQuickAnswer(isWorking: true)
        var isSeen = false
    }

    private struct Word {
        let owner: QuietKitOwner
        let text: String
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
    /// The side chat made here last, for what follows in it.
    private var side: QuietPanelChats.Place?
    /// Typed since the drafts were last written.
    private var typing: Word?
    private var saving: Task<Void, Never>?
    private var pictures: [QuietKitOwner: [String: Data]] = [:]
    private var reading: [QuietKitOwner: Int] = [:]
    private var exchange: Exchange?
    private var problem: Word?
    /// Whom the panel was with when last looked at.
    private var shownOwner: QuietKitOwner?
    private var revision = 0

    private var seen: [AnyCancellable] = []
    private var answering: AnyCancellable?
    private var turns: AnyCancellable?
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
    }

    // MARK: Whose

    private var shownBot: QuietPanelBot { pick.shown(in: appState) }
    private var owner: QuietKitOwner { appState.quietPanelOwner(shownBot.bot) }

    /// The question the panel shows: the one asked of the bot it is with.
    private var shownExchange: Exchange? { exchange.flatMap { $0.owner == owner ? $0 : nil } }

    /// Where a message sent now goes; nil for a side chat not made yet.
    private func destination(_ owner: QuietKitOwner) -> QuietPanelChats.Place? {
        guard isSide else { return .init(owner) }
        // Follow-ups stay in the side chat the first message made.
        return side.flatMap { $0.owner == owner ? $0 : nil }
    }

    /// Someone signed out: nothing of theirs stays here.
    private func letGo() {
        let app = appState
        if let now = exchange, !app.isSignedInStill(now.owner) { exchange = nil }
        if let place = side, !app.isSignedInStill(place.owner) {
            side = nil
            isSide = false
        }
        if let now = typing, !app.isSignedInStill(now.owner) { typing = nil }
        if let now = problem, !app.isSignedInStill(now.owner) { problem = nil }
        pictures = pictures.filter { app.isSignedInStill($0.key) }
        reading = reading.filter { app.isSignedInStill($0.key) }
    }

    // MARK: Unsent words and files

    private func draft(of owner: QuietKitOwner) -> ComposerDraft {
        guard appState.isSignedInStill(owner) else { return .empty }
        var draft = appState.composerDraftStore.peek(QuietPanelDraft.quick.key(owner))
        if let typing, typing.owner == owner { draft.text = typing.text }
        return draft
    }

    private func edit(_ owner: QuietKitOwner, _ change: (inout ComposerDraft) -> Void) {
        guard appState.isSignedInStill(owner) else { return }
        var draft = draft(of: owner)
        let before = draft
        change(&draft)
        if typing?.owner == owner { typing = nil } else if draft == before { return }
        appState.composerDraftStore.save(draft, for: QuietPanelDraft.quick.key(owner))
    }

    private func keep(_ text: String, of owner: QuietKitOwner) {
        if let typing, typing.owner != owner { writeDown() }
        typing = .init(owner: owner, text: text)
        saving?.cancel()
        saving = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            self?.writeDown()
        }
    }

    private func writeDown() {
        saving?.cancel()
        guard let typing else { return }
        edit(typing.owner) { $0.text = typing.text }
        self.typing = nil
    }

    /// Back over what was typed there since.
    private func giveBack(_ draft: ComposerDraft, to owner: QuietKitOwner) {
        edit(owner) { $0 = $0.restoring(draft) }
        revision += 1
    }

    // MARK: What the panel tells

    func opened(at now: Date = Date()) {
        isOpen = true
        if let closedAt, now.timeIntervalSince(closedAt) > Self.kept, exchange?.stage != .sending {
            exchange = nil
            side = nil
            isSide = false
        }
        problem = nil
        pick.panelOpened()
        shownOwner = owner
        chats.keepLine(true, for: Self.line)
        watch()
        refresh()
        prepare()
    }

    func closed(at now: Date = Date()) {
        isOpen = false
        closedAt = now
        writeDown()
        appState.composerDraftStore.flush()
        chats.leave(by: .quick)
        restIfDone()
    }

    /// `owner`: whom the panel was with as it was done.
    @discardableResult
    func did(_ act: QuietKitQuickAct, of owner: QuietKitOwner) -> Task<Void, Never>? {
        // What belongs to someone goes to them, shown or not.
        switch act {
        case .draft(let text): typed(text, of: owner)
        case .send(let text): return send(text, of: owner)
        case .reading(let count): read(count, of: owner)
        case .attach(let files): attach(files, to: owner)
        case .unreadable: say(String(localized: "A file couldn't be attached."), to: owner)
        case .detach(let id): detach(id, of: owner)
        // The rest is about what the panel shows, which was another's.
        case _ where owner != self.owner: push()
        case .noPicture: say(String(localized: "Couldn't take the screenshot."), to: owner)
        case .pickBot(let bot): picked(bot: bot)
        case .pickSide(let side): picked(side: side)
        case .stop: stop()
        case .open: openChat()
        }
        return nil
    }

    private func typed(_ text: String, of owner: QuietKitOwner) {
        guard appState.isSignedInStill(owner) else { return push() }
        keep(text, of: owner)
        guard owner == self.owner else { return push() }
        // What went wrong is over once they write on.
        if problem != nil {
            problem = nil
            push()
        }
    }

    func picked(bot: String) {
        guard !AppState.profilesMatch(bot, shownBot.bot) || shownBot.notice != nil else { return }
        pick.pick(bot, in: appState)
        shownOwner = owner
        problem = nil
        // Its answer goes on in its own chat.
        if exchange?.stage != .sending { exchange = nil }
        side = nil
        refresh()
        prepare()
    }

    func picked(side wanted: Bool) {
        guard wanted != isSide || (wanted && side != nil) else { return }
        isSide = wanted
        // A new side chat, each time it is asked for.
        side = nil
        if exchange?.stage != .sending { exchange = nil }
        problem = nil
        refresh()
        prepare()
    }

    private func stop() {
        guard let place = shownExchange?.place, let chat = chats.chat(place) else { return }
        Task {
            _ = await KeptComposerChat(chat, appState: appState).cancelCurrent(stopsWorkstream: false)
            refresh()
        }
    }

    private func openChat() {
        if let place = shownExchange?.place ?? .init(owner) { openInApp(place) }
    }

    private func say(_ words: String?, to owner: QuietKitOwner) {
        if words != nil || problem?.owner == owner { problem = words.map { .init(owner: owner, text: $0) } }
        push()
    }

    // MARK: Files

    private func read(_ count: Int, of owner: QuietKitOwner) { reading[owner] = max(0, reading[owner, default: 0] + count) }

    private func attach(_ added: [QuietKitFile], to owner: QuietKitOwner) {
        let limit = defaults.object(forKey: AttachmentSizeLimit.preferenceKey) as? Int ?? AttachmentSizeLimit.defaultMegabytes
        read(1, of: owner)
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
                    guard appState.isSignedInStill(owner) else { continue }
                    edit(owner) { $0.attachments.append(attachment) }
                    pictures[owner, default: [:]][attachment.id] = result.1
                case .tooLarge(let name): failures.append(AttachmentSizeLimit.tooLargeMessage(names: [name], megabytes: limit))
                case .failed(let name): failures.append(String(localized: "Couldn't attach \(name)."))
                }
            }
            read(-1, of: owner)
            say(failures.isEmpty ? nil : failures.joined(separator: "\n"), to: owner)
        }
    }

    private func detach(_ id: String, of owner: QuietKitOwner) {
        edit(owner) { $0.attachments.removeAll { $0.id == id } }
        pictures[owner]?[id] = nil
        push()
    }

    // MARK: Sending

    private func send(_ text: String, of owner: QuietKitOwner) -> Task<Void, Never>? {
        // The words are theirs, whatever becomes of the send.
        if appState.isSignedInStill(owner) { keep(text, of: owner) }
        letGo()
        // The panel is with another by now: nothing goes, and its field
        // turns to that one's words.
        guard owner == self.owner else {
            return refuse(String(localized: "Nothing was sent.") + " " + Self.words(movedFrom: owner, to: self.owner, in: appState))
        }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = ComposerDraft(text: words, attachments: draft(of: owner).attachments)
        guard owner.dashboard != nil, !appState.isSignedOutForBackgroundRun else {
            return refuse(Self.words(for: QuietPanelChats.Problem.signedOut))
        }
        guard !draft.isEmpty else { return nil }
        guard exchange?.stage != .sending else { return refuse(String(localized: "Your last message is still on its way.")) }
        guard reading[owner, default: 0] == 0 else { return refuse(String(localized: "Still reading the file. Try again in a moment.")) }
        let now = Exchange(owner: owner, name: appState.quietPanelName(owner.bot), place: destination(owner), isSide: isSide,
                           label: words.isEmpty ? draft.attachments.map(\.name).joined(separator: ", ") : words, draft: draft)
        exchange = now
        problem = nil
        edit(owner) { $0 = .empty }
        revision += 1
        refresh()
        let isOver = QuietSendsUnderWay.begin()
        return Task {
            defer { isOver() }
            do {
                try await deliver(now)
            } catch {
                let why = (error as? Refusal)?.words ?? Self.words(for: error)
                if exchange?.id == now.id { exchange = nil }
                // Back to the one it was written for, whoever shows now.
                if appState.isSignedInStill(now.owner) {
                    giveBack(now.draft, to: now.owner)
                    let shown = self.owner
                    problem = .init(owner: shown, text: shown == now.owner ? why
                                    : String(localized: "Your message to \(now.name) didn't go. It's waiting there."))
                }
            }
            refresh()
        }
    }

    /// The panel is with another than the words were written for, and nobody
    /// picked it.
    private static func words(movedFrom before: QuietKitOwner, to now: QuietKitOwner, in app: AppState) -> String {
        guard app.isSignedInStill(before) else { return String(localized: "You signed out meanwhile.") }
        guard before.dashboard == now.dashboard else { return String(localized: "Conduit is on another Hermes now. Your words wait on the other one.") }
        return String(localized: "This is \(app.quietPanelName(now.bot)) now. Your words wait with \(app.quietPanelName(before.bot)).")
    }

    private func noteMove() {
        let before = shownOwner, now = owner
        shownOwner = now
        guard isOpen, let before, before != now, appState.isSignedInStill(before), !draft(of: before).isEmpty, shownBot.notice == nil,
              problem?.owner != now else { return }
        problem = .init(owner: now, text: Self.words(movedFrom: before, to: now, in: appState))
    }

    private struct Refusal: Error { let words: String }

    private func refuse(_ why: String) -> Task<Void, Never>? {
        say(why, to: owner)
        return nil
    }

    private func update(_ now: Exchange, _ change: (inout Exchange) -> Void) {
        if exchange?.id == now.id { change(&exchange!) }
    }

    private func deliver(_ now: Exchange) async throws {
        let place: QuietPanelChats.Place
        if let known = now.place { place = known } else {
            place = try await chats.makeSideChat(of: now.owner)
            // Kept whatever becomes of the message: another try goes there,
            // and never makes a second one.
            if isSide, self.owner == now.owner { side = place }
        }
        update(now) { $0.place = place }
        chats.hold(place, by: .quick)
        if !isOpen { chats.leave(by: .quick) }
        // The bot may have moved to a new chat a moment ago, on the phone.
        let chat = try await chats.open(place, checkedWithin: 2, makes: true)
        let state = chat.state, words = now.draft.text, files = now.draft.attachments
        let command = files.isEmpty ? AppState.parseSlashCommand(words) : nil
        let before = QuietQuickAsk(command == nil ? words : QuietQuickAsk.message(in: words), hasFiles: !files.isEmpty,
                                   in: state.messages, waits: chat.isRunning && waits(files, command?.name, in: chat))
        update(now) { $0.ask = before }
        follow(state, for: now)
        let line = chats.epoch, queued = Set(state.authorityQueue.rows.map(\.admissionID)), prefill = state.composerPrefillToken
        _ = QuietLostSends.shared.take(chat)
        let went = await KeptComposerChat(chat, appState: appState).submitComposer(
            text: words, attachments: files, context: nil, onBusy: nil, busyMode: nil, runsSlashCommands: true
        )
        // Said here, and not again by the menu bar window's field.
        let notice = state.composerNotice
        if notice != nil { state.composerNotice = nil }
        guard went else {
            guard QuietLostSends.shared.take(chat), before.words != nil else {
                throw Refusal(words: notice ?? Self.words(for: QuietPanelChats.Problem.offline))
            }
            return update(now) {
                $0.stage = .lost
                $0.lost = .init(ask: $0.ask ?? before, draft: now.draft, line: line, chat: chat.sessionIDs)
            }
        }
        guard command != nil, before.words == nil else {
            if let notice { problem = .init(owner: now.owner, text: notice) }
            return update(now) { $0.stage = .asked }
        }
        // A command that sends no message of the person's own: what it
        // printed is the answer, or the turn it started.
        let notes = before.notes(in: state.messages)
        let sent = state.messages.last { $0.role == .user && before.isNew($0) }?.content
            ?? state.authorityQueue.rows.last { !queued.contains($0.admissionID) }?.text
        var back: String?
        if state.composerPrefillToken != prefill, state.composerPrefillDraftKey != nil {
            back = state.composerPrefillText
            KeptComposerChat(chat, appState: appState).consumeComposerPrefill(state.composerPrefillToken)
        }
        if let back, QuietLostSends.shared.take(chat) {
            // The command's own message may have gone, as any other may.
            return update(now) {
                $0.stage = .lost
                $0.lost = .init(ask: before.asking(back), draft: .init(text: back, attachments: []), line: line, chat: chat.sessionIDs)
            }
        }
        if let notice, notes.isEmpty, sent == nil, back == nil {
            // One the chat's own window alone can do.
            throw Refusal(words: notice)
        }
        if let back { giveBack(.init(text: back, attachments: []), to: now.owner) }
        if let notice { problem = .init(owner: now.owner, text: notice) }
        update(now) {
            $0.stage = .asked
            $0.ask = before.asking(sent)
            $0.notes = notes.isEmpty && sent == nil ? String(localized: "Done.") : notes
            if sent == nil { $0.answer = .init() }
        }
    }

    /// Whether a message sent into a running reply goes after it, as the
    /// kept chat's own send decides it.
    private func waits(_ files: [Attachment], _ command: String?, in chat: BackgroundChat) -> Bool {
        switch command {
        case "queue", "q": return true
        case "steer", "s": return false
        default: break
        }
        let mode = appState.keptChatBusyInputMode(chat)
        if !files.isEmpty { return mode != .interrupt || !appState.keptChatFilesInterrupt(chat) }
        return mode == .queue
    }

    static func words(for error: any Error) -> String {
        switch error as? QuietPanelChats.Problem {
        case .signedOut: String(localized: "Open Conduit to sign in first. Your message is still here.")
        case .unavailable: String(localized: "Couldn't find that chat. Your message is still here.")
        case .noChat: String(localized: "Open this bot in Conduit once first. Your message is still here.")
        case .offline, nil: String(localized: "Couldn't reach Hermes. Your message is still here.")
        }
    }

    // MARK: The chat behind it

    /// Opens the chat while the words are typed, so Return finds it there.
    private func prepare() {
        let owner = owner
        guard !appState.isSignedOutForBackgroundRun, let place = destination(owner) else { return }
        chats.hold(place, by: .quick)
        Task {
            do { _ = try await chats.open(place) } catch QuietPanelChats.Problem.unavailable {
                guard isOpen, owner == self.owner, !AppState.profilesMatch(owner.bot, appState.quietPanelMainBot), exchange == nil else { return }
                // Words written for it stay there: the panel doesn't leave them.
                if draft(of: owner).isEmpty {
                    pick.noteFailed(owner.bot)
                    prepare()
                    push()
                } else {
                    say(String(localized: "Couldn't open \(appState.quietPanelName(owner.bot))'s chat. Your message is still here."), to: owner)
                }
            } catch {
                // Said once something is sent: it may be back by then, and a
                // bot with no chat yet gets one with its first message.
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

    /// Still to come, in a chat that can be read here.
    private var isPending: Bool {
        guard let now = exchange else { return false }
        if now.stage == .sending { return true }
        guard let place = now.place, chats.isHere(place), now.stage == .lost || now.answer.isWorking else { return false }
        // Nobody waits for ever for one that is never heard of.
        return isOpen || chats.chat(place)?.isRunning == true || Date().timeIntervalSince(closedAt ?? Date()) < Self.kept
    }

    /// Nothing is watched, and no connection kept, for a closed panel whose
    /// answer is in.
    private func restIfDone() {
        guard !isOpen, !isPending else { return }
        seen = []
        answering = nil
        turns = nil
        answeringState = nil
        chats.keepLine(false, for: Self.line)
    }

    private func refresh() {
        letGo()
        noteMove()
        read()
        push()
        restIfDone()
    }

    /// Hears the chat's words, and its turns as they begin and end.
    private func follow(_ state: ChatState, for now: Exchange) {
        guard answeringState !== state || turns == nil else { return }
        answeringState = state
        turns = state.turnStateValues.map(\.isRunning).removeDuplicates().sink { [weak self, weak state] isRunning in
            guard let self, let state else { return }
            self.update(now) { $0.ask?.turnChanged(isRunning: isRunning, rows: state.messages) }
        }
    }

    private func read() {
        guard let now = exchange, let place = now.place, chats.isHere(place) else { return }
        guard let chat = chats.chat(place) else { return reopen(place, if: isPending) }
        if answering == nil || answeringState !== chat.state {
            answering = appState.besideChatLive.notice(for: chat).objectWillChange
                .throttle(for: .milliseconds(60), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] _ in
                    // A closed panel needs the end alone.
                    guard let self, self.isOpen || self.answeringState?.turnState.isRunning != true else { return }
                    self.refresh()
                }
        }
        if now.stage != .sending { follow(chat.state, for: now) }
        if let lost = now.lost, now.stage == .lost {
            switch chats.verdict(on: lost, at: place) {
            case .unknown: break
            case .there: update(now) { $0.stage = .asked }
            case .absent:
                exchange = nil
                giveBack(lost.draft, to: now.owner)
                problem = .init(owner: now.owner, text: QuietLostSend.backWords)
                return
            }
        }
        if exchange?.stage == .asked, let ask = exchange?.ask, ask.words != nil {
            exchange?.answer = .read(rows: chat.state.messages, ask: ask, streaming: chat.state.streamingBuffer,
                                     isRunning: chat.isRunning, isQueued: chats.isQueued(chat))
        }
        if !chats.isLive(place) { reopen(place, if: isPending) }
        // Read here as it ends, so the app's list and the icon don't call it
        // news.
        if isOpen, let ended = shownExchange, ended.stage == .asked, !ended.answer.isWorking, !ended.isSeen {
            exchange?.isSeen = true
            chats.noteSeen(place)
        }
    }

    /// The main window took the chat over, or the connection was another.
    private func reopen(_ place: QuietPanelChats.Place, if needed: Bool) {
        guard needed || isOpen, reopening == nil, appState.isConnected else { return }
        // Not over and over, and not given up on either: nothing else may
        // happen that would ask again.
        let wait = 2 - Date().timeIntervalSince(reopenedAt)
        reopenedAt = Date()
        reopening = Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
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
        let shown = shownBot, owner = owner
        let name = app.quietPanelName(shown.bot)
        let draft = draft(of: owner)
        let isMade = isSide && side?.owner == owner
        var state = QuietKitQuick()
        state.bots = app.quietKitBots
        state.owner = owner
        state.isSide = isSide
        state.isSideMade = isMade
        state.placeholder = isSide
            ? (isMade ? String(localized: "Reply to \(name) in the side chat") : String(localized: "New chat with \(name)"))
            : String(localized: "Message \(name)")
        state.draft = draft.text
        state.draftRevision = revision
        state.files = draft.attachments.map { .init(id: $0.id, name: $0.name, picture: pictures[owner]?[$0.id]) }
        // Nothing of a chat while the app asks who is there.
        if let now = shownExchange, !app.showLogin { show(now, in: &state) }
        state.problem = problem.flatMap { $0.owner == owner ? $0.text : nil } ?? shown.notice.map { Self.words(for: $0, main: name) }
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

    private func show(_ now: Exchange, in state: inout QuietKitQuick) {
        state.question = now.label
        guard now.stage != .lost else {
            state.note = QuietLostSend.words
            return
        }
        state.answer = [now.notes, now.answer.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        state.isWorking = now.stage == .sending || now.answer.isWorking
        state.waiting = now.place.flatMap(waiting)
        if state.isWorking {
            if !appState.isConnected { state.note = String(localized: "Connecting…") }
        } else if state.waiting == nil {
            if now.answer.hasMore { state.note = String(localized: "The rest is in Conduit.") }
            if now.answer.failed, now.answer.text.isEmpty { state.note = String(localized: "The reply didn't come through.") }
            if now.answer.isMissing { state.note = String(localized: "It isn't in the chat any more. Check it in Conduit.") }
        }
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
        guard chat.isRunning else { return nil }
        if let (_, wait) = quietPanelAsk(chat) { return Self.quietWords(for: wait, name: name) }
        let ids = quietPanelIDs(chat)
        guard !QuietChatWaits.shared.wasJustSettled(in: ids) else { return nil }
        guard let item = needsYou.items.first(where: { $0.roomID == nil && $0.asked == nil && !ids.isDisjoint(with: $0.sessionIDs) })
        else { return nil }
        return item.summary.isEmpty ? String(localized: "\(name) is waiting for you.") : String(localized: "\(name) is waiting for you: \(item.summary)")
    }

    /// Never an approval's command: VoiceOver says these by itself.
    static func quietWords(for wait: QuietChatWaits.Wait, name: String) -> String {
        switch wait {
        case .approval(let asked):
            let what = ApprovalDisplayText.revealingHidden(HermesApprovalText.description(asked.description))
            return what.isEmpty ? String(localized: "\(name) needs your OK.") : String(localized: "\(name) needs your OK: \(what)")
        case .question(let asked):
            let question = asked.questions.first?.question ?? ""
            return question.isEmpty ? String(localized: "\(name) has a question.") : String(localized: "\(name) asks: \(question)")
        case .entry: return String(localized: "\(name) needs something typed in the chat.")
        case .connection: return String(localized: "\(name) is waiting for you.")
        }
    }
}
#endif
