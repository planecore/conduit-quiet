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
        XCTAssertEqual(Array(QuietCardAnswers.of([first, again, said("Order it · Clay")]).keys), ["b2"])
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

    func testAFailedTapSaysSoUntilTheNextTry() {
        let taps = QuietCardTaps()
        taps.failed("a")
        XCTAssertEqual(taps.failed, ["a"])
        taps.began("a")
        XCTAssertEqual(taps.failed, [])
        taps.sent("a")
        XCTAssertEqual(taps.held, ["a"], "a second tap has nothing to press")
    }

    func testASecondTapOnChooseSendsNothing() {
        let taps = QuietCardTaps()
        var sent: [String] = []
        taps.once("ferries") { sent.append("Morning") }
        taps.once("ferries") { sent.append("Morning") }
        taps.once("ferries") { sent.append("Evening") }
        taps.once("kilns") { sent.append("Gas") }
        XCTAssertEqual(sent, ["Morning", "Gas"])
    }

    func testTheRecommendedChoiceIsNamedWithoutItsMark() {
        XCTAssertTrue(HermesCallWaiting.isRecommended("The celadon (Recommended)"))
        XCTAssertEqual(HermesCallWaiting.strippingRecommended("The celadon (Recommended)"), "The celadon")
    }
}
