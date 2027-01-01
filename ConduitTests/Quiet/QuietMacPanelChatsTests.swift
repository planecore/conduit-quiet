import XCTest
@testable import Conduit

/// Where the Mac's panels send, and that they leave the open chat alone.
/// Hermes is stood in for by AppState's own test seams.
@MainActor
final class QuietMacPanelChatsTests: XCTestCase {
    private struct Sent: Equatable {
        let chat: String
        let words: String
    }

    /// Hermes, as far as these chats go.
    private final class Host {
        var sent: [Sent] = []
        var made: [String?] = []
        var refuses = false
        /// Opening this chat waits until it is let go.
        var heldChat: String?
        var letGo: [CheckedContinuation<Void, Never>] = []
        var chats = ["default": "main-chat", "research": "atlas-chat", "money": "penny-chat"]
        /// In the list, with no chat to open.
        var chatless: Set<String> = []
        weak var app: AppState?
    }

    private let dashboard = UUID()
    private var host: Host!
    private var app: AppState!
    private var chats: QuietPanelChats!

    override func setUp() async throws {
        host = Host()
        app = makeApp(host)
        chats = QuietPanelChats(appState: { [app] in app! })
        await app.refreshBotRoster()
        XCTAssertEqual(app.quietPanelBots.map(\.name).sorted(), ["default", "money", "research"])
        // The main window, on a side chat of its own.
        app.activeSessionId = "open-chat"
        app.messages = [row("open-1", .user, "In the main window")]
    }

    override func tearDown() async throws {
        host.letGo.forEach { $0.resume() }
        app.disconnect()
        host = nil
        app = nil
        chats = nil
    }

    private func makeApp(_ host: Host) -> AppState {
        let defaults = makeScratchDefaults("QuietMacPanels")
        defaults.set("default", forKey: "conduit.activeProfile")
        var operations = ChatResumeLifecycleOperations(
            loadCatalog: { _, _ in [] },
            openSessionWithProfile: { [row] _, id, _, _ in
                if id == host.heldChat { await withCheckedContinuation { host.letGo.append($0) } }
                return SessionResumeResult(sessionId: "run-\(id)", storedSessionId: id, messages: [row("\(id)-1", .assistant, "Here, \(id)")],
                                           snapshot: SessionRuntimeSnapshot(object: ["running": .bool(false)]))
            },
            refreshContext: { _, _ in },
            verifyTransportHealth: { _ in },
            probeActiveSessions: { _ in [] }
        )
        operations.botRoster = { _ in
            func bot(_ id: String, _ name: String) -> AnyCodable {
                var bot: [String: AnyCodable] = ["name": .string(id), "display_name": .string(name), "is_default": .bool(id == "default")]
                if !host.chatless.contains(id) { bot["canonical_session"] = .object(["id": .string(host.chats[id] ?? "")]) }
                return .object(bot)
            }
            guard let roster = BotRosterDecoder.decode(.object(["profiles": .array(
                [("default", "Juniper"), ("research", "Atlas"), ("money", "Penny")].filter { host.chats[$0.0] != nil }.map(bot)
            )])) else { throw CancellationError() }
            return roster
        }
        operations.mintTicket = { _ in "sample" }
        operations.connectClient = { _ in }
        operations.findBotChat = { _, bot in
            guard let chat = host.chats[bot.lowercased()], !host.chatless.contains(bot.lowercased()) else { return [] }
            return [BotChatLookupRow(id: chat, title: BotMode.canonicalChatTitle)]
        }
        operations.createSession = { _, _ in
            host.made.append("made-\(host.made.count + 1)")
            let id = "made-\(host.made.count)"
            return (id, id, nil)
        }
        operations.sendPrompt = { _, chat, words in
            if host.refuses { throw URLError(.notConnectedToInternet) }
            host.sent.append(.init(chat: chat, words: words))
            return .accepted
        }
        let app = AppState(
            defaults: defaults, loadSavedConnection: false,
            dashboardRegistry: SavedDashboardRegistry(activeDashboardID: dashboard, dashboards: [
                SavedDashboard(id: dashboard, label: "Test", normalizedURL: "https://quiet-panels.invalid"),
            ]),
            clearSessionPresentationCache: {}, sessionCatalogLoader: { _ in [] },
            chatResumeLifecycleOperations: operations, sessionPresentationCache: SessionPresentationCache(defaults: defaults)
        )
        app.client = HermesClient(connection: HermesConnection(baseUrl: "https://quiet-panels.invalid", ticket: "sample"), profile: "default")
        app.profiles = ["default"]
        app.showLogin = false
        app.isSceneActive = true
        app.isConnected = true
        host.app = app
        return app
    }

