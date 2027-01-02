import XCTest
@testable import Conduit

/// Hermes, as far as the Mac's panels go: two of them, each with its bots,
/// their main chats, and what is stored there. It answers through AppState's
/// own test seams, so the panels' real code runs over upstream's.
@MainActor
final class QuietPanelHost {
    struct Sent: Equatable {
        var site = "home"
        /// The id the message went to, which is not the stored one.
        var chat: String
        var words: String
        var how = "prompt"
    }

    enum Fate {
        case accepted, queued
        /// Turned away for certain.
        case refused
        /// No answer came. `arrives`: Hermes has the message all the same.
        case lost(arrives: Bool)
    }

    static let home = UUID(), away = UUID()

    private(set) var sent: [Sent] = []
    private(set) var sideChats: [String] = []
    private(set) var madeMain: [String] = []
    private(set) var ranCommands: [String] = []
    /// What was answered here, as it reached Hermes.
    struct Answer: Equatable {
        var site = "home"
        var chat: String
        var request: String
        var answer: String
        var bot: String
    }
    private(set) var answers: [Answer] = []
    /// What becomes of the next answers.
    enum AnswerFate { case taken, tooLate, failed, answeredElsewhere, turnOver }
    var answerFate = AnswerFate.taken
    /// An answer waits on its way until `release()`.
    var holdsAnswers = false
    var fate = Fate.accepted
    /// Bots by site: id, name, and its main chat's stored id, nil for none yet.
    var bots: [String: [(id: String, name: String, chat: String?)]] = [
        "home": [("default", "Juniper", "main-chat"), ("research", "Atlas", "atlas-chat"), ("money", "Penny", "penny-chat")],
        "away": [("default", "Juniper", "away-main"), ("research", "Atlas", "away-atlas")],
    ]
    /// Each chat's rows as Hermes stores them, numbered.
    var stored: [String: [ChatMessage]] = [:]
    /// Chats with a turn running as they are read.
    var running: Set<String> = []
    /// What a chat waits on as it is read, in Hermes' words.
    var waitsOn: [String: [String: AnyCodable]] = [:]
    /// When the bots' main chats last had something new, by Hermes' clock.
    var lastActive = 1_000.0
    /// What a command answers.
    var commands: [String: AnyCodable] = [:]
    /// Opening this chat waits until `release()`.
    var heldChat: String?
    private(set) var held: [CheckedContinuation<Void, Never>] = []
    private var line = 1
    private var lastRow = 100
    private(set) var app: AppState!

    init() {
        for site in bots.values {
            for bot in site { if let chat = bot.chat { stored[chat] = [row(.assistant, "Here, \(chat)")] } }
        }
    }

    // MARK: What is stored

    func row(_ role: MessageRole, _ text: String) -> ChatMessage {
        lastRow += 1
        return ChatMessage(id: "row-\(lastRow)", role: role, content: text, timestamp: "0", rowId: lastRow)
    }

    func store(_ chat: String, _ role: MessageRole, _ text: String) { stored[chat, default: []].append(row(role, text)) }

    /// The id a chat has on the connection there is now.
    func live(_ stored: String) -> String { line == 1 ? "run-\(stored)" : "run\(line)-\(stored)" }
    private func storedID(_ live: String) -> String { live.drop { $0 != "-" }.dropFirst().description }

    func release() {
        heldChat = nil
        holdsAnswers = false
        held.forEach { $0.resume() }
        held = []
    }

    private func take(_ answer: Answer) async throws {
        answers.append(answer)
        if holdsAnswers { await withCheckedContinuation { held.append($0) } }
        if answerFate == .failed { throw HermesError.notConnected }
        if answerFate == .turnOver { throw RpcError(code: 4001, message: "session not found") }
    }

    // MARK: The app over it

    private func site(_ client: HermesClient) -> String { client.connection.baseUrl.contains("away") ? "away" : "home" }

    private func deliver(_ client: HermesClient, _ chat: String, _ words: String, _ how: String) throws {
        if case .refused = fate { throw HermesError.notConnected }
        if case .lost(let arrives) = fate {
            if arrives { store(storedID(chat), .user, words) }
            sent.append(.init(site: site(client), chat: chat, words: words, how: how))
            throw HermesError.connectionClosed
        }
        store(storedID(chat), .user, words)
        sent.append(.init(site: site(client), chat: chat, words: words, how: how))
    }

