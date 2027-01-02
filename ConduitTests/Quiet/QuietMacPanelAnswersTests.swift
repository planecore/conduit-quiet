import SwiftUI
import XCTest
@testable import Conduit

/// What is allowed, answered and sent from the menu bar's window goes to the
/// chat that window shows, whatever the main window has open.
@MainActor
final class QuietMacPanelAnswersTests: XCTestCase {
    private typealias Answer = QuietPanelHost.Answer

    private var host: QuietPanelHost!
    private var app: AppState!
    private var chats: QuietPanelChats!
    private var menu: QuietMenuChat!
    private let waits = QuietChatWaits.shared
    private let request = "quiet-panels-test"
    private var mailFolder: URL!
    private var preference: Any?

    override func setUp() async throws {
        preference = UserDefaults.standard.object(forKey: QuietPreference.key)
        UserDefaults.standard.set(true, forKey: QuietPreference.key)
        waits.forgetAll()
        waits.glance = 0
        mailFolder = URL.temporaryDirectory.appending(path: "quiet-panel-mail/\(UUID().uuidString)")
        host = QuietPanelHost()
        app = host.makeApp(makeScratchDefaults("QuietPanelHost"))
        chats = QuietPanelChats(appState: { [app] in app! })
        menu = QuietMenuChat(appState: { [app] in app! }, chats: chats,
                             pick: QuietPanelBotPick(key: "menu", defaults: makeScratchDefaults("QuietMenu")))
        await app.refreshBotRoster()
        app.activeSessionId = "open-chat"
        app.messages = [ChatMessage(id: "open-1", role: .user, content: "In the main window", timestamp: "0")]
    }

    override func tearDown() async throws {
        host.release()
        menu.closed()
        app.disconnect()
        waits.glance = 0.7
        UserDefaults.standard.set(preference, forKey: QuietPreference.key)
        try? FileManager.default.removeItem(at: mailFolder)
        host = nil
        app = nil
        chats = nil
        menu = nil
    }

    private func eventually(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ isSo: () -> Bool) async {
        for _ in 0..<500 {
            if isSo() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail(what, file: file, line: line)
    }

    private func assertMainWindowUntouched(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.activeSessionId, "open-chat", file: file, line: line)
        XCTAssertEqual(app.messages.map(\.id), ["open-1"], file: file, line: line)
        XCTAssertFalse(app.turnState.isRunning, file: file, line: line)
    }

    private func openMenu(_ bot: String = "default") async throws -> BackgroundChat {
        menu.opened()
        if bot != "default" { menu.picked(bot) }
        await eventually("the chat never came") { self.menu.chat != nil && !self.menu.isOpening }
        return try XCTUnwrap(menu.chat)
    }

    /// The same chat in the main window, as opening it there leaves it.
    private func openMainChatInTheMainWindow(_ rows: [ChatMessage] = []) {
        app.activeSessionId = host.live("main-chat")
        app.messages = host.stored["main-chat"]! + rows
        app.runtimeOnScreen.conversationIdentityIndex.recordAuthoritative(
            runtimeID: host.live("main-chat"), durableID: "main-chat", profile: "default", source: .resume
        )
    }

    /// The card the window draws, as it is at the tap.
    private func card(_ chat: BackgroundChat) -> ChatMessage? { app.quietPanelAsk(chat).flatMap { AppState.quietCard(for: $0.wait) } }

    /// The tap itself, through the same call the row's buttons make.
    private func allow(_ allow: Bool = true, in chat: BackgroundChat, _ shown: ChatMessage? = nil) async throws {
        let row = try XCTUnwrap(shown ?? card(chat))
        await app.quietAnswer(try XCTUnwrap(QuietActivity.approval(row)), allow: allow, inPanel: chat)
    }

    private func receipt(_ chat: BackgroundChat) -> ApprovalActivity? { chat.state.messages.last { $0.approval != nil }?.approval }

    private func ask(_ chat: String, _ what: String = "Delete x") {
        host.begin(chat)
        host.asksForOK(chat, what)
    }

    // MARK: An OK

