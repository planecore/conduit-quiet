import XCTest
@testable import Conduit

/// The Mac's hot key, where its panels stand, and what they keep: none of it
/// needs a Mac.
final class QuietMacPanelsTests: XCTestCase {
    // MARK: The hot key

    func testTheHotKeyIsOptionShiftSpaceUntilAnotherIsChosen() {
        let defaults = makeScratchDefaults("QuietHotKey")
        XCTAssertEqual(QuietHotKey.stored(in: defaults), .standard)
        XCTAssertEqual(QuietHotKey.standard.text(name: nil), "⌥⇧Space")
        let chosen = QuietHotKey(key: 40, modifiers: [.control, .command])
        QuietHotKey.store(chosen, in: defaults)
        XCTAssertEqual(QuietHotKey.stored(in: defaults), chosen)
        XCTAssertEqual(chosen.text(name: "k"), "⌃⌘K")
    }

    func testTurnedOffStaysOffAndComesBackAsItWas() {
        let defaults = makeScratchDefaults("QuietHotKey")
        let chosen = QuietHotKey(key: 40, modifiers: [.command, .shift])
        QuietHotKey.store(chosen, in: defaults)
        QuietHotKey.store(nil, in: defaults)
        XCTAssertNil(QuietHotKey.stored(in: defaults))
        XCTAssertEqual(QuietHotKey.last(in: defaults), chosen)
    }

    func testAKeyPeopleTypeIsNoHotKey() {
        XCTAssertFalse(QuietHotKey(key: 40, modifiers: []).isUsable)
        XCTAssertFalse(QuietHotKey(key: 40, modifiers: .shift).isUsable)
        XCTAssertFalse(QuietHotKey(key: 56, modifiers: .command).isUsable, "Shift by itself is no key")
        XCTAssertTrue(QuietHotKey(key: 96, modifiers: []).isUsable, "F5 may stand alone")
        XCTAssertTrue(QuietHotKey(key: 40, modifiers: .option).isUsable)
        XCTAssertFalse(QuietHotKey(key: 8, modifiers: .command).isUsable, "⌘C would be gone from every app")
        XCTAssertTrue(QuietHotKey(key: 96, modifiers: .command).isUsable)
    }

    func testAKeptHotKeyThatCantBeReadIsTheStandardOne() {
        for text in ["", "49", "49:", "x:6", "49:6:1", "49:99", "-3:8", "40:4"] { XCTAssertNil(QuietHotKey.parse(text), text) }
        XCTAssertEqual(QuietHotKey.parse("49:6"), .standard)
        let defaults = makeScratchDefaults("QuietHotKey")
        defaults.set("nonsense", forKey: QuietHotKey.storageKey)
        XCTAssertEqual(QuietHotKey.stored(in: defaults), .standard)
    }

    func testWhatCrossesToTheBundleComesBackTheSame() throws {
        var state = QuietKitQuick(bots: [.init(id: "a", name: "א", isUnread: true)], bot: "a", draft: "שלום, hello")
        state.files = [.init(id: "f", name: "a.png", picture: Data([1, 2]))]
        guard case .quick(let back)? = QuietKitWire.decode(QuietKitOrder.self, from: QuietKitWire.encode(QuietKitOrder.quick(state))) else {
            return XCTFail("the order was lost")
        }
        XCTAssertEqual(back, state)
        guard case .send(let words, let bot)? = QuietKitWire.decode(
            QuietKitEvent.self, from: QuietKitWire.encode(QuietKitEvent.send("hi", to: "a"))
        ) else { return XCTFail("the event was lost") }
        XCTAssertEqual([words, bot], ["hi", "a"])
    }

    // MARK: Where the panels stand

    private let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let left = CGRect(x: -1920, y: -98, width: 1920, height: 1080)
    private let above = CGRect(x: 200, y: 982, width: 1080, height: 1920)

    func testThePanelOpensOnTheDisplayWithThePointer() {
        let all = [main, left, above]
        XCTAssertEqual(QuietPanelPlacement.display(at: CGPoint(x: 700, y: 500), in: all), 0)
        XCTAssertEqual(QuietPanelPlacement.display(at: CGPoint(x: -5, y: 500), in: all), 1)
        XCTAssertEqual(QuietPanelPlacement.display(at: CGPoint(x: 600, y: 1500), in: all), 2)
        XCTAssertEqual(QuietPanelPlacement.display(at: CGPoint(x: 1400, y: 1000), in: all), 0, "off every display: the nearest")
        XCTAssertNil(QuietPanelPlacement.display(at: .zero, in: []))
    }

