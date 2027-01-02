import SwiftUI
import XCTest
@testable import Conduit

/// Where the Mac's panels send, what their fields and answers show, and that
/// they leave the open chat alone.
@MainActor
final class QuietMacPanelChatsTests: XCTestCase {
    private typealias Sent = QuietPanelHost.Sent

    private var host: QuietPanelHost!
    private var app: AppState!
    private var chats: QuietPanelChats!

    override func setUp() async throws {
        QuietChatWaits.shared.forgetAll()
        host = QuietPanelHost()
        app = host.makeApp(makeScratchDefaults("QuietPanelHost"))
        chats = QuietPanelChats(appState: { [app] in app! })
        await app.refreshBotRoster()
        XCTAssertEqual(app.quietPanelBots.map(\.name).sorted(), ["default", "money", "research"])
        // The main window, on a side chat of its own.
        app.activeSessionId = "open-chat"
        app.messages = [ChatMessage(id: "open-1", role: .user, content: "In the main window", timestamp: "0")]
    }

    override func tearDown() async throws {
        host.release()
        app.disconnect()
        host = nil
        app = nil
        chats = nil
    }

    private func makeQuick(_ pick: QuietPanelBotPick? = nil) -> QuietStandInPanel {
        let defaults = makeScratchDefaults("QuietQuick")
        return QuietStandInPanel(QuietQuickChat(appState: { [app] in app! }, chats: chats,
                                                pick: pick ?? QuietPanelBotPick(key: "quick", defaults: defaults), defaults: defaults))
    }

    private func openQuick() -> QuietStandInPanel {
        let panel = makeQuick()
        panel.quick.opened()
        return panel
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
        XCTAssertEqual(app.activeProfile, "default", file: file, line: line)
        XCTAssertEqual(app.messages.map(\.id), ["open-1"], file: file, line: line)
        XCTAssertFalse(app.turnState.isRunning, file: file, line: line)
    }

    private func openMainChatInTheMainWindow() {
        app.activeSessionId = host.live("main-chat")
        app.messages = host.stored["main-chat"]!
        app.runtimeOnScreen.conversationIdentityIndex.recordAuthoritative(
            runtimeID: host.live("main-chat"), durableID: "main-chat", profile: "default", source: .resume
        )
    }

    // MARK: Quick Chat: where it goes

    func testAMessageGoesToTheMainChatOfTheMainBot() async {
        let panel = openQuick()
        XCTAssertEqual(panel.shown.bot, "default")
        XCTAssertFalse(panel.shown.isSide)
        await panel.send("Good morning")
        XCTAssertEqual(host.sent, [Sent(chat: "run-main-chat", words: "Good morning")])
        XCTAssertEqual(panel.field, "")
        XCTAssertEqual(panel.shown.question, "Good morning")
        assertMainWindowUntouched()
    }

    func testAnotherBotsMessageGoesToItsOwnChatAndTheMainWindowStays() async {
        let panel = openQuick()
        panel.act(.pickBot("research"))
        XCTAssertEqual(panel.shown.bot, "research")
        await panel.send("Look this up")
        XCTAssertEqual(host.sent, [Sent(chat: "run-atlas-chat", words: "Look this up")])
        assertMainWindowUntouched()
    }

    /// The bot is changed while a message is on its way to the one before.
    func testAMessageUnderWayKeepsItsBotThroughASwitch() async {
        host.heldChat = "atlas-chat"
        let panel = openQuick()
        panel.act(.pickBot("research"))
        panel.type("For Atlas")
        let sending = panel.quick.did(.send(panel.field), of: panel.owner)
        await eventually("Atlas' chat never opened") { !self.host.held.isEmpty }
        panel.act(.pickBot("money"))
        await panel.send("For Penny")
        XCTAssertEqual(panel.field, "For Penny", "one at a time")
        XCTAssertNotNil(panel.shown.problem)
        host.release()
        await sending?.value
        XCTAssertEqual(host.sent, [Sent(chat: "run-atlas-chat", words: "For Atlas")])
        XCTAssertNil(panel.shown.question, "its answer isn't shown under Penny's name")
        await panel.pressReturn()
        XCTAssertEqual(host.sent.last, Sent(chat: "run-penny-chat", words: "For Penny"))
        assertMainWindowUntouched()
    }

    func testAMessageThatDidntGoIsBackInItsOwnField() async {
        let panel = openQuick()
        host.fate = .refused
        await panel.send("Keep me")
        XCTAssertEqual(panel.field, "Keep me")
        XCTAssertNotNil(panel.shown.problem)
        XCTAssertNil(panel.shown.question)
    }

    func testAMessageThatDidntGoWaitsWithItsOwnBot() async {
        host.heldChat = "atlas-chat"
        let panel = openQuick()
        panel.act(.pickBot("research"))
        panel.type("For Atlas")
        let sending = panel.quick.did(.send(panel.field), of: panel.owner)
        await eventually("Atlas' chat never opened") { !self.host.held.isEmpty }
        panel.act(.pickBot("default"))
        panel.type("For Juniper")
        host.fate = .refused
        host.release()
        await sending?.value
        XCTAssertEqual(panel.field, "For Juniper")
        XCTAssertEqual(panel.shown.problem?.contains("Atlas"), true)
        panel.act(.pickBot("research"))
        XCTAssertEqual(panel.field, "For Atlas")
    }