    func testAllowGoesToThePanelsChatWithAnotherOpen() async throws {
        let chat = try await openMenu("research")
        ask("atlas-chat")
        XCTAssertEqual(card(chat)?.approval?.command, "rm x", "what it would run is there to read")
        try await allow(in: chat)
        XCTAssertEqual(host.answers, [Answer(chat: "run-atlas-chat", request: request, answer: "once", bot: "research")])
        XCTAssertNil(card(chat))
        XCTAssertNil(app.quietPanelWait(chat, name: "Atlas"))
        XCTAssertEqual(receipt(chat)?.status, .approved)
        let shown = QuietMenuRows.rows(chat.newestSettledRows(QuietMenuRows.limit), among: chat.state.messages)
        XCTAssertEqual(shown.last?.approval?.status, .approved, "the window says what was decided")
        assertMainWindowUntouched()
    }

    func testNoIsANo() async throws {
        let chat = try await openMenu()
        ask("main-chat")
        try await allow(false, in: chat)
        XCTAssertEqual(host.answers.map(\.answer), ["deny"])
        XCTAssertEqual(receipt(chat)?.status, .rejected)
        assertMainWindowUntouched()
    }

    /// The main window's card is the same request's, so both end as one.
    func testTheSameChatOpenInTheMainWindowIsAnsweredOnceForBoth() async throws {
        openMainChatInTheMainWindow()
        let chat = try await openMenu()
        ask("main-chat")
        await eventually("the main window has no card") { self.app.messages.contains { $0.approval?.requestId == self.request } }
        let rows = app.messages.count
        try await allow(in: chat)
        XCTAssertEqual(host.answers.map(\.request), [request])
        XCTAssertEqual(app.messages.count, rows, "nothing is written there but its own card's end")
        XCTAssertEqual(app.messages.last { $0.approval != nil }?.approval?.status, .approved)
        XCTAssertNil(card(chat))
    }

    /// Answered in the main window, which tells no panel.
    func testWhatTheMainWindowAnsweredIsOverHereToo() async throws {
        openMainChatInTheMainWindow()
        let chat = try await openMenu()
        ask("main-chat")
        await eventually("the main window has no card") { self.app.messages.contains { $0.approval != nil } }
        let shown = try XCTUnwrap(card(chat))
        await app.respondToApproval(messageId: try XCTUnwrap(app.messages.last { $0.approval != nil }).id, choice: "deny")
        XCTAssertNil(card(chat))
        try await allow(in: chat, shown)
        XCTAssertEqual(host.answers.map(\.answer), ["deny"], "a tap on what was still drawn")
    }

    /// The main window goes to another chat while the answer is on its way.
    func testTheMainWindowLeavingMidAnswerLosesNothing() async throws {
        openMainChatInTheMainWindow()
        let chat = try await openMenu()
        ask("main-chat")
        await eventually("the main window has no card") { self.app.messages.contains { $0.approval != nil } }
        host.holdsAnswers = true
        let tap = Task { try await allow(in: chat) }
        await eventually("never sent") { !self.host.held.isEmpty }
        app.activeSessionId = "open-chat"
        app.messages = [ChatMessage(id: "open-1", role: .user, content: "In the main window", timestamp: "0")]
        host.release()
        try await tap.value
        XCTAssertEqual(app.messages.map(\.id), ["open-1"])
        // How it went isn't known here. Asked again, Hermes knows the request.
        host.answerFate = .tooLate
        if card(chat) != nil { try await allow(in: chat) }
        XCTAssertNil(card(chat))
        XCTAssertEqual(Set(host.answers.map(\.request)), [request])
    }

    func testAnsweredOnThePhoneTheCardGoes() async throws {
        let chat = try await openMenu()
        ask("main-chat")
        let shown = try XCTUnwrap(card(chat))
        host.takesBack("main-chat", request: request)
        XCTAssertNil(card(chat))
        try await allow(in: chat, shown)
        XCTAssertEqual(host.answers, [], "a tap on what was still drawn")
    }