    func makeApp(_ defaults: UserDefaults) -> AppState {
        defaults.set("default", forKey: "conduit.activeProfile")
        var operations = ChatResumeLifecycleOperations(
            loadCatalog: { _, _ in [] },
            openSessionWithProfile: { [unowned self] _, id, _, _ in
                if id == heldChat { await withCheckedContinuation { self.held.append($0) } }
                return SessionResumeResult(sessionId: live(id), storedSessionId: id, messages: stored[id] ?? [],
                                           snapshot: SessionRuntimeSnapshot(
                                               object: (waitsOn[id] ?? [:]).merging(["running": .bool(running.contains(id))]) { $1 }
                                           ))
            },
            refreshContext: { _, _ in },
            verifyTransportHealth: { _ in },
            probeActiveSessions: { _ in [] }
        )
        operations.botRoster = { [unowned self] client in
            let rows = (bots[site(client)] ?? []).map { bot -> AnyCodable in
                var row: [String: AnyCodable] = ["name": .string(bot.id), "display_name": .string(bot.name), "is_default": .bool(bot.id == "default")]
                if let chat = bot.chat { row["canonical_session"] = .object(["id": .string(chat), "last_active": .number(lastActive)]) }
                return .object(row)
            }
            guard let roster = BotRosterDecoder.decode(.object(["profiles": .array(rows)])) else { throw CancellationError() }
            return roster
        }
        operations.mintTicket = { _ in "sample" }
        operations.connectClient = { _ in }
        operations.findBotChat = { [unowned self] client, name in
            bots[site(client)]?.first { AppState.profilesMatch($0.id, name) }?.chat
                .map { [BotChatLookupRow(id: $0, title: BotMode.canonicalChatTitle)] } ?? []
        }
        operations.createBotChat = { [unowned self] _, name in
            madeMain.append(name)
            return (live("first-\(name)"), "first-\(name)")
        }
        operations.titleBotChat = { [unowned self] client, _, _, name in
            let site = site(client)
            guard let index = bots[site]?.firstIndex(where: { $0.id == name }) else { throw HermesError.invalidResponse }
            bots[site]?[index].chat = "first-\(name)"
        }
        operations.createSession = { [unowned self] _, _ in
            sideChats.append("side-\(sideChats.count + 1)")
            return (live(sideChats.last!), sideChats.last!, nil)
        }
        operations.sendPrompt = { [unowned self] client, chat, words in
            try deliver(client, chat, words, "prompt")
            if case .queued = fate { return .queued }
            return .accepted
        }
        operations.sendQueuedPrompt = { [unowned self] client, chat, words in
            try deliver(client, chat, words, "queue")
            return .queued
        }
        operations.steer = { [unowned self] client, chat, words in try deliver(client, chat, words, "steer") }
        operations.executeSlash = { [unowned self] _, _, command in
            ranCommands.append(command)
            return commands[command] ?? .object([:])
        }
        operations.stopProcesses = { _, _ in 0 }
        operations.respondToApproval = { [unowned self] client, chat, request, choice, bot in
            try await take(Answer(site: site(client), chat: chat, request: request ?? "", answer: choice, bot: bot ?? ""))
            return answerFate == .taken
        }
        operations.respondToClarification = { [unowned self] client, request, answer, _, chat, bot in
            try await take(Answer(site: site(client), chat: chat ?? "", request: request, answer: answer, bot: bot ?? ""))
            return switch answerFate {
            case .answeredElsewhere: .answeredElsewhere
            case .taken: .accepted(remaining: nil)
            default: .expired
            }
        }
        let app = AppState(
            defaults: defaults, loadSavedConnection: false,
            dashboardRegistry: SavedDashboardRegistry(activeDashboardID: Self.home, dashboards: [
                SavedDashboard(id: Self.home, label: "Home", normalizedURL: "https://quiet-home.invalid"),
                SavedDashboard(id: Self.away, label: "Away", normalizedURL: "https://quiet-away.invalid"),
            ]),
            clearSessionPresentationCache: {}, sessionCatalogLoader: { _ in [] },
            chatResumeLifecycleOperations: operations, sessionPresentationCache: SessionPresentationCache(defaults: defaults)
        )
        self.app = app
        signedIn(on: "home")
        return app
    }