    /// A /new on the phone while someone writes here.
    func testAMessageGoesToTheMainChatThereIsAsItIsSent() async {
        let panel = openQuick()
        await eventually("open") { self.chats.chat(.init(self.app.quietPanelOwner("default"))!) != nil }
        panel.type("Where are you now?")
        host.bots["home"]?[0].chat = "newer-main"
        host.store("newer-main", .assistant, "Here, since a moment ago")
        try? await Task.sleep(for: .milliseconds(2_100))
        await panel.pressReturn()
        XCTAssertEqual(host.sent, [Sent(chat: "run-newer-main", words: "Where are you now?")])
    }

    func testANewChatIsMadeOnceAndItsFollowUpsStayThere() async {
        let panel = openQuick()
        panel.act(.pickSide(true))
        XCTAssertTrue(panel.shown.isSide)
        XCTAssertTrue(host.sideChats.isEmpty, "made by its first message, not by the pick")
        await panel.send("Something else")
        XCTAssertTrue(panel.shown.isSideMade)
        host.begin("side-1")
        host.end("side-1", "Sure")
        await panel.send("And this")
        XCTAssertEqual(host.sideChats.count, 1)
        XCTAssertEqual(host.sent, [Sent(chat: "run-side-1", words: "Something else"), Sent(chat: "run-side-1", words: "And this")])
        panel.act(.pickSide(false))
        await panel.send("Back")
        XCTAssertEqual(host.sent.last?.chat, "run-main-chat")
        assertMainWindowUntouched()
    }

    /// ⌘N and the menu's New chat say the same thing, whatever is shown.
    func testNewChatAskedForInASideChatIsAnotherOne() async {
        let panel = openQuick()
        panel.act(.pickSide(true))
        await panel.send("First")
        panel.act(.pickSide(true))
        XCTAssertTrue(panel.shown.isSide)
        XCTAssertFalse(panel.shown.isSideMade)
        XCTAssertNil(panel.shown.question)
        await panel.send("Second")
        XCTAssertEqual(host.sent.map(\.chat), ["run-side-1", "run-side-2"])
    }

    func testAnOldExchangeDoesntHoldTheNextQuestion() async {
        let panel = openQuick()
        panel.act(.pickSide(true))
        await panel.send("Something else")
        let now = Date()
        panel.quick.closed(at: now)
        panel.quick.opened(at: now.addingTimeInterval(60))
        XCTAssertTrue(panel.shown.isSide)
        panel.quick.closed(at: now)
        panel.quick.opened(at: now.addingTimeInterval(QuietQuickChat.kept + 1))
        XCTAssertFalse(panel.shown.isSide, "the main chat again")
        XCTAssertNil(panel.shown.question)
    }

    // MARK: Words belong to one bot, on one Hermes, for one sign-in

    func testUnsentWordsWaitWithTheBotTheyWereWrittenFor() {
        let panel = openQuick()
        panel.type("For Juniper")
        panel.act(.pickBot("research"))
        XCTAssertEqual(panel.field, "")
        panel.type("For Atlas")
        panel.act(.pickBot("default"))
        XCTAssertEqual(panel.field, "For Juniper")
        panel.act(.pickBot("research"))
        XCTAssertEqual(panel.field, "For Atlas")
        XCTAssertTrue(host.sent.isEmpty)
    }

    func testClosingKeepsTheWordsForAnotherLaunch() {
        let panel = openQuick()
        panel.type("Half a thou")
        panel.quick.closed()
        XCTAssertEqual(makeQuick().field, "Half a thou")
    }

    /// The bot goes while someone types to it. Its words don't pass to the
    /// one that takes its place, and a Return pressed in that moment sends
    /// nothing.
    func testTheWordsOfABotThatGoesAreNotTheNextOnes() async {
        let panel = openQuick()
        panel.act(.pickBot("research"))
        panel.type("Only for Atlas")
        let before = panel.owner
        host.bots["home"]?.removeAll { $0.id == "research" }
        await app.refreshBotRoster()
        // Typed and sent before the panel had heard of it.
        await panel.quick.did(.send("Only for Atlas, really"), of: before)?.value
        XCTAssertTrue(host.sent.isEmpty)
        XCTAssertEqual(panel.shown.bot, "default")
        XCTAssertEqual(panel.field, "")
        XCTAssertNotNil(panel.shown.problem)
        host.bots["home"]?.append(("research", "Atlas", "atlas-chat"))
        await app.refreshBotRoster()
        panel.quick.push()
        XCTAssertEqual(panel.shown.bot, "research")
        XCTAssertEqual(panel.field, "Only for Atlas, really")
    }