    func testQuickChatGrowsUpwardAlone() {
        for display in [main, left, above] {
            let short = QuietPanelPlacement.quick(height: 92, in: display)
            let tall = QuietPanelPlacement.quick(height: 560, in: display)
            XCTAssertEqual(short.minY, tall.minY, "what is typed doesn't move")
            XCTAssertEqual(short.minX, tall.minX)
            XCTAssertEqual(short.midX, display.midX, accuracy: 1)
            XCTAssertLessThan(short.maxY, display.minY + display.height / 3, "near the bottom")
            XCTAssertTrue(display.contains(tall))
        }
    }

    func testQuickChatStaysWholeOnASmallDisplay() {
        let small = CGRect(x: 0, y: 0, width: 600, height: 400)
        let frame = QuietPanelPlacement.quick(height: 2_000, in: small)
        XCTAssertTrue(small.contains(frame))
        XCTAssertEqual(frame.height, QuietPanelPlacement.quickMaximum(in: small))
    }

    func testTheMenuWindowIsWholeUnderItsIconWhereverThatIs() {
        for (display, x) in [(main, 1490.0), (main, 4.0), (left, -1900.0), (left, -20.0), (above, 700.0)] {
            let bar = CGRect(x: x, y: display.maxY - 30, width: 24, height: 24)
            let visible = CGRect(x: display.minX, y: display.minY, width: display.width, height: display.height - 33)
            let frame = QuietPanelPlacement.menu(size: QuietPanelPlacement.menuSize, under: bar, in: visible)
            XCTAssertTrue(visible.contains(frame), "\(frame) in \(visible)")
            XCTAssertLessThan(frame.maxY, bar.minY)
            XCTAssertEqual(frame.size, QuietPanelPlacement.menuSize)
        }
        let bar = CGRect(x: 300, y: 370, width: 24, height: 24)
        let small = CGRect(x: 0, y: 0, width: 600, height: 367)
        XCTAssertTrue(small.contains(QuietPanelPlacement.menu(size: CGSize(width: 900, height: 900), under: bar, in: small)))
    }

    // MARK: Which bot

    private let here = UUID(), elsewhere = UUID()

    private func shown(_ choice: QuietPanelBot.Choice?, roster: [String]? = ["default", "research"], failed: Set<String> = []) -> QuietPanelBot {
        .shown(choice: choice, dashboard: here, roster: roster, main: "default", failed: failed)
    }

    func testAPanelIsWithTheMainBotUntilAnotherIsPicked() {
        XCTAssertEqual(shown(nil), .init(bot: "default"))
        XCTAssertEqual(shown(.init(dashboard: here, bot: "research", name: "Atlas")), .init(bot: "research"))
        XCTAssertEqual(shown(.init(dashboard: elsewhere, bot: "research", name: "Atlas")), .init(bot: "default"),
                       "another Hermes can have a bot by the same name")
        XCTAssertEqual(QuietPanelBot.main(defaultBot: "default", inUse: "research"), "default")
        XCTAssertEqual(QuietPanelBot.main(defaultBot: nil, inUse: "research"), "research")
    }

    func testABotThatIsGoneGivesWayToTheMainOneAndSaysSo() {
        let choice = QuietPanelBot.Choice(dashboard: here, bot: "research", name: "Atlas")
        XCTAssertEqual(shown(choice, roster: ["default"]), .init(bot: "default", notice: .removed("Atlas")))
        XCTAssertEqual(shown(choice, failed: ["research"]), .init(bot: "default", notice: .unreachable("Atlas")))
        XCTAssertEqual(shown(choice, roster: nil), .init(bot: "research"), "no list yet says nothing about it")
    }

    func testAPickIsKeptForItsOwnPanel() {
        let defaults = makeScratchDefaults("QuietPanelBot")
        let choice = QuietPanelBot.Choice(dashboard: here, bot: "research", name: "Atlas")
        QuietPanelBot.store(choice, "menu", in: defaults)
        XCTAssertEqual(QuietPanelBot.stored("menu", in: defaults), choice)
        XCTAssertNil(QuietPanelBot.stored("quick", in: defaults))
    }

    // MARK: Unsent words

