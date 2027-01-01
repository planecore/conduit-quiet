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