    /// The other Hermes has a Juniper too.
    func testWordsTypedOnOneHermesDontGoToTheOthersBotOfTheSameName() async {
        let panel = openQuick()
        panel.type("For the one at home")
        let atHome = panel.owner
        await host.switchSite(to: "away")
        await panel.quick.did(.send("For the one at home"), of: atHome)?.value
        XCTAssertTrue(host.sent.isEmpty)
        XCTAssertEqual(panel.shown.bot, "default")
        XCTAssertEqual(panel.field, "")
        XCTAssertNotNil(panel.shown.problem)
        await panel.send("For the one away")
        XCTAssertEqual(host.sent, [Sent(site: "away", chat: "run-away-main", words: "For the one away")])
        await host.switchSite(to: "home")
        panel.quick.push()
        XCTAssertEqual(panel.field, "For the one at home")
        XCTAssertNil(panel.shown.question, "the other's exchange is the other's")
    }

    func testAnAnswerFromOneHermesIsNotShownOnTheOther() async {
        let panel = openQuick()
        await panel.send("Where are you?")
        host.begin("main-chat")
        host.end("main-chat", "At home")
        await eventually("no answer") { panel.shown.answer == "At home" }
        await host.switchSite(to: "away")
        panel.quick.push()
        XCTAssertNil(panel.shown.question)
        XCTAssertEqual(panel.shown.answer, "")
    }

    func testASignOutTakesTheWordsAndTheAnswerAlong() async {
        let panel = openQuick()
        await panel.send("Mine")
        host.begin("main-chat")
        host.end("main-chat", "Yours")
        await eventually("no answer") { panel.shown.answer == "Yours" }
        panel.type("My unsent words")
        let before = panel.owner
        await host.signOutAndIn()
        await panel.quick.did(.send("My unsent words"), of: before)?.value
        XCTAssertEqual(host.sent.map(\.words), ["Mine"])
        XCTAssertEqual(panel.field, "")
        XCTAssertNil(panel.shown.question)
        XCTAssertEqual(panel.shown.answer, "")
        // The late draft of the one who left isn't kept either.
        panel.quick.did(.draft("My unsent words"), of: before)
        panel.quick.closed()
        XCTAssertEqual(makeQuick().field, "")
    }

    /// Before the list of bots is here, the one in use stands for the main
    /// one. Then another turns out to be it.
    func testAListThatComesLateDoesntGiveTheWordsToAnotherBot() async {
        host = QuietPanelHost()
        app.disconnect()
        app = host.makeApp(makeScratchDefaults("QuietPanelHost"))
        chats = QuietPanelChats(appState: { [app] in app! })
        app.activeProfile = "research"
        let panel = openQuick()
        XCTAssertEqual(panel.shown.bot, "research")
        panel.type("For Atlas")
        let atFirst = panel.owner
        await app.refreshBotRoster()
        await panel.quick.did(.send("For Atlas"), of: atFirst)?.value
        XCTAssertTrue(host.sent.isEmpty)
        XCTAssertEqual(panel.shown.bot, "default")
        XCTAssertEqual(panel.field, "")
        panel.act(.pickBot("research"))
        XCTAssertEqual(panel.field, "For Atlas")
    }

    func testAMessageThatFailsAfterTheHermesChangedWaitsOnItsOwn() async {
        let panel = openQuick()
        host.heldChat = "main-chat"
        panel.type("For home")
        let sending = panel.quick.did(.send(panel.field), of: panel.owner)
        await eventually("the chat never opened") { !self.host.held.isEmpty }
        await host.switchSite(to: "away")
        host.release()
        await sending?.value
        XCTAssertTrue(host.sent.isEmpty, "\(host.sent)")
        XCTAssertEqual(panel.field, "")
        XCTAssertNil(panel.shown.question)
        await host.switchSite(to: "home")
        panel.quick.push()
        XCTAssertEqual(panel.field, "For home")
    }

    func testASideChatIsNotCarriedToTheOtherHermes() async {
        let panel = openQuick()
        panel.act(.pickSide(true))
        await panel.send("At home")
        await host.switchSite(to: "away")
        panel.quick.push()
        XCTAssertFalse(panel.shown.isSideMade)
        await panel.send("Away")
        XCTAssertEqual(host.sent.last, Sent(site: "away", chat: "run-side-2", words: "Away"))
    }

    // MARK: Files

    private func file(_ name: String) throws -> QuietKitFile {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try Data("x".utf8).write(to: url)
        return QuietKitFile(path: url.path, name: name, isCopy: true)
    }

    func testFilesStayWithTheBotTheyWereDroppedFor() async throws {
        let panel = openQuick()
        let juniper = panel.owner
        panel.act(.pickBot("research"))
        // Photos took its time.
        panel.quick.did(.attach([try file("bowl.txt")]), of: juniper)
        panel.act(.pickBot("default"))
        await eventually("the file never came") { panel.shown.files.map(\.name) == ["bowl.txt"] }
        panel.act(.pickBot("research"))
        XCTAssertEqual(panel.shown.files, [])
    }