    func testUnsentWordsStayWithTheirBotAcrossLaunches() {
        let defaults = makeScratchDefaults("QuietDrafts")
        var drafts = QuietQuickDrafts.stored(in: defaults)
        let one = QuietQuickDrafts.key(here, "default"), two = QuietQuickDrafts.key(here, "Research")
        drafts.keep("for the first", for: one)
        drafts.keep("for the second", for: two)
        drafts.store(in: defaults)
        let back = QuietQuickDrafts.stored(in: defaults)
        XCTAssertEqual(back.text(one), "for the first")
        XCTAssertEqual(back.text(QuietQuickDrafts.key(here, "research")), "for the second")
        XCTAssertEqual(back.text(QuietQuickDrafts.key(elsewhere, "default")), "")
    }

    func testAMessageThatDidntGoComesBackOverWhatWasTypedSince() {
        var drafts = QuietQuickDrafts()
        drafts.giveBack("first", to: "k")
        XCTAssertEqual(drafts.text("k"), "first")
        drafts.keep("second", for: "k")
        drafts.giveBack("first", to: "k")
        XCTAssertEqual(drafts.text("k"), "first\nsecond")
    }

    // MARK: The answer

    private func row(_ id: String, _ role: MessageRole, _ text: String) -> ChatMessage {
        ChatMessage(id: id, role: role, content: text, timestamp: "0")
    }

    func testTheAnswerIsItsOwnQuestionsAlone() {
        let rows = [
            row("1", .user, "Before"), row("2", .assistant, "An old answer"),
            row("3", .user, "Mine"), row("4", .assistant, "My answer"),
            row("5", .user, "From the phone"), row("6", .assistant, "Another answer"),
        ]
        let mine = QuietQuickAnswer.read(rows: rows, question: "Mine", streaming: "still writing", isRunning: true)
        XCTAssertEqual(mine, .init(text: "My answer"), "a later turn is no part of it")
        let last = QuietQuickAnswer.read(rows: Array(rows.prefix(3)), question: "Mine", streaming: "My ans", isRunning: true)
        XCTAssertEqual(last, .init(text: "My ans", isWorking: true))
        let waiting = QuietQuickAnswer.read(rows: Array(rows.prefix(2)), question: "Mine", streaming: "An old", isRunning: true)
        XCTAssertEqual(waiting, .init(isWorking: true), "not another turn's reply, while it waits behind one")
    }

    func testWhatOnlyTheChatDrawsIsLeftToTheChat() {
        let (words, more) = QuietQuickAnswer.shown("Here it is:\nMEDIA:/home/a/b.png\nDone.")
        XCTAssertEqual(words, "Here it is:\nDone.")
        XCTAssertTrue(more)
        XCTAssertFalse(QuietQuickAnswer.shown("```\nMEDIA: in code\n```").more)
        let page = QuietQuickAnswer.shown("A page:\n<div>\n\n<p>x</p></div>")
        XCTAssertEqual(page.words, "A page:")
        XCTAssertTrue(page.more)
    }

    // MARK: The menu window's rows

    func testStepsBetweenMessagesAreOneLine() {
        func tool(_ id: String) -> ChatMessage {
            ChatMessage(id: id, role: .tool, content: "", timestamp: "0",
                        tool: ToolActivity(id: id, name: "terminal", input: "{}", output: "", status: .complete))
        }
        let rows = [row("1", .user, "Go"), row("2", .reasoning, "Hm"), tool("3"), tool("4"), row("5", .assistant, "Done"), tool("6")]
        XCTAssertEqual(QuietMenuRows.items(rows).map(\.id), ["1", "work-2", "5", "work-6"])
        XCTAssertEqual(QuietMenuRows.items(rows, showsBoard: { $0.id == "4" }).map(\.id), ["1", "work-2", "4", "5", "work-6"])
        XCTAssertEqual(QuietMenuRows.items(rows, hidden: ["6"]).map(\.id), ["1", "work-2", "5"])
    }

    // MARK: What a chat waits for

    @MainActor
    func testAnApprovalIsKnownByItsChatUntilTheTurnGoesOn() {
        let waits = QuietChatWaits()
        let approval = ApprovalActivity(sessionId: "a", requestId: "r", command: "rm x", description: "Delete x", choices: ["once"],
                                        allowPermanent: false, smartDenied: false, status: .pending)
        waits.note(.approval(sessionId: "a", activity: approval))
        XCTAssertEqual(waits.wait(in: ["a", "z"]), .approval("Delete x"))
        XCTAssertNil(waits.wait(in: ["b"]))
        waits.note(.messageDelta(sessionId: "b", text: "x"))
        XCTAssertNotNil(waits.wait(in: ["a"]), "another chat's words")
        waits.note(.messageDelta(sessionId: "a", text: "x"))
        XCTAssertNil(waits.wait(in: ["a"]))
    }
}