    /// The phone was first, and this one's answer came after.
    func testAnsweredOnThePhoneDuringTheTap() async throws {
        let chat = try await openMenu()
        ask("main-chat")
        host.holdsAnswers = true
        host.answerFate = .tooLate
        let tap = Task { try await allow(in: chat) }
        await eventually("never sent") { !self.host.held.isEmpty }
        host.takesBack("main-chat", request: request)
        host.release()
        try await tap.value
        XCTAssertNil(card(chat))
        XCTAssertEqual(receipt(chat)?.status, .expired, "not said to be allowed here")
        assertMainWindowUntouched()
    }

    func testABotPickedDuringTheTapChangesNothing() async throws {
        let atlas = try await openMenu("research")
        ask("atlas-chat", "Delete x")
        host.holdsAnswers = true
        let tap = Task { try await allow(in: atlas) }
        await eventually("never sent") { !self.host.held.isEmpty }
        menu.picked("money")
        await eventually("Penny's chat never came") { self.menu.chat != nil && self.menu.chat != atlas }
        let penny = try XCTUnwrap(menu.chat)
        host.begin("penny-chat")
        host.asksForOK("penny-chat", "Pay y", request: "pennys")
        host.release()
        try await tap.value
        XCTAssertEqual(host.answers, [Answer(chat: "run-atlas-chat", request: request, answer: "once", bot: "research")])
        XCTAssertEqual(card(penny)?.approval?.requestId, "pennys", "Penny's still waits")
        XCTAssertNil(receipt(penny))
        XCTAssertEqual(receipt(atlas)?.status, .approved)
    }

    /// Another request in the place of the one tapped.
    func testATapAnswersWhatWasDrawnAlone() async throws {
        let chat = try await openMenu()
        ask("main-chat", "Delete x")
        let shown = try XCTUnwrap(card(chat))
        host.takesBack("main-chat", request: request)
        host.asksForOK("main-chat", "Delete everything", request: "another")
        try await allow(in: chat, shown)
        XCTAssertEqual(host.answers, [])
        XCTAssertEqual(card(chat)?.approval?.requestId, "another")
    }

    func testTwoTapsAnswerOne() async throws {
        let chat = try await openMenu()
        ask("main-chat", "Delete x")
        host.asksForOK("main-chat", "Delete y", request: "second")
        let shown = try XCTUnwrap(card(chat))
        host.holdsAnswers = true
        let taps = [Task { try await allow(in: chat, shown) }, Task { try await allow(in: chat, shown) }]
        await eventually("never sent") { !self.host.held.isEmpty }
        XCTAssertEqual(card(chat)?.approval?.status, .submitting, "it shows that it is on its way")
        host.release()
        for tap in taps { try await tap.value }
        XCTAssertEqual(host.answers.map(\.request), [request])
        XCTAssertEqual(card(chat)?.approval?.requestId, "second", "the next one, still to be read")
        // Right after the first, the same place under the finger.
        waits.glance = 60
        try await allow(in: chat)
        XCTAssertEqual(host.answers.count, 1)
        waits.glance = 0
        try await allow(in: chat)
        XCTAssertEqual(host.answers.map(\.request), [request, "second"])
    }

    func testAnAnswerThatDidntGoCanBeGivenAgain() async throws {
        let chat = try await openMenu()
        ask("main-chat")
        host.answerFate = .failed
        try await allow(in: chat)
        XCTAssertEqual(card(chat)?.approval?.status, .error)
        XCTAssertNotNil(QuietActivity.approval(try XCTUnwrap(card(chat)))?.error, "the card says so")
        host.answerFate = .taken
        try await allow(in: chat)
        XCTAssertEqual(receipt(chat)?.status, .approved)
        XCTAssertNil(card(chat))
    }

    func testTooLateIsSaid() async throws {
        let chat = try await openMenu()
        ask("main-chat")
        host.answerFate = .tooLate
        try await allow(in: chat)
        XCTAssertEqual(QuietApprovalMessage.outcome(try XCTUnwrap(receipt(chat))), "This wasn't answered in time")
        ask("main-chat")
        host.answerFate = .turnOver
        try await allow(in: chat)
        XCTAssertEqual(QuietApprovalMessage.outcome(try XCTUnwrap(receipt(chat))), "This approval is no longer active.")
        XCTAssertEqual(QuietApprovalMessage.outcome(AppState.quietSettled(try XCTUnwrap(receipt(chat)), .answeredElsewhere)),
                       "This approval was answered elsewhere.")
    }