    func testReturnWaitsForAFileOnItsWay() async throws {
        let panel = openQuick()
        panel.act(.reading(1))
        await panel.send("Look at this")
        XCTAssertTrue(host.sent.isEmpty)
        XCTAssertEqual(panel.field, "Look at this")
        XCTAssertNotNil(panel.shown.problem)
        panel.act(.unreadable)
        panel.act(.reading(-1))
        await panel.pressReturn()
        XCTAssertEqual(host.sent.map(\.words), ["Look at this"])
    }

    // MARK: The answer

    func testTheReplyStreamsIntoThePanelAndNotIntoTheOpenChat() async {
        let panel = openQuick()
        await panel.send("Good morning")
        host.echo("main-chat", "Good morning")
        host.begin("main-chat")
        host.stream("main-chat", "Morning to you")
        await eventually("no reply in the panel") { panel.shown.answer.contains("Morning to you") }
        XCTAssertTrue(panel.shown.isWorking)
        host.end("main-chat", "Morning to you too")
        await eventually("the reply never ended") { !panel.shown.isWorking }
        XCTAssertEqual(panel.shown.answer, "Morning to you too")
        assertMainWindowUntouched()
    }

    /// A chat holds many an "ok", each with its answer.
    func testTheAnswerToTheSameWordsAsBeforeIsTheNewOne() async {
        host.store("main-chat", .user, "ok")
        host.store("main-chat", .assistant, "The old answer")
        let panel = openQuick()
        await panel.send("ok")
        XCTAssertEqual(panel.shown.answer, "")
        XCTAssertTrue(panel.shown.isWorking)
        host.echo("main-chat", "ok")
        host.begin("main-chat")
        host.end("main-chat", "The new answer")
        await eventually("no answer") { !panel.shown.isWorking }
        XCTAssertEqual(panel.shown.answer, "The new answer")
    }

    /// Sent while the chat answers something else: that reply is not this
    /// one's.
    func testAMessageBehindARunningReplyShowsItsOwnAnswerAlone() async {
        host.store("main-chat", .user, "From the phone")
        host.running = ["main-chat"]
        host.fate = .queued
        app.busyInputMode = .queue
        let panel = openQuick()
        await panel.send("ok")
        XCTAssertEqual(host.sent, [Sent(chat: "run-main-chat", words: "ok", how: "queue")])
        host.stream("main-chat", "For the phone")
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(panel.shown.answer, "")
        XCTAssertTrue(panel.shown.isWorking)
        host.end("main-chat", "For the phone, all of it")
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(panel.shown.answer, "")
        host.begin("main-chat")
        host.stream("main-chat", "For the Mac")
        await eventually("its own reply never showed") { panel.shown.answer == "For the Mac" }
        host.end("main-chat", "For the Mac, done")
        await eventually("it never ended") { !panel.shown.isWorking }
        XCTAssertEqual(panel.shown.answer, "For the Mac, done")
    }

    /// A steered message joins the running reply, whose next words answer it.
    func testASteeredMessageShowsWhatTheReplySaysAfterIt() async {
        host.running = ["main-chat"]
        app.busyInputMode = .steer
        let panel = openQuick()
        await panel.send("Shorter, please")
        XCTAssertEqual(host.sent, [Sent(chat: "run-main-chat", words: "Shorter, please", how: "steer")])
        host.stream("main-chat", "Right, short")
        await eventually("the steered reply never showed") { panel.shown.answer.contains("Right, short") }
        host.end("main-chat", "Right, short")
        await eventually("it never ended") { !panel.shown.isWorking }
        XCTAssertEqual(panel.shown.answer, "Right, short")
    }

    func testAnAnswerReadHereIsNoNews() async {
        var now = 1_000.0
        app.chatReadStateNow = { Date(timeIntervalSince1970: now) }
        func isNews(_ id: String) -> Bool? { AppState.linkedBot(named: id, in: app.shownBotRoster).map { app.isBotChatUnread($0) } }
        await app.refreshBotRoster()
        let panel = openQuick()
        await panel.send("Good morning")
        now = 2_000
        host.lastActive = now
        host.begin("main-chat")
        host.end("main-chat", "Morning")
        await eventually("no answer") { panel.shown.answer == "Morning" && !panel.shown.isWorking }
        await app.refreshBotRoster()
        XCTAssertEqual(isNews("default"), false)
        XCTAssertEqual(isNews("research"), true, "a chat nobody read here is news still")
    }

    // MARK: Commands

    func testACommandTheChatAloneCanRunComesBackWithTheReason() async {
        let panel = openQuick()
        await panel.send("/new")
        XCTAssertTrue(host.sent.isEmpty)
        XCTAssertEqual(panel.field, "/new")
        XCTAssertEqual(panel.shown.problem?.contains("/new"), true)
        XCTAssertNil(panel.shown.question, "nothing was asked, so nothing is worked on")
        await panel.send("A real question")
        XCTAssertEqual(host.sent.map(\.words), ["A real question"])
        XCTAssertNil(panel.shown.problem)
    }