    private func row(_ id: String, _ role: MessageRole, _ text: String) -> ChatMessage {
        ChatMessage(id: id, role: role, content: text, timestamp: "0")
    }

    private func makeQuick() -> (QuietQuickChat, UserDefaults) {
        let defaults = makeScratchDefaults("QuietQuick")
        let quick = QuietQuickChat(appState: { [app] in app! }, chats: chats, pick: QuietPanelBotPick(key: "quick", defaults: defaults),
                                   defaults: defaults)
        return (quick, defaults)
    }

    private func eventually(_ what: String, _ isSo: () -> Bool) async {
        for _ in 0..<300 {
            if isSo() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail(what)
    }

    private func assertMainWindowUntouched(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.activeSessionId, "open-chat", file: file, line: line)
        XCTAssertEqual(app.activeProfile, "default", file: file, line: line)
        XCTAssertEqual(app.messages.map(\.id), ["open-1"], file: file, line: line)
        XCTAssertFalse(app.turnState.isRunning, file: file, line: line)
    }

    // MARK: Quick Chat

    func testAMessageGoesToTheMainChatOfTheMainBot() async {
        let (quick, _) = makeQuick()
        quick.opened()
        XCTAssertEqual(quick.state().bot, "default")
        XCTAssertFalse(quick.state().isSide)
        await quick.send("Good morning", to: "default")?.value
        XCTAssertEqual(host.sent, [.init(chat: "run-main-chat", words: "Good morning")])
        XCTAssertEqual(quick.state().draft, "")
        assertMainWindowUntouched()
    }

    func testAnotherBotsMessageGoesToItsOwnChatAndTheMainWindowStays() async {
        let (quick, _) = makeQuick()
        quick.opened()
        quick.picked(bot: "research")
        XCTAssertEqual(quick.state().bot, "research")
        await quick.send("Look this up", to: "research")?.value
        XCTAssertEqual(host.sent, [.init(chat: "run-atlas-chat", words: "Look this up")])
        assertMainWindowUntouched()
    }

    func testUnsentWordsWaitWithTheBotTheyWereWrittenFor() {
        let (quick, _) = makeQuick()
        quick.opened()
        quick.typed("For Juniper")
        quick.picked(bot: "research")
        XCTAssertEqual(quick.state().draft, "")
        quick.typed("For Atlas")
        quick.picked(bot: "default")
        XCTAssertEqual(quick.state().draft, "For Juniper")
        quick.picked(bot: "research")
        XCTAssertEqual(quick.state().draft, "For Atlas")
        XCTAssertTrue(host.sent.isEmpty)
    }

    func testClosingKeepsTheWordsForAnotherLaunch() {
        let (quick, defaults) = makeQuick()
        quick.opened()
        quick.typed("Half a thou")
        quick.closed()
        let next = QuietQuickChat(appState: { [app] in app! }, chats: chats, pick: QuietPanelBotPick(key: "quick", defaults: defaults),
                                  defaults: defaults)
        XCTAssertEqual(next.state().draft, "Half a thou")
    }

    /// Return came with one bot's name on the panel, and it is with another
    /// by the time the message is heard.
    func testASendThatMeantAnotherBotGoesNowhere() async {
        let (quick, _) = makeQuick()
        quick.opened()
        quick.typed("For Juniper")
        quick.picked(bot: "research")
        XCTAssertNil(quick.send("For Juniper", to: "default"))
        XCTAssertTrue(host.sent.isEmpty)
        quick.picked(bot: "default")
        XCTAssertEqual(quick.state().draft, "For Juniper")
    }

    /// The bot is changed while a message is on its way to the one before.
    func testAMessageUnderWayKeepsItsBotThroughASwitch() async {
        host.heldChat = "atlas-chat"
        let (quick, _) = makeQuick()
        quick.opened()
        quick.picked(bot: "research")
        let sending = quick.send("For Atlas", to: "research")
        await eventually("Atlas' chat never opened") { !self.host.letGo.isEmpty }
        quick.picked(bot: "money")
        XCTAssertNil(quick.send("For Penny", to: "money"), "one at a time")
        host.letGo.forEach { $0.resume() }
        host.letGo = []
        await sending?.value
        XCTAssertEqual(host.sent, [.init(chat: "run-atlas-chat", words: "For Atlas")])
        XCTAssertNil(quick.state().question, "its answer isn't shown under Penny's name")
        await quick.send("For Penny", to: "money")?.value
        XCTAssertEqual(host.sent.last, .init(chat: "run-penny-chat", words: "For Penny"))
        assertMainWindowUntouched()
    }