    func testWithNoLineNothingIsSaidToBeDone() async throws {
        let chat = try await openMenu()
        ask("main-chat")
        let shown = try XCTUnwrap(card(chat))
        host.drop()
        try await allow(in: chat, shown)
        XCTAssertEqual(host.answers, [])
        XCTAssertNil(receipt(chat))
    }

    // MARK: A question

    private func answer(_ words: String?, in chat: BackgroundChat, _ shown: ChatMessage? = nil) async throws {
        await app.quietAnswer(try XCTUnwrap((shown ?? card(chat))?.clarify), with: words, inPanel: chat)
    }

    func testAnAnswerGoesToThePanelsChatWithAnotherOpen() async throws {
        let chat = try await openMenu("research")
        host.begin("atlas-chat")
        host.asks("atlas-chat", host.question("Ship it?"))
        host.holdsAnswers = true
        let tap = Task { try await answer("Yes", in: chat) }
        await eventually("never sent") { !self.host.held.isEmpty }
        XCTAssertEqual(card(chat)?.clarify?.questions.first?.status, .submitting)
        host.release()
        try await tap.value
        XCTAssertEqual(host.answers, [Answer(chat: "run-atlas-chat", request: "srq-question", answer: "Yes", bot: "research")])
        XCTAssertNil(card(chat))
        let shown = QuietMenuRows.rows(chat.newestSettledRows(QuietMenuRows.limit), among: chat.state.messages)
        XCTAssertEqual(shown.last?.clarify?.questions.first?.answer, "Yes")
        assertMainWindowUntouched()
    }

    func testAQuestionInTheSameOpenChatIsAnsweredOnceForBoth() async throws {
        openMainChatInTheMainWindow()
        let chat = try await openMenu()
        host.begin("main-chat")
        host.asks("main-chat", host.question("Ship it?"))
        await eventually("the main window has no card") { self.app.messages.contains { $0.clarify != nil } }
        try await answer("No", in: chat)
        XCTAssertEqual(host.answers.map(\.answer), ["No"])
        XCTAssertEqual(app.messages.last { $0.clarify != nil }?.clarify?.questions.first?.answer, "No")
        XCTAssertNil(card(chat))
    }

    func testAQuestionAnsweredOnThePhone() async throws {
        let chat = try await openMenu()
        host.begin("main-chat")
        host.asks("main-chat", host.question("Ship it?"))
        let shown = try XCTUnwrap(card(chat))
        host.takesBack("main-chat", request: "srq-question")
        XCTAssertNil(card(chat))
        try await answer("Yes", in: chat, shown)
        XCTAssertEqual(host.answers, [])
        host.asks("main-chat", host.question("Ship it?", request: "srq-next"))
        host.answerFate = .answeredElsewhere
        try await answer("Yes", in: chat)
        let over = try XCTUnwrap(chat.state.messages.last { $0.clarify != nil }?.clarify)
        XCTAssertTrue(over.isExpired)
        XCTAssertEqual(over.error, "This question was answered elsewhere.")
        XCTAssertNotEqual(over.questions.first?.answer, "Yes")
    }

    func testAFailedAnswerKeepsTheQuestion() async throws {
        let chat = try await openMenu()
        host.begin("main-chat")
        host.asks("main-chat", host.question("Ship it?"))
        host.answerFate = .failed
        try await answer("Yes", in: chat)
        XCTAssertEqual(card(chat)?.clarify?.questions.first?.status, .error)
        host.answerFate = .taken
        try await answer("Yes", in: chat)
        XCTAssertEqual(host.answers.count, 2)
        XCTAssertNil(card(chat))
    }

    // MARK: What is left to the main window