    func testWhatACommandPrintsIsTheAnswer() async {
        host.commands["usage"] = .object(["type": .string("output"), "output": .string("12 messages today")])
        let panel = openQuick()
        await panel.send("/usage")
        XCTAssertEqual(host.ranCommands, ["usage"])
        XCTAssertEqual(panel.shown.answer, "12 messages today")
        XCTAssertFalse(panel.shown.isWorking)
        XCTAssertEqual(panel.field, "")
    }

    func testACommandThatSaysNothingIsDone() async {
        let panel = openQuick()
        await panel.send("/quiet")
        XCTAssertFalse(panel.shown.isWorking)
        XCTAssertNotEqual(panel.shown.answer, "")
    }

    func testACommandThatAsksSomethingShowsThatAnswer() async {
        host.commands["brief"] = .object(["type": .string("send"), "message": .string("Brief me on today")])
        let panel = openQuick()
        await panel.send("/brief")
        XCTAssertEqual(host.sent, [Sent(chat: "run-main-chat", words: "Brief me on today")])
        XCTAssertTrue(panel.shown.isWorking)
        host.begin("main-chat")
        host.end("main-chat", "Two things today")
        await eventually("no answer") { !panel.shown.isWorking }
        XCTAssertEqual(panel.shown.answer, "Two things today")
    }

    func testWordsACommandGivesBackAreInTheField() async {
        host.commands["draft"] = .object(["type": .string("prefill"), "message": .string("Dear Nora,")])
        let panel = openQuick()
        await panel.send("/draft")
        XCTAssertEqual(panel.field, "Dear Nora,")
        XCTAssertTrue(host.sent.isEmpty)
    }

    func testQueueWithWordsShowsTheAnswerToThoseWords() async {
        let panel = openQuick()
        await panel.send("/queue Then the vase")
        XCTAssertEqual(host.sent.map(\.words), ["Then the vase"])
        host.begin("main-chat")
        host.end("main-chat", "The vase is fine")
        await eventually("no answer") { !panel.shown.isWorking }
        XCTAssertEqual(panel.shown.answer, "The vase is fine")
    }

    // MARK: What it waits for

    func testAnApprovalIsSaidInThePanel() async {
        let panel = openQuick()
        await panel.send("Clean up")
        host.begin("main-chat")
        host.asksForOK("main-chat", "Delete x")
        await eventually("the approval was never said") { panel.shown.waiting?.contains("Delete x") == true }
        assertMainWindowUntouched()
    }

    /// Allowed on the phone while the Mac slept, which nobody tells it.
    func testAnApprovalAnsweredWhileTheLineWasDownIsNotAskedAgain() async {
        let panel = openQuick()
        await panel.send("Clean up")
        host.begin("main-chat")
        host.asksForOK("main-chat", "Delete x")
        await eventually("the approval was never said") { panel.shown.waiting != nil }
        // Answered elsewhere, and the turn goes on in the chat Hermes kept.
        host.drop()
        host.reconnect(stillOpen: true)
        await eventually("it still asks: \(panel.shown)") { panel.shown.waiting == nil && panel.shown.isWorking }
        host.end("main-chat", "Deleted")
        await eventually("no answer: \(panel.shown)") { panel.shown.waiting == nil && panel.shown.answer == "Deleted" }
        XCTAssertFalse(panel.shown.isWorking)
    }

    func testAnApprovalOutlivesAToolThatEndsBesideIt() {
        let waits = QuietChatWaits()
        let approval = ApprovalActivity(sessionId: "a", requestId: "r", command: "rm x", description: "Delete x", choices: ["once"],
                                        allowPermanent: false, smartDenied: false, status: .pending)
        waits.note(.approval(sessionId: "a", activity: approval))
        waits.note(.toolComplete(sessionId: "a", toolName: "web_search", toolOutput: "x"))
        XCTAssertEqual(waits.wait(in: ["a"]), .approval(approval))
    }

    // MARK: A message whose confirmation never came

    func testALostConfirmationIsNotOfferedAsUnsent() async {
        let panel = openQuick()
        await eventually("the chat never opened") { self.chats.isLive(QuietPanelChats.Place(panel.owner)!) }
        host.fate = .lost(arrives: true)
        await panel.send("Pay the invoice")
        XCTAssertEqual(panel.field, "", "offered again, it would go twice")
        XCTAssertEqual(panel.shown.note, QuietLostSend.words)
        XCTAssertFalse(panel.shown.isWorking)
        // Back on line, the chat has it, and its answer.
        host.drop()
        host.store("main-chat", .assistant, "Paid")
        host.reconnect()
        await eventually("its answer never showed: \(panel.shown)") { panel.shown.answer == "Paid" }
        XCTAssertEqual(panel.field, "")
        XCTAssertNil(panel.shown.note)
        XCTAssertEqual(host.sent.count, 1)
    }

