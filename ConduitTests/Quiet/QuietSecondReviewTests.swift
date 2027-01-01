import UIKit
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