    func testAMessageThatDidntGoIsBackInItsOwnField() async {
        let (quick, _) = makeQuick()
        quick.opened()
        host.refuses = true
        await quick.send("Keep me", to: "default")?.value
        XCTAssertEqual(quick.state().draft, "Keep me")
        XCTAssertNotNil(quick.state().problem)
        XCTAssertNil(quick.state().question)
    }

    func testANewChatIsMadeOnceAndItsFollowUpsStayThere() async {
        let (quick, _) = makeQuick()
        quick.opened()
        quick.picked(side: true)
        XCTAssertTrue(quick.state().isSide)
        XCTAssertTrue(host.made.isEmpty, "made by its first message, not by the pick")
        await quick.send("Something else", to: "default")?.value
        XCTAssertTrue(quick.state().isSideMade)
        if let chat = app.windowChat(QuietPanelChats.Place(dashboard: dashboard, bot: "default", session: "made-1").key) {
            app.act(on: chat) { app.setRunning(false) }
        }
        await quick.send("And this", to: "default")?.value
        XCTAssertEqual(host.made.count, 1)
        XCTAssertEqual(host.sent, [.init(chat: "made-1", words: "Something else"), .init(chat: "made-1", words: "And this")])
        quick.picked(side: true)
        XCTAssertFalse(quick.state().isSideMade, "asked for again, it is another")
        quick.picked(side: false)
        await quick.send("Back", to: "default")?.value
        XCTAssertEqual(host.sent.last?.chat, "run-main-chat")
        assertMainWindowUntouched()
    }

    func testAnOldExchangeDoesntHoldTheNextQuestion() async {
        let (quick, _) = makeQuick()
        quick.opened()
        quick.picked(side: true)
        await quick.send("Something else", to: "default")?.value
        let now = Date()
        quick.closed(at: now)
        quick.opened(at: now.addingTimeInterval(60))
        XCTAssertTrue(quick.state().isSide)
        quick.closed(at: now)
        quick.opened(at: now.addingTimeInterval(QuietQuickChat.kept + 1))
        XCTAssertFalse(quick.state().isSide, "the main chat again")
        XCTAssertNil(quick.state().question)
    }

    func testTheReplyStreamsIntoThePanelAndNotIntoTheOpenChat() async {
        let (quick, _) = makeQuick()
        quick.opened()
        await quick.send("Good morning", to: "default")?.value
        app.handleStreamEvent(.messageStart(sessionId: "run-main-chat"))
        app.handleStreamEvent(.messageDelta(sessionId: "run-main-chat", text: "Morning to you"))
        await eventually("no reply in the panel") { quick.push(); return quick.state().answer.contains("Morning to you") }
        XCTAssertTrue(quick.state().isWorking)
        app.handleStreamEvent(.messageComplete(sessionId: "run-main-chat", messageId: nil, content: "Morning to you too", reasoning: nil))
        app.handleStreamEvent(.sessionBusy(sessionId: "run-main-chat", busy: false))
        await eventually("the reply never ended") { !quick.state().isWorking }
        XCTAssertEqual(quick.state().answer, "Morning to you too")
        assertMainWindowUntouched()
    }

    func testAnApprovalIsSaidInThePanel() async {
        let (quick, _) = makeQuick()
        quick.opened()
        await quick.send("Clean up", to: "default")?.value
        app.handleStreamEvent(.messageStart(sessionId: "run-main-chat"))
        app.handleStreamEvent(.approval(sessionId: "run-main-chat", activity: ApprovalActivity(
            sessionId: "run-main-chat", requestId: "quiet-panels-test", command: "rm x", description: "Delete x", choices: ["once"],
            allowPermanent: false, smartDenied: false, status: .pending
        )))
        XCTAssertEqual(quick.state().waiting?.contains("Delete x"), true)
        assertMainWindowUntouched()
    }

    func testABotThatIsGoneIsSaidAndTheMainOneIsThere() async {
        let (quick, _) = makeQuick()
        quick.opened()
        quick.picked(bot: "research")
        host.chats["research"] = nil
        await app.refreshBotRoster()
        XCTAssertEqual(quick.state().bot, "default")
        XCTAssertEqual(quick.state().problem?.contains("Atlas"), true)
        XCTAssertNil(quick.send("Hello", to: "research"))
        XCTAssertTrue(host.sent.isEmpty)
    }

    // MARK: The menu bar's window

    private func makeMenu() -> QuietMenuChat {
        QuietMenuChat(appState: { [app] in app! }, chats: chats,
                      pick: QuietPanelBotPick(key: "menu", defaults: makeScratchDefaults("QuietMenu")))
    }