    /// As a sign-in ends, with nothing sent anywhere.
    private func signedIn(on site: String) {
        let connection = HermesConnection(baseUrl: "https://quiet-\(site).invalid", ticket: "sample")
        app.connection = connection
        app.client = HermesClient(connection: connection, profile: "default")
        app.profiles = ["default"]
        app.showLogin = false
        app.isSceneActive = true
        app.isConnected = true
    }

    /// The app goes to the other Hermes.
    func switchSite(to site: String) async {
        await app.switchDashboard(to: site == "away" ? Self.away : Self.home)
        signedIn(on: site)
        await app.refreshBotRoster()
    }

    func signOutAndIn() async {
        app.disconnect()
        signedIn(on: "home")
        await app.refreshBotRoster()
    }

    func drop() { app.isConnected = false }

    /// Connected again. A chat has another id now, unless Hermes still had
    /// it open.
    func reconnect(stillOpen: Bool = false) {
        if !stillOpen { line += 1 }
        app.isConnected = true
    }

    // MARK: A turn in a chat

    private func tell(_ event: StreamEvent) { app.handleStreamEvent(event) }

    func begin(_ chat: String) {
        running.insert(chat)
        tell(.messageStart(sessionId: live(chat)))
    }

    /// Hermes' own copy of a message, numbered as it is stored.
    func echo(_ chat: String, _ words: String) {
        let number = stored[chat]?.last { $0.role == .user && $0.content == words }?.rowId
        tell(.userMessage(sessionId: live(chat), rowId: number, text: words, origin: nil))
    }

    func stream(_ chat: String, _ words: String) { tell(.messageDelta(sessionId: live(chat), text: words)) }

    func end(_ chat: String, _ words: String) {
        running.remove(chat)
        store(chat, .assistant, words)
        tell(.messageComplete(sessionId: live(chat), messageId: nil, content: words, reasoning: nil))
        tell(.sessionBusy(sessionId: live(chat), busy: false))
    }

    func asksForOK(_ chat: String, _ what: String, request: String = "quiet-panels-test") {
        tell(.approval(sessionId: live(chat), activity: ApprovalActivity(
            sessionId: live(chat), requestId: request, command: "rm x", description: what, choices: ["once"],
            allowPermanent: false, smartDenied: false, status: .pending
        )))
    }

    func question(_ words: String, request: String = "srq-question", choices: [String] = ["Yes", "No"]) -> ClarifyActivity {
        ClarifyActivity(requestId: request, questions: [
            ClarifyQuestion(id: "q-1", question: words, choices: choices.map { .init(label: $0, value: $0) }, multiSelect: false)
        ])
    }

    func asks(_ chat: String, _ question: ClarifyActivity) { tell(.clarify(sessionId: live(chat), activity: question)) }

    /// Answered on another device.
    func takesBack(_ chat: String, request: String) {
        tell(.approvalWithdrawn(sessionId: live(chat), requestId: request, reason: "resolved"))
        tell(.clarifyExpire(sessionId: live(chat), requestId: request, reason: "resolved"))
    }
}

/// Quick Chat's panel as AppKit draws it, without AppKit: what its field and
/// its answer show, by the rule the real one uses (`QuietQuickWords`), and
/// what it tells, always with whose words it holds. QuietMacKitTests holds
/// the real one to the same.
@MainActor
final class QuietStandInPanel {
    let quick: QuietQuickChat
    private(set) var field = ""
    private(set) var shown = QuietKitQuick()
    private var words = QuietQuickWords()

    init(_ quick: QuietQuickChat) {
        self.quick = quick
        quick.show = { [weak self] next in
            guard let self else { return }
            self.shown = next
            if let text = self.words.take(next) { self.field = text }
        }
        quick.push()
    }

    var owner: QuietKitOwner { words.owner }

    func type(_ text: String) {
        field = text
        quick.did(.draft(text), of: owner)
    }

    /// Return, and until the message has gone or come back.
    func pressReturn() async { await quick.did(.send(field), of: owner)?.value }

    func send(_ text: String) async {
        type(text)
        await pressReturn()
    }

    func act(_ act: QuietKitQuickAct) { quick.did(act, of: owner) }
}