    func testWhatCantBeAnsweredHereIsNoCard() {
        XCTAssertNil(AppState.quietCard(for: .entry("x")))
        XCTAssertNil(AppState.quietCard(for: .connection("x")))
        func asked(_ id: String?, _ choices: [String]?) -> QuietChatWaits.Wait {
            .approval(ApprovalActivity(sessionId: "a", requestId: id, command: "rm x", description: "Delete x", choices: choices,
                                       allowPermanent: false, smartDenied: false, status: .pending))
        }
        XCTAssertNil(AppState.quietCard(for: asked(nil, nil)), "an old Hermes names no request")
        XCTAssertNil(AppState.quietCard(for: asked("r", ["always"])))
        XCTAssertNotNil(AppState.quietCard(for: asked("r", nil)))
        var two = host.question("One?")
        two.questions.append(two.questions[0])
        XCTAssertNil(AppState.quietCard(for: .question(two)))
        var several = host.question("Which?")
        several.questions[0].multiSelect = true
        XCTAssertNil(AppState.quietCard(for: .question(several)))
        XCTAssertNil(AppState.quietCard(for: .question(host.question("Ship it?", request: PendingDecisionPayload.relayRequestPrefix + "x"))))
        XCTAssertNotNil(AppState.quietCard(for: .question(host.question("Ship it?"))))
        // Each says what it is, and never the command.
        for wait in [asked(nil, nil), .question(two), .entry("x"), .connection("x")] {
            let words = AppState.quietWords(for: wait, name: "Juniper")
            XCTAssertTrue(words.contains("Juniper"))
            XCTAssertFalse(words.contains("rm x"))
        }
    }

    func testRowsWhoseButtonsAreTheOpenChatsTakeNoTaps() {
        var failed = ChatMessage(id: "f", role: .assistant, content: "x", timestamp: "0")
        XCTAssertFalse(QuietMenuRows.isForMainWindow(failed))
        failed.displayKind = VoiceCallChatLink.displayKind
        XCTAssertTrue(QuietMenuRows.isForMainWindow(failed))
    }

    /// Asked while nobody followed the chat here: the reading says so.
    func testAChatOpenedWhileItWaitsSaysSo() async throws {
        host.running = ["main-chat", "atlas-chat"]
        host.waitsOn["main-chat"] = ["pending_approval": .object([
            "request_id": .string("early"), "command": .string("deploy"), "description": .string("Deploy"), "choices": .array([.string("once")]),
        ])]
        host.waitsOn["atlas-chat"] = ["pending_clarify": .object([
            "request_id": .string("srq-early"),
            "questions": .array([.object(["qid": .string("q"), "question": .string("Ship it?"), "choices": .array([.string("Yes")])])]),
        ])]
        let juniper = try await openMenu()
        XCTAssertEqual(card(juniper)?.approval?.command, "deploy")
        try await allow(in: juniper)
        XCTAssertEqual(host.answers, [Answer(chat: "run-main-chat", request: "early", answer: "once", bot: "default")])
        menu.picked("research")
        await eventually("Atlas' chat never came") { self.menu.chat != nil && self.menu.chat != juniper }
        XCTAssertEqual(card(try XCTUnwrap(menu.chat))?.clarify?.questions.first?.question, "Ship it?")
    }

    // MARK: A card

    func testAnAnsweredCardFoldsByItsOwnChatsWords() async throws {
        let card: [String: Any] = ["type": "composed", "title": "Clay", "sections": [["items": [["kind": "text", "text": "x"]]]],
                                   "actions": [["label": "Order it", "action": "tap", "id": "order"]], "state": ["a": 1]]
        let text = String(decoding: try JSONSerialization.data(withJSONObject: ["ok": true, "cards": [card]]), as: UTF8.self)
        let row = ChatMessage(id: "b1", role: .tool, content: "", timestamp: "0",
                              tool: ToolActivity(id: "b1-\(UUID().uuidString)", name: RichCard.toolName, input: "{}", output: text, status: .complete))
        host.stored["main-chat"]?.append(row)
        let chat = try await openMenu()
        let drawn = try XCTUnwrap(row.tool.flatMap { RichBoard.board(for: $0) }?.cards.first)
        let place = QuietCardRow(id: "b1", answers: [:], actions: ChatRowActions(appState: app), keptChat: chat)
        XCTAssertNotNil(place.tap("Order it · Clay", on: drawn), "looked for in the main window's chat")
        host.store("main-chat", .user, "Order it · Clay")
        chat.state.messages = host.stored["main-chat"]!
        let state = ChatRowState.beside(app, profile: "default", isBusy: false, boards: .init(), chat: chat)
        XCTAssertEqual(state.quietCardAnswers["b1"]?.values.first, "Order it")
    }

