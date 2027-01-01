import UIKit
import WebKit
import XCTest
@testable import Conduit

/// Whose word it is that a chat stands still (`QuietChatSettle`).
@MainActor
final class QuietChatSettleTests: XCTestCase {
    private final class Chat {}

    func testAChatThatGoesWhileItSettlesLeavesNothingHidden() {
        let settle = QuietChatSettle(), first = Chat()
        settle.set(true, by: first)
        XCTAssertTrue(settle.isSettling)
        settle.left(first)
        XCTAssertFalse(settle.isSettling, "the next chat can be an empty one, with nothing to settle")
    }

    func testTheOneThatLeavesDoesNotShowTheNextOneEarly() {
        let settle = QuietChatSettle(), first = Chat(), second = Chat()
        settle.set(true, by: first)
        settle.set(true, by: second)
        settle.left(first)
        XCTAssertTrue(settle.isSettling)
        settle.set(false, by: second)
        XCTAssertFalse(settle.isSettling)
    }
}

/// The chat a launch comes back to (`ChatResumeCoordinator`).
@MainActor
final class QuietForgottenChatTests: XCTestCase {
    func testAMainChatThatIsGoneFromTheHostIsNotComeBackTo() {
        let store = ChatResumeStore(defaults: makeScratchDefaults("QuietForgottenChatTests"))
        let coordinator = ChatResumeCoordinator(store: store)
        coordinator.rememberSession(.dashboard(profile: "work", sessionID: "main"), for: "work")
        XCTAssertNotNil(store.lastSession(for: "work"))
        coordinator.forgetSession(for: "work")
        XCTAssertNil(store.lastSession(for: "work"))
    }
}

/// Waiting for the connection, and for a message on its way.
@MainActor
final class QuietWaitsTests: XCTestCase {
    func testItAsksUntilThereIsAnAnswer() async {
        var asked = 0
        let yes = await QuietLongTurns.waits(every: .milliseconds(1), atMost: 50) {
            asked += 1
            return asked == 4 ? true : nil
        }
        XCTAssertTrue(yes)
        XCTAssertEqual(asked, 4)
    }

    func testItStopsAtANoAndAtItsLimit() async {
        var asked = 0
        let no = await QuietLongTurns.waits(every: .milliseconds(1), atMost: 50) { asked += 1; return false }
        XCTAssertFalse(no)
        XCTAssertEqual(asked, 1)
        let never = await QuietLongTurns.waits(every: .milliseconds(1), atMost: 3) { nil }
        XCTAssertFalse(never)
    }

    func testAQuitWaitsForAMessageOnItsWay() async {
        XCTAssertFalse(QuietSendsUnderWay.any)
        let first = QuietSendsUnderWay.begin(), second = QuietSendsUnderWay.begin()
        first()
        first()
        XCTAssertTrue(QuietSendsUnderWay.any, "one is still going, however often the other says it is over")
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            second()
        }
        await QuietSendsUnderWay.wait(limit: .seconds(5), every: .milliseconds(5)) { QuietSendsUnderWay.any }
        XCTAssertFalse(QuietSendsUnderWay.any)
    }

    func testAQuitNeverHangs() async {
        let began = ContinuousClock.now
        await QuietSendsUnderWay.wait(limit: .milliseconds(80), every: .milliseconds(5)) { true }
        XCTAssertLessThan(ContinuousClock.now - began, .seconds(3))
    }
}

/// Which drags over a Mac's window are the chat's (`QuietMacDropRule`).
@MainActor
final class QuietMacDropRuleTests: XCTestCase {
    private func inside(_ outer: UIView) -> UIView {
        let view = UIView()
        outer.addSubview(view)
        return view
    }

    func testAFileOverThePageIsTheChats() {
        XCTAssertTrue(QuietMacDropRule.chatTakes(over: UIView(), isOwnDrag: false))
        XCTAssertTrue(QuietMacDropRule.chatTakes(over: nil, isOwnDrag: false))
    }

    func testTheAppsOwnDragIsNot() {
        XCTAssertFalse(QuietMacDropRule.chatTakes(over: UIView(), isOwnDrag: true), "a pinned app on its way to another place")
    }

    func testAFieldAndAPagesOwnPlacesAreNot() {
        let field = UITextView(), page = WKWebView()
        XCTAssertFalse(QuietMacDropRule.chatTakes(over: inside(field), isOwnDrag: false))
        XCTAssertFalse(QuietMacDropRule.chatTakes(over: UITextField(), isOwnDrag: false))
        XCTAssertFalse(QuietMacDropRule.chatTakes(over: inside(page), isOwnDrag: false))
        field.isEditable = false
        XCTAssertTrue(QuietMacDropRule.chatTakes(over: inside(field), isOwnDrag: false), "words to read take nothing")
    }

    func testAPageInAMessageIsPartOfTheChat() {
        let list = TranscriptCollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        let page = WKWebView()
        list.addSubview(page)
        XCTAssertTrue(QuietMacDropRule.chatTakes(over: inside(page), isOwnDrag: false))
    }
}