    func testTheMenuWindowShowsItsBotsChatBesideTheOpenOne() async throws {
        let menu = makeMenu()
        menu.opened()
        await eventually("the main chat never came") { menu.chat != nil }
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat")
        menu.picked("research")
        XCTAssertNil(menu.chat, "no field under Atlas' name until Atlas' chat is there")
        await eventually("Atlas' chat never came") { menu.chat != nil }
        let chat = try XCTUnwrap(menu.chat)
        XCTAssertEqual(chat.state.messages.last?.content, "Here, atlas-chat")
        let sent = await KeptComposerChat(chat, appState: app).submitComposer(
            text: "Hello", attachments: [], context: nil, onBusy: nil, busyMode: nil, runsSlashCommands: true
        )
        XCTAssertTrue(sent)
        XCTAssertEqual(host.sent, [.init(chat: "run-atlas-chat", words: "Hello")])
        assertMainWindowUntouched()
        menu.closed()
        XCTAssertEqual(menu.bot.bot, "research", "kept for the next time")
    }

    func testASwitchUnderWayHasNoFieldToSendFrom() async {
        host.heldChat = "atlas-chat"
        let menu = makeMenu()
        menu.opened()
        await eventually("the main chat never came") { menu.chat != nil }
        menu.picked("research")
        await eventually("Atlas' chat was never asked for") { !self.host.letGo.isEmpty }
        XCTAssertEqual(menu.place?.bot, "research")
        XCTAssertNil(menu.chat)
        menu.picked("default")
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat", "back at once, with its own chat")
        host.letGo.forEach { $0.resume() }
        host.letGo = []
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat", "the late one doesn't take its place")
    }

    func testABotThatGoesWhileItsChatOpensGivesWay() async {
        host.heldChat = "atlas-chat"
        let menu = makeMenu()
        menu.opened()
        await eventually("the main chat never came") { menu.chat != nil }
        menu.picked("research")
        await eventually("Atlas' chat was never asked for") { !self.host.letGo.isEmpty }
        host.chats["research"] = nil
        await app.refreshBotRoster()
        host.letGo.forEach { $0.resume() }
        host.letGo = []
        await eventually("it went on opening a bot that is gone") { !menu.isOpening && menu.chat != nil }
        XCTAssertEqual(menu.bot, .init(bot: "default", notice: .removed("Atlas")))
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat")
    }

    func testABotWhoseChatIsntThereGivesWay() async {
        let menu = makeMenu()
        menu.opened()
        await eventually("the main chat never came") { menu.chat != nil }
        host.chatless = ["research"]
        await app.refreshBotRoster()
        menu.picked("research")
        await eventually("it stayed on a bot that can't be reached") { menu.bot.bot == "default" }
        XCTAssertEqual(menu.bot.notice, .unreachable("Atlas"))
    }

    func testTheMainChatOnScreenIsSharedNotReadAgain() async {
        app.activeSessionId = "main-chat"
        app.messages = [row("m-1", .assistant, "On screen")]
        let menu = makeMenu()
        menu.opened()
        await eventually("the main chat never came") { menu.chat != nil }
        XCTAssertEqual(menu.chat?.state.messages.map(\.id), ["m-1"])
        app.handleStreamEvent(.messageStart(sessionId: "main-chat"))
        app.handleStreamEvent(.messageDelta(sessionId: "main-chat", text: "Both"))
        await eventually("the window got none of it") { menu.chat?.state.streamingBuffer.contains("Both") == true }
        XCTAssertEqual(app.activeSessionId, "main-chat")
        XCTAssertTrue(app.turnState.isRunning)
    }

    func testDroppedFilesGoToTheChatShown() async throws {
        let menu = makeMenu()
        menu.opened()
        await eventually("the main chat never came") { menu.chat != nil }
        menu.dropped([NSItemProvider(object: "x" as NSString)])
        let request = try XCTUnwrap(menu.chat?.state.composerDropRequest)
        XCTAssertNil(app.composerDropRequest, "not the main window's composer")
        XCTAssertTrue(KeptComposerChat(try XCTUnwrap(menu.chat), appState: app).consumeComposerDropRequest(request.id))
    }

    func testClosingAPanelEndsItsClaimOnTheConnection() async {
        let before = app.shortcutSendsRunning
        let menu = makeMenu()
        menu.opened()
        XCTAssertGreaterThan(app.shortcutSendsRunning, before)
        await eventually("the main chat never came") { menu.chat != nil }
        menu.closed()
        await eventually("the claim stayed") { self.app.shortcutSendsRunning == before }
    }
}