    /// The main window stands on the same chat, and its rows are from before
    /// the line went: they don't say that the message never came.
    func testALostConfirmationIsNotJudgedByTheMainWindowsOldRows() async {
        openMainChatInTheMainWindow()
        for arrives in [true, false] {
            let panel = openQuick()
            await eventually("the chat never opened") { self.chats.isLive(QuietPanelChats.Place(panel.owner)!) }
            host.fate = .lost(arrives: arrives)
            await panel.send("Pay the \(arrives ? "rent" : "invoice")")
            host.drop()
            if arrives { host.store("main-chat", .assistant, "Paid") }
            host.reconnect()
            if arrives {
                await eventually("its answer never showed: \(panel.shown)") { panel.shown.answer == "Paid" }
                XCTAssertEqual(panel.field, "")
            } else {
                await eventually("the words never came back: \(panel.shown)") { panel.field == "Pay the invoice" }
            }
            XCTAssertEqual(app.activeSessionId, "run-main-chat")
            XCTAssertEqual(app.messages.count, 1, "the main window reads for itself")
            panel.quick.closed()
        }
    }

    func testAnAnswerThatCameWhileTheLineWasDownShowsOverTheSameChat() async {
        openMainChatInTheMainWindow()
        let panel = openQuick()
        await panel.send("How long?")
        host.begin("main-chat")
        host.stream("main-chat", "Eleven")
        host.drop()
        host.running = []
        host.store("main-chat", .assistant, "Eleven hours")
        host.reconnect()
        await eventually("the answer stayed cut: \(panel.shown)") { panel.shown.answer == "Eleven hours" }
        XCTAssertFalse(panel.shown.isWorking)
    }

    func testAMessageThatTrulyNeverCameIsGivenBackOnceThatIsKnown() async {
        let panel = openQuick()
        host.fate = .lost(arrives: false)
        await panel.send("Pay the invoice")
        XCTAssertEqual(panel.field, "")
        XCTAssertEqual(panel.shown.note, QuietLostSend.words)
        host.drop()
        host.reconnect()
        await eventually("the words never came back: \(panel.shown)") { panel.field == "Pay the invoice" }
        XCTAssertEqual(panel.shown.problem, QuietLostSend.backWords)
        XCTAssertNil(panel.shown.question)
    }

    func testALostFirstMessageNeverMakesASecondSideChat() async {
        let panel = openQuick()
        panel.act(.pickSide(true))
        host.fate = .lost(arrives: false)
        await panel.send("Something else")
        XCTAssertEqual(panel.field, "")
        XCTAssertTrue(panel.shown.isSideMade)
        host.drop()
        host.reconnect()
        await eventually("the words never came back: \(panel.shown)") { panel.field == "Something else" }
        host.fate = .accepted
        await panel.pressReturn()
        XCTAssertEqual(host.sideChats, ["side-1"])
        XCTAssertEqual(host.sent.last, Sent(chat: "run2-side-1", words: "Something else"))
    }

    func testARefusedFirstMessageKeepsItsSideChatToo() async {
        let panel = openQuick()
        panel.act(.pickSide(true))
        host.fate = .refused
        await panel.send("Something else")
        XCTAssertEqual(panel.field, "Something else")
        host.fate = .accepted
        await panel.pressReturn()
        XCTAssertEqual(host.sideChats, ["side-1"])
    }

    // MARK: Bots

    func testABotThatIsGoneIsSaidAndTheMainOneIsThere() async {
        let panel = openQuick()
        panel.act(.pickBot("research"))
        host.bots["home"]?.removeAll { $0.id == "research" }
        await app.refreshBotRoster()
        panel.quick.push()
        XCTAssertEqual(panel.shown.bot, "default")
        XCTAssertEqual(panel.shown.problem?.contains("Atlas"), true)
    }

    private func takeAtlasChat() async {
        let index = host.bots["home"]!.firstIndex { $0.id == "research" }!
        host.bots["home"]![index].chat = nil
        await app.refreshBotRoster()
    }

    /// The main window makes a bot's chat as it opens the bot.
    func testABotsFirstMessageMakesItsMainChatAndLeavesTheOpenOne() async {
        await takeAtlasChat()
        let panel = openQuick()
        panel.act(.pickBot("research"))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(host.madeMain, [], "made by a message, not by a look")
        XCTAssertEqual(panel.shown.bot, "research")
        await panel.send("Hello, Atlas")
        XCTAssertEqual(host.madeMain, ["research"])
        XCTAssertEqual(host.sent, [Sent(chat: "run-first-research", words: "Hello, Atlas")])
        await panel.send("Again")
        XCTAssertEqual(host.madeMain, ["research"])
        XCTAssertEqual(host.sent.last?.chat, "run-first-research")
        assertMainWindowUntouched()
    }

    // MARK: The menu bar's window

    private func makeMenu() -> QuietMenuChat {
        QuietMenuChat(appState: { [app] in app! }, chats: chats,
                      pick: QuietPanelBotPick(key: "menu", defaults: makeScratchDefaults("QuietMenu")))
    }

