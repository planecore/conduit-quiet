import SwiftUI
import XCTest
@testable import Conduit

@MainActor
final class QuietCardTests: XCTestCase {
    private var before: Any?

    override func setUp() {
        super.setUp()
        before = UserDefaults.standard.object(forKey: QuietPreference.key)
        UserDefaults.standard.set(true, forKey: QuietPreference.key)
    }

    override func tearDown() {
        UserDefaults.standard.set(before, forKey: QuietPreference.key)
        super.tearDown()
    }

    private func composed(_ title: String, _ actions: [[String: Any]], code: Bool = false) -> [String: Any] {
        var card: [String: Any] = ["type": "composed", "title": title, "sections": [["items": [["kind": "text", "text": "x"]]]], "actions": actions]
        if code { card["state"] = ["a": 1] }
        return card
    }

    private let yesNo: [[String: Any]] = [
        ["label": "Order it", "action": "tap", "id": "order", "style": "primary"], ["label": "Not now", "action": "send", "target": "Leave the clay"],
    ]
    private let ferries: [String: Any] = [
        "type": "comparison", "title": "Ferries", "options": [["name": "Morning", "recommended": true], ["name": "Evening"], ["name": "/night"]],
    ]

    private func board(_ id: String, _ cards: [[String: Any]]) throws -> ChatMessage {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: ["ok": true, "cards": cards]), as: UTF8.self)
        return ChatMessage(id: id, role: .tool, content: "", timestamp: "", tool: ToolActivity(
            id: "\(id)-\(UUID().uuidString)", name: RichCard.toolName, input: "{}", output: text, status: .complete
        ))
    }

    private func said(_ text: String) -> ChatMessage { ChatMessage(id: UUID().uuidString, role: .user, content: text, timestamp: "") }

    private func cards(_ row: ChatMessage) throws -> [RichCard] { try XCTUnwrap(row.tool.flatMap { RichBoard.board(for: $0) }).cards }

    func testTheChatSaysWhatWasAnswered() throws {
        let row = try board("b1", [composed("Clay", yesNo), ferries])
        let cards = try cards(row)
        XCTAssertEqual(QuietCardAnswers.of([row]), [:])
        XCTAssertEqual(QuietCardAnswers.of([row, said("What does it cost?")]), [:])
        XCTAssertEqual(QuietCardAnswers.of([row, said("Order it · Clay\n")]), ["b1": [cards[0].normalizedJSON: "Order it"]])
        XCTAssertEqual(
            QuietCardAnswers.of([row, said("Morning · Ferries"), said("Order it · Clay"), said("Leave the clay")]),
            ["b1": [cards[0].normalizedJSON: "Not now", cards[1].normalizedJSON: "Morning"]], "the last one counts"
        )
    }

    func testAnAnswerIsToTheCardAboveIt() throws {
        let first = try board("b1", [composed("Clay", yesNo)]), again = try board("b2", [composed("Clay", yesNo)])
        XCTAssertEqual(QuietCardAnswers.of([said("Order it · Clay"), first]), [:], "said before the card")
        XCTAssertEqual(Array(QuietCardAnswers.of([first, said("Order it · Clay"), again]).keys), ["b1"])
        XCTAssertEqual(QuietCardAnswers.of([first, again, said("Order it · Clay")]), [:], "it may be to either")
        XCTAssertEqual(Set(QuietCardAnswers.of([first, said("Order it · Clay"), again, said("Order it · Clay")]).keys), ["b1", "b2"], "the first had that already")
    }

    /// "Yes" says nothing of what it is a yes to.
    func testWordsThatDontNameTheirCardAnswerItOnlyAtOnce() throws {
        let actions: [[String: Any]] = [["label": "Yes", "action": "send", "target": "Yes"], ["label": "No", "action": "send", "target": "No"]]
        let row = try board("b1", [composed("Delete the old backups?", actions)])
        let hers = ChatMessage(id: "a", role: .assistant, content: "Rain. Shall I remind you of the umbrella?", timestamp: "")
        XCTAssertEqual(QuietCardAnswers.of([row, said("Never mind. What's the weather?"), hers, said("Yes")]), [:])
        XCTAssertEqual(QuietCardAnswers.of([row, hers, said("Yes")])["b1"]?.values.first, "Yes", "the next thing said is to the card")
        XCTAssertEqual(QuietCardAnswers.of([row, said("Yes"), hers, said("No")])["b1"]?.values.first, "Yes")
        let named = try board("b2", [composed("Delete the old backups?", [["label": "Keep", "action": "send", "target": "Keep the backups"]] + actions)])
        XCTAssertEqual(QuietCardAnswers.of([named, said("How many are there?"), said("Keep the backups")])["b2"]?.values.first, "Keep")
    }

    func testWithQuietOffNothingIsRead() throws {
        UserDefaults.standard.set(false, forKey: QuietPreference.key)
        XCTAssertEqual(QuietCardAnswers.of([try board("b1", [composed("Clay", yesNo)]), said("Order it · Clay")]), [:])
    }

    func testOnlyADecisionFolds() throws {
        func folds(_ card: [String: Any]) throws -> Bool { QuietCardAnswers.folds(try XCTUnwrap(cards(board("b", [card])).first)) }
        XCTAssertTrue(try folds(composed("Clay", yesNo)))
        XCTAssertTrue(try folds(ferries))
        XCTAssertFalse(try folds(composed("Recipe", [["label": "Shopping list", "action": "send", "target": "Make a shopping list"]])))
        XCTAssertFalse(try folds(composed("Link", [["label": "Open", "action": "open", "target": "https://example.com"]])))
        XCTAssertFalse(try folds(["type": "stats", "stats": [["label": "a", "value": "1"]], "actions": yesNo]))
    }

    func testAnOptionThatWouldBeACommandCantBeChosen() throws {
        let card = try XCTUnwrap(cards(board("b", [ferries])).first)
        XCTAssertEqual(card.options.map { QuietCardAnswers.choice($0, in: card) }, ["Morning · Ferries", "Evening · Ferries", nil])
    }

    func testACardOfWordsReadsFromTheSideItsTitleDoes() throws {
        func side(_ card: [String: Any]) throws -> LayoutDirection? { QuietCardAnswers.side(try XCTUnwrap(cards(board("b", [card])).first)) }
        XCTAssertEqual(try side(composed("חימר", yesNo)), .rightToLeft)
        XCTAssertEqual(try side(composed("Clay", yesNo)), .leftToRight)
        XCTAssertNil(try side(composed("2027", yesNo)))
        XCTAssertNil(try side(["type": "chart", "title": "חימר", "chart": ["kind": "bar", "labels": ["a"], "series": [["name": "b", "values": [1]]]] as [String: Any]]))
    }

    private var twoYeses: [ChatMessage] {
        get throws {
            let actions: [[String: Any]] = [["label": "Yes", "action": "send", "target": "Yes"], ["label": "No", "action": "send", "target": "No"]]
            return [try board("b1", [composed("Delete the old backups?", actions)]), try board("b2", [composed("Water the plants?", actions)])]
        }
    }

    /// Two cards that can say the same: the device that was tapped knows
    /// whose answer it was, and another leaves both open.
    func testWordsTwoCardsShareAnswerTheOneThatWasTapped() throws {
        let defaults = makeScratchDefaults("QuietCardTests")
        let taps = QuietCardTaps(defaults: defaults), rows = try twoYeses
        let first = try cards(rows[0])[0], second = try cards(rows[1])[0]
        XCTAssertEqual(QuietCardAnswers.of(rows + [said("Yes")], told: []), [:], "the chat can't tell")
        XCTAssertEqual(QuietCardAnswers.of([rows[0], said("Later"), rows[1], said("Yes")], told: []), [:], "nor here: the first is still open")

        let tap = try XCTUnwrap(QuietCardAnswers.Tap("Yes", on: first, row: "b1", in: rows))
        XCTAssertTrue(taps.begins("first", on: "card 1", tap))
        let answered = rows + [said("Yes")]
        XCTAssertEqual(QuietCardAnswers.of(answered, told: taps.told), ["b1": [first.normalizedJSON: "Yes"]])
        // The second's own answer, and after both, a word that is nobody's.
        let next = try XCTUnwrap(QuietCardAnswers.Tap("Yes", on: second, row: "b2", in: answered))
        XCTAssertTrue(taps.begins("second", on: "card 2", next))
        let both = ["b1": [first.normalizedJSON: "Yes"], "b2": [second.normalizedJSON: "Yes"]]
        XCTAssertEqual(QuietCardAnswers.of(answered + [said("Yes")], told: taps.told), both)
        XCTAssertEqual(QuietCardAnswers.of(answered + [said("Yes"), said("No")], told: taps.told), both)

        // After a relaunch, with the rows as Hermes gives them back.
        let again = QuietCardTaps(defaults: defaults)
        let read = zip(answered, ["12-tool-0", "15-tool-0", "20"]).map { row, id in
            ChatMessage(id: id, role: row.role, content: row.content, timestamp: "", tool: row.tool)
        }
        XCTAssertEqual(QuietCardAnswers.of(read, told: again.told), ["12-tool-0": [first.normalizedJSON: "Yes"]])
        let kept = String(decoding: try XCTUnwrap(defaults.data(forKey: QuietCardTaps.toldKey)), as: UTF8.self)
        XCTAssertFalse(kept.contains("Yes") || kept.contains("backups"), "nothing of the chat is kept beside it")
    }

    func testATapThatDidntArriveAnswersNothing() throws {
        let taps = QuietCardTaps(defaults: makeScratchDefaults("QuietCardTests")), rows = try twoYeses
        let tap = try XCTUnwrap(QuietCardAnswers.Tap("Yes", on: try cards(rows[0])[0], row: "b1", in: rows))
        XCTAssertTrue(taps.begins("yes", on: "card", tap))
        taps.failed("yes", on: "card", tap)
        XCTAssertEqual(QuietCardAnswers.of(rows + [said("Yes")], told: taps.told), [:])
    }

    func testAFailedTapSaysSoUntilTheNextTry() {
        let taps = QuietCardTaps(defaults: makeScratchDefaults("QuietCardTests"))
        XCTAssertTrue(taps.begins("yes", on: "card"))
        taps.failed("yes", on: "card")
        XCTAssertEqual(taps.failed, ["yes"])
        XCTAssertEqual(taps.held, [], "it can be tried again at once")
        XCTAssertTrue(taps.begins("yes", on: "card"))
        XCTAssertEqual(taps.failed, [])
        XCTAssertEqual(taps.held, ["yes", "card"])
    }

    /// Two taps in one turn, before the buttons are drawn as off.
    func testACardSendsOneAnswerAtATime() {
        let taps = QuietCardTaps(defaults: makeScratchDefaults("QuietCardTests"))
        XCTAssertTrue(taps.begins("yes", on: "card"))
        XCTAssertFalse(taps.begins("yes", on: "card"), "the same button")
        XCTAssertFalse(taps.begins("no", on: "card"), "and the one beside it")
        XCTAssertTrue(taps.begins("yes", on: "another"))
    }

    func testAnOlderHoldDoesntFreeANewerTap() async throws {
        let taps = QuietCardTaps(defaults: makeScratchDefaults("QuietCardTests"), hold: .milliseconds(400))
        XCTAssertTrue(taps.begins("yes", on: "card"))
        try await Task.sleep(for: .milliseconds(250))
        taps.failed("yes", on: "card")
        XCTAssertTrue(taps.begins("yes", on: "card"))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(taps.begins("yes", on: "card"))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(taps.begins("yes", on: "card"))
    }

    /// The buttons of a card in the chat ask before they send: with the taps
    /// gone through `begins`, and the chat's rows to know the answer by.
    func testEveryWayToAnswerACardIsHeld() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let buttons = try String(contentsOf: root.appending(path: "Conduit/Cards/RichComposedCardViews.swift"), encoding: .utf8)
        let perform = try XCTUnwrap(buttons.range(of: "private func perform(_ button: RichButton)")).upperBound
        for (begins, sends) in [("quietCardRow?.tap(target, on: card)) else { return }", "context.send(target)"), ("on: quietCard, quietTap) else { return }", "try await tap(body, message)")] {
            let guarded = try XCTUnwrap(buttons.range(of: begins, range: perform..<buttons.endIndex), begins)
            XCTAssertNotNil(buttons.range(of: sends, range: guarded.upperBound..<buttons.endIndex), sends)
            XCTAssertNil(buttons.range(of: sends, range: perform..<guarded.lowerBound), sends)
        }
    }

    func testTheRecommendedChoiceIsNamedWithoutItsMark() {
        XCTAssertTrue(HermesCallWaiting.isRecommended("The celadon (Recommended)"))
        XCTAssertEqual(HermesCallWaiting.strippingRecommended("The celadon (Recommended)"), "The celadon")
    }
}