    // MARK: An email

    private let draft = "draft-0123456789abcdef0123"

    private func mailRow(_ id: String = "mail-1") -> ChatMessage {
        ChatMessage(id: id, role: .tool, content: "", timestamp: "0", tool: ToolActivity(
            id: id, name: QuietMailRow.tool, input: "{}", output: #"{"ok":true,"draft_id":"\#(draft)","revision":1}"#, status: .complete
        ))
    }

    /// The draft is read, claimed and settled by the panel's chat and bot.
    func testAnEmailsDraftIsThePanelsChats() async throws {
        let atlas = try await openMenu("research")
        let mail = try XCTUnwrap(app.quietMailHost(in: atlas) as? QuietMailPlugin)
        XCTAssertTrue(mail.chats.contains("atlas-chat"), "\(mail.chats)")
        XCTAssertFalse(mail.chats.contains("open-chat"))
        XCTAssertEqual(mail.profile, "research")
        XCTAssertTrue(mail.path("drafts").contains("profile=research"))
        // What its agent is to hear waits under the name the main window
        // gives the same chat once it is open there.
        menu.picked("default")
        await eventually("the main chat never came") { self.menu.chat != nil && self.menu.chat != atlas }
        let juniper = try XCTUnwrap(menu.chat)
        let beside = try XCTUnwrap(app.quietMailChat(in: juniper))
        XCTAssertNotEqual(beside, app.quietMailChat(in: atlas))
        XCTAssertNotEqual(beside, app.richCardChat)
        await app.openSession("main-chat")
        XCTAssertEqual(app.messages.last?.content, "Here, main-chat")
        XCTAssertTrue(app.richCardChatsAreSame(beside, try XCTUnwrap(app.richCardChat)), "\(beside) \(app.richCardChat ?? "")")
    }

    func testAnEmailIsACardHereAndNotAStep() {
        let rows = [mailRow("old"), mailRow("new")]
        XCTAssertEqual(QuietMenuRows.items(rows).map(\.id), ["work-old", "new"])
        let asked = ChatMessage(id: "1", role: .user, content: "Write to Mei", timestamp: "0")
        let answer = QuietQuickAnswer.read(rows: [asked, mailRow()], ask: QuietQuickAsk("Write to Mei", in: [], waits: false), streaming: "", isRunning: false)
        XCTAssertTrue(answer.hasMore, "Quick Chat says that the rest is in Conduit")
    }

    /// What was read on one card was not read on the other.
    func testEachWindowsCardIsReadByItself() {
        XCTAssertFalse(QuietMailCardModel.of(draft) === QuietMailCardModel.of(draft, besideOpenChat: true))
        XCTAssertTrue(QuietMailCardModel.of(draft, besideOpenChat: true) === QuietMailCardModel.of(draft, besideOpenChat: true))
    }

    /// Changed on one, the other says so before anything can be sent there.
    func testACardHearsOfTheOthersNewVersion() async {
        let key = "draft-\(UUID().uuidString.replacing("-", with: "").lowercased().prefix(20))"
        let main = QuietMailCardModel.of(key), panel = QuietMailCardModel.of(key, besideOpenChat: true)
        let host = YesHost(content: QuietMailContent(to: [QuietMailAddress("mei@example.com")!], subject: "Kiln", body: "Friday at two."))
        await main.load(.draft(key), row: "m", from: host)
        await panel.load(.draft(key), row: "m", from: host)
        XCTAssertEqual(panel.shown?.revision, 1)
        var edited = QuietMailDraft(id: key, revision: 2, content: host.content)
        edited.content.body = "Friday at three."
        await main.edited(edited, from: host)
        XCTAssertEqual(main.shown?.revision, 2)
        XCTAssertEqual(panel.newer?.revision, 2, "shown there only once it is looked at")
        await panel.showNewer(from: host)
        edited.state = .sent
        await main.edited(edited, from: host)
        XCTAssertEqual(panel.shown?.state, .sent)
    }