    private func openMenu() async -> QuietMenuChat {
        let menu = makeMenu()
        menu.opened()
        await eventually("the main chat never came") { menu.chat != nil && !menu.isOpening }
        return menu
    }

    private func composer(_ menu: QuietMenuChat) throws -> QuietPanelComposer {
        menu.composer(for: try XCTUnwrap(menu.chat), at: try XCTUnwrap(menu.place))
    }

    private func send(_ words: String, from menu: QuietMenuChat) async throws -> Bool {
        try await composer(menu).submitComposer(
            text: words, attachments: [], context: nil, onBusy: nil, busyMode: nil, runsSlashCommands: true
        )
    }

    func testTheMenuWindowShowsItsBotsChatBesideTheOpenOne() async throws {
        let menu = await openMenu()
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat")
        menu.picked("research")
        XCTAssertNil(menu.chat, "no field under Atlas' name until Atlas' chat is there")
        await eventually("Atlas' chat never came") { menu.chat != nil }
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, atlas-chat")
        let went = try await send("Hello", from: menu)
        XCTAssertTrue(went)
        XCTAssertEqual(host.sent, [Sent(chat: "run-atlas-chat", words: "Hello")])
        assertMainWindowUntouched()
        menu.closed()
        XCTAssertEqual(menu.bot.bot, "research", "kept for the next time")
    }

