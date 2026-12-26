import XCTest
@testable import Conduit

final class QuietChatPickTests: XCTestCase {
    private func content(open: String?) -> QuietSidebarContent {
        var content = QuietSidebarContent()
        content.sideChats = ["a", "b"].map {
            .init(id: $0, title: $0, isUnread: false, isPinned: false, isOpen: $0 == open)
        }
        content.mainChatIsOpen = open == nil
        return content
    }

    func testAPickMovesTheHighlightAtOnce() {
        let picked = content(open: "a").opened(.side("b"))
        XCTAssertEqual(picked.sideChats.filter(\.isOpen).map(\.id), ["b"])
        XCTAssertFalse(picked.mainChatIsOpen)
        XCTAssertEqual(picked.openChat, .side("b"))
    }

    func testTheMainChatLeavesNoSideChatOpen() {
        let picked = content(open: "a").opened(.main)
        XCTAssertTrue(picked.mainChatIsOpen)
        XCTAssertFalse(picked.sideChats.contains(where: \.isOpen))
        XCTAssertEqual(picked.openChat, .main)
    }

    @MainActor
    func testACopyOlderThanTheChatIsReadAgain() {
        XCTAssertTrue(QuietReadAhead.isCurrent(copySavedAt: Date(timeIntervalSince1970: 2_000), lastActivity: 1_000))
        XCTAssertFalse(QuietReadAhead.isCurrent(copySavedAt: Date(timeIntervalSince1970: 1_000), lastActivity: 2_000))
        // Saved within the clocks' slack, it may miss the end.
        XCTAssertFalse(QuietReadAhead.isCurrent(copySavedAt: Date(timeIntervalSince1970: 1_010), lastActivity: 1_000))
    }
}