    private func sentOne(in chat: String, _ id: String? = nil) async -> QuietMailOutbox {
        let account = QuietMailAccount(address: QuietMailAddress("dana@example.com")!, password: "abcd-efgh-ijkl-mnop")
        let outbox = QuietMailOutbox(
            file: mailFolder.appending(path: "journal.json"),
            transport: QuietMailTransport(deliver: { _, _, _, handingOver in try await handingOver() }, keep: { _, _, _ in }),
            account: { account }, confirm: { true }
        )
        let content = QuietMailContent(to: [QuietMailAddress("mei@example.com")!], subject: "Kiln", body: "Friday at two.")
        let letter = QuietMailLetter(draft: id ?? draft, revision: 1, isEdited: false, from: account.address, content: content, files: [])
        await outbox.send(letter, in: chat, through: YesHost(content: content))
        return outbox
    }

    /// Its agent hears of it in its own chat, once, and only at rest.
    func testWhatBecameOfAnEmailIsSaidInThePanelsChatOnce() async throws {
        let atlas = try await openMenu("research")
        let outbox = await sentOne(in: try XCTUnwrap(app.quietMailChat(in: atlas)))
        XCTAssertEqual(outbox.untold.count, 1)
        let words = try XCTUnwrap(outbox.untold.values.first?.words)
        host.begin("atlas-chat")
        await menu.tellAboutMail(outbox)
        XCTAssertEqual(host.sent, [], "not into a reply under way")
        host.end("atlas-chat", "Done")
        menu.picked("money")
        await eventually("Penny's chat never came") { self.menu.chat != nil && self.menu.chat != atlas }
        await menu.tellAboutMail(outbox)
        XCTAssertEqual(host.sent, [], "not to another bot")
        menu.picked("research")
        await eventually("Atlas' chat never came") { self.menu.chat?.durableSessionID == "atlas-chat" }
        await menu.tellAboutMail(outbox)
        await menu.tellAboutMail(outbox)
        XCTAssertEqual(host.sent, [.init(chat: "run-atlas-chat", words: words)])
        XCTAssertTrue(outbox.untold.isEmpty)
        assertMainWindowUntouched()
    }

    func testWordsTheChatDidntTakeAreKept() async throws {
        let chat = try await openMenu()
        let outbox = await sentOne(in: try XCTUnwrap(app.quietMailChat(in: chat)))
        host.fate = .refused
        await menu.tellAboutMail(outbox)
        XCTAssertEqual(outbox.untold.count, 1, "still to be said")
        // One that may be there is not said twice.
        host.fate = .lost(arrives: true)
        await menu.tellAboutMail(outbox)
        XCTAssertEqual(host.sent.count, 1)
        XCTAssertTrue(outbox.untold.isEmpty)
    }
}

/// A host that lets one version go.
@MainActor
private struct YesHost: QuietMailHost {
    let content: QuietMailContent

    func read(_ id: String) async throws -> QuietMailDraft { QuietMailDraft(id: id, revision: 1, content: content) }
    func newest() async throws -> QuietMailDraft? { nil }
    func edit(_ draft: QuietMailDraft, to content: QuietMailContent) async throws -> QuietMailDraft { draft }
    func claim(_ id: String, revision: Int, device: String, again: Bool) async throws {}
    func renew(_ id: String, device: String, last: Bool) async throws {}
    func settle(_ id: String, as state: QuietMailDraft.State, device: String) async throws {}
    func file(_ file: QuietMailAttachment, of draft: QuietMailDraft) async throws -> Data { Data() }
}