    /// The window's own field, as it is drawn.
    private func field(of menu: QuietMenuChat) async throws -> () -> ReturnKeyTextView? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = try XCTUnwrap(scene.map { UIWindow(windowScene: $0) })
        window.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        window.rootViewController = UIHostingController(rootView: QuietMenuField(model: menu, appState: app))
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
            window.rootViewController = nil
        }
        func find(in view: UIView) -> ReturnKeyTextView? {
            (view as? ReturnKeyTextView) ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        await eventually("no field that takes text") { find(in: window)?.isEditable == true }
        return { find(in: window) }
    }

    func testWordsInTheMenuWindowsFieldStayThereThroughADrop() async throws {
        let menu = await openMenu()
        let field = try await field(of: menu)
        field()?.insertText("Half a thought")
        try await Task.sleep(for: .milliseconds(200))
        let before = menu.chat?.state, old = field()
        host.drop()
        try await Task.sleep(for: .milliseconds(100))
        host.reconnect()
        await eventually("never read again") { menu.chat != nil && menu.chat?.state !== before }
        // The field is made anew for the copy it listens to.
        await eventually("the same field still") { field() != nil && field() !== old }
        await eventually("the words went") { field()?.text == "Half a thought" && field()?.isEditable == true }
        let new = try XCTUnwrap(field())
        new.selectedRange = NSRange(location: new.text.utf16.count, length: 0)
        new.insertText(", and the rest")
        try await Task.sleep(for: .milliseconds(200))
        menu.picked("research")
        await eventually("Juniper's words under Atlas' name") { menu.chat != nil && field()?.text == "" }
        menu.picked("default")
        await eventually("they weren't kept") { field()?.text == "Half a thought, and the rest" }
    }

    func testAMenuMessageThatNeverCameIsBackInTheFieldItself() async throws {
        let menu = await openMenu()
        let field = try await field(of: menu)
        host.fate = .lost(arrives: false)
        _ = try await send("Pay the invoice", from: menu)
        XCTAssertTrue(menu.mayHaveGone)
        XCTAssertEqual(field()?.text, "")
        host.drop()
        host.reconnect(stillOpen: true)
        await eventually("the words never came back") { field()?.text == "Pay the invoice" }
        XCTAssertFalse(menu.mayHaveGone)
    }

    /// Its words are its own bot's, whichever bot the main window is on.
    func testTheMenuWindowsWordsDontFollowTheMainWindowsBot() async throws {
        let menu = await openMenu()
        let juniper = try composer(menu).composerDraftKeyOnScreen
        app.composerDraftStore.save(ComposerDraft(text: "For Juniper", attachments: []), for: juniper)
        app.activeProfile = "money"
        XCTAssertEqual(try composer(menu).composerDraftKeyOnScreen, juniper)
        XCTAssertEqual(app.composerDraftStore.peek(juniper).text, "For Juniper")
        app.activeProfile = "default"
        menu.picked("research")
        await eventually("Atlas' chat never came") { menu.chat != nil }
        let atlas = try composer(menu).composerDraftKeyOnScreen
        XCTAssertNotEqual(atlas, juniper)
        XCTAssertTrue(app.composerDraftStore.peek(atlas).isEmpty)
        // Nor are they the main window's own draft in that chat, or Quick Chat's.
        XCTAssertNotEqual(juniper, KeptComposerChat(try XCTUnwrap(menu.chat), appState: app).composerDraftKeyOnScreen)
        XCTAssertNotEqual(juniper, QuietPanelDraft.quick.key(app.quietPanelOwner("default")))
        XCTAssertTrue(juniper.isQuietPanel, "kept out of the drafts other devices share")
    }

    func testASwitchUnderWayHasNoFieldToSendFrom() async {
        host.heldChat = "atlas-chat"
        let menu = await openMenu()
        menu.picked("research")
        await eventually("Atlas' chat was never asked for") { !self.host.held.isEmpty }
        XCTAssertEqual(menu.place?.bot, "research")
        XCTAssertNil(menu.chat)
        menu.picked("default")
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat", "back at once, with its own chat")
        host.release()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat", "the late one doesn't take its place")
    }

    func testABotThatGoesWhileItsChatOpensGivesWay() async {
        host.heldChat = "atlas-chat"
        let menu = await openMenu()
        menu.picked("research")
        await eventually("Atlas' chat was never asked for") { !self.host.held.isEmpty }
        host.bots["home"]?.removeAll { $0.id == "research" }
        await app.refreshBotRoster()
        host.release()
        await eventually("it went on opening a bot that is gone") { !menu.isOpening && menu.chat != nil }
        XCTAssertEqual(menu.bot, .init(bot: "default", notice: .removed("Atlas")))
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, main-chat")
    }

    func testABotWithNoChatYetGetsOneInTheMenuWindow() async throws {
        await takeAtlasChat()
        let menu = await openMenu()
        menu.picked("research")
        await eventually("no chat was made") { menu.chat != nil }
        XCTAssertEqual(menu.bot, .init(bot: "research"))
        let went = try await send("Hello", from: menu)
        XCTAssertTrue(went)
        XCTAssertEqual(host.madeMain, ["research"])
        XCTAssertEqual(host.sent, [Sent(chat: "run-first-research", words: "Hello")])
        assertMainWindowUntouched()
    }

    func testTheMenuWindowsChatIsNotTheOtherHermes() async throws {
        let menu = await openMenu()
        await host.switchSite(to: "away")
        XCTAssertNil(menu.chat, "nothing to send from until the other's chat is here")
        await eventually("the other's chat never came") { menu.chat != nil }
        XCTAssertEqual(menu.chat?.state.messages.last?.content, "Here, away-main")
        _ = try await send("Hello", from: menu)
        XCTAssertEqual(host.sent, [Sent(site: "away", chat: "run-away-main", words: "Hello")])
    }

    func testAMenuMessageThatMayHaveGoneIsSaidAndNotOfferedAgain() async throws {
        let menu = await openMenu()
        host.fate = .lost(arrives: true)
        let keptOut = try await send("Pay the invoice", from: menu)
        XCTAssertTrue(keptOut, "the field gives its words up")
        XCTAssertTrue(menu.mayHaveGone)
        host.drop()
        host.reconnect()
        await eventually("the message was never found") { !menu.mayHaveGone }
        XCTAssertEqual(menu.chat?.state.composerRestoreRequests.count, 0)
    }

    func testAMenuMessageThatNeverCameIsBackInItsField() async throws {
        let menu = await openMenu()
        host.fate = .lost(arrives: false)
        _ = try await send("Pay the invoice", from: menu)
        XCTAssertTrue(menu.mayHaveGone)
        host.drop()
        host.reconnect()
        await eventually("the words never came back") { !menu.mayHaveGone }
        let request = try XCTUnwrap(menu.chat?.state.composerRestoreRequests.first)
        XCTAssertEqual(request.draft.text, "Pay the invoice")
        XCTAssertEqual(request.key, try composer(menu).composerDraftKeyOnScreen)
        XCTAssertEqual(menu.chat?.state.composerNotice, QuietLostSend.backWords)
    }

    /// The icon said "waiting" for an approval long answered.
    func testTheIconDoesntWaitForWhatWasAnswered() async {
        let menu = await openMenu()
        host.begin("main-chat")
        host.asksForOK("main-chat", "Delete x")
        XCTAssertEqual(menu.look(for: menu.chat), .waiting)
        menu.closed()
        host.drop()
        XCTAssertNotEqual(menu.look(for: menu.chat), .waiting)
        host.end("main-chat", "Deleted")
        host.reconnect()
        XCTAssertNotEqual(menu.look(for: menu.chat), .waiting)
        XCTAssertNotEqual(menu.look(for: menu.chat), .working)
    }

    func testTheMainChatOnScreenIsSharedNotReadAgain() async {
        app.activeSessionId = "main-chat"
        app.messages = [ChatMessage(id: "m-1", role: .assistant, content: "On screen", timestamp: "0")]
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
        let menu = await openMenu()
        menu.dropped([NSItemProvider(object: "x" as NSString)])
        let request = try XCTUnwrap(menu.chat?.state.composerDropRequest)
        XCTAssertNil(app.composerDropRequest, "not the main window's composer")
        XCTAssertTrue(try composer(menu).consumeComposerDropRequest(request.id))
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

    func testThePanelsAreNoChatWindows() async {
        let menu = await openMenu()
        XCTAssertNotNil(menu.chat)
        XCTAssertFalse(app.windowChatIDs.isEmpty)
        XCTAssertEqual(app.quietChatWindowCount, 0, "upstream lets so many windows be open")
    }
}
