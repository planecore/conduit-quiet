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
        let owner = QuietKitOwner(dashboard: here, account: 2, bot: "a")
        var state = QuietKitQuick(bots: [.init(id: "a", name: "א", isUnread: true)], owner: owner, draft: "שלום, hello")
        state.files = [.init(id: "f", name: "a.png", picture: Data([1, 2]))]
        guard case .quick(let back)? = QuietKitWire.decode(QuietKitOrder.self, from: QuietKitWire.encode(QuietKitOrder.quick(state))) else {
            return XCTFail("the order was lost")
        }
        XCTAssertEqual(back, state)
        guard case .quick(let act, let whose)? = QuietKitWire.decode(
            QuietKitEvent.self, from: QuietKitWire.encode(QuietKitEvent.quick(.send("hi"), of: owner))
        ) else { return XCTFail("the event was lost") }
        XCTAssertEqual(act, .send("hi"))
        XCTAssertEqual(whose, owner)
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

    // MARK: Whose words

    func testTheFieldIsTheTypistsUntilItIsAnothers() {
        var words = QuietQuickWords()
        let one = QuietKitOwner(dashboard: here, bot: "default")
        XCTAssertEqual(words.take(.init(owner: one, draft: "kept")), "kept")
        XCTAssertNil(words.take(.init(owner: one, draft: "an echo of what is typed")))
        XCTAssertEqual(words.take(.init(owner: one, draft: "given back", draftRevision: 1)), "given back")
        for other in [QuietKitOwner(dashboard: elsewhere, bot: "default"), .init(dashboard: here, account: 1, bot: "default"),
                      .init(dashboard: here, bot: "research")] {
            var words = words
            XCTAssertEqual(words.take(.init(owner: other, draft: "", draftRevision: 1)), "")
            XCTAssertEqual(words.owner, other)
        }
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
        func read(_ rows: [ChatMessage], _ streaming: String, isRunning: Bool, waits: Bool = false) -> QuietQuickAnswer {
            .read(rows: rows, ask: QuietQuickAsk("Mine", in: Array(rows.prefix(2)), waits: waits), streaming: streaming, isRunning: isRunning)
        }
        XCTAssertEqual(read(rows, "still writing", isRunning: true), .init(text: "My answer"), "a later turn is no part of it")
        XCTAssertEqual(read(Array(rows.prefix(3)), "My ans", isRunning: true), .init(text: "My ans", isWorking: true))
        XCTAssertEqual(read(Array(rows.prefix(2)), "An old", isRunning: true), .init(isWorking: true),
                       "not another turn's reply, while it waits behind one")
        XCTAssertEqual(read(Array(rows.prefix(3)), "An old", isRunning: true, waits: true), .init(isWorking: true))
        XCTAssertEqual(read(Array(rows.prefix(2)), "", isRunning: false), .init(isMissing: true))
    }

    /// Read again from Hermes, every row has another id, and its number.
    func testTheSameWordsAreToldApartWhenTheChatIsReadAgain() {
        func stored(_ number: Int, _ role: MessageRole, _ text: String) -> ChatMessage {
            ChatMessage(id: "stored-\(number)", role: role, content: text, timestamp: "0", rowId: number)
        }
        let old = [stored(1, .user, "ok"), stored(2, .assistant, "Old")]
        let ask = QuietQuickAsk("ok", in: old)
        XCTAssertNil(ask.row(in: old))
        let after = old + [stored(3, .user, "ok, but later"), stored(4, .assistant, "Another"), stored(5, .user, "ok"), stored(6, .assistant, "New")]
        XCTAssertEqual(ask.row(in: after), 4)
        XCTAssertEqual(QuietQuickAnswer.read(rows: after, ask: ask, streaming: "", isRunning: false).text, "New")
        // One sent here a moment ago, which has no number until then.
        let live = old + [row("user-1", .user, "ok"), row("a-1", .assistant, "First")]
        let second = QuietQuickAsk("ok", in: live)
        let again = old + [stored(3, .user, "ok"), stored(4, .assistant, "First"), stored(5, .user, "ok"), stored(6, .assistant, "Second")]
        XCTAssertEqual(QuietQuickAnswer.read(rows: again, ask: second, streaming: "", isRunning: false).text, "Second")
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

    // MARK: A key typed with the cursor nowhere

    func testALetterADeadKeyAndASpaceWriteAndTheRestDont() {
        // The key's own number, and what it gives: "a", "ש" on the same key as
        // another letter, a space, a digit with Shift.
        for (usage, characters) in [(0x04, "a"), (0x04, "ש"), (0x2C, " "), (0x1E, "!")] {
            XCTAssertTrue(QuietMacKeys.writes(characters, usage: usage), characters)
        }
        // ⌥E and ⌥U wait for the next letter; the key beside Shift may too.
        for usage in [0x08, 0x18, 0x64] { XCTAssertTrue(QuietMacKeys.writes("", usage: usage)) }
        // Shift, Option, Caps Lock, F5.
        for usage in [0xE1, 0xE2, 0x39, 0x3E] { XCTAssertFalse(QuietMacKeys.writes("", usage: usage)) }
        // Return, Esc, Tab, an arrow.
        for (usage, characters) in [(0x28, "\r"), (0x29, "\u{1B}"), (0x2B, "\t"), (0x50, "\u{F702}")] {
            XCTAssertFalse(QuietMacKeys.writes(characters, usage: usage))
        }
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
