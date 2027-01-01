import XCTest
@testable import Conduit

/// Where a sent message stops under the header (`TranscriptScroller`).
final class QuietSentMessageStopTests: XCTestCase {
    private let gap: CGFloat = 26

    func testAMessageThatFitsTheScreenStopsByItsHead() {
        // A picture, or a dozen lines, on a phone with 440 pt of room: it
        // stopped by its foot at mid-screen, its start under the bot's face.
        XCTAssertTrue(TranscriptScroller.quietStopsByItsHead(messageHeight: 312, visibleHeight: 440, topGap: gap))
        XCTAssertTrue(TranscriptScroller.quietStopsByItsHead(messageHeight: 40, visibleHeight: 440, topGap: gap))
    }

    func testOneThatLeavesNoRoomForTheReplyStopsByItsFoot() {
        XCTAssertFalse(TranscriptScroller.quietStopsByItsHead(messageHeight: 400, visibleHeight: 440, topGap: gap))
        XCTAssertFalse(TranscriptScroller.quietStopsByItsHead(messageHeight: 2_000, visibleHeight: 440, topGap: gap))
    }

    func testTheReplysFirstLinesStayInSight() {
        let tallest = 440 - gap - TranscriptScroller.quietReplyRoom
        XCTAssertTrue(TranscriptScroller.quietStopsByItsHead(messageHeight: tallest, visibleHeight: 440, topGap: gap))
        XCTAssertFalse(TranscriptScroller.quietStopsByItsHead(messageHeight: tallest + 1, visibleHeight: 440, topGap: gap))
    }

    func testAPhonesStopClearsTheFadeUnderTheNamesSecondLine() {
        // The second line grows 18 pt over the chat from 8 pt above the
        // header's foot, and the veil fades out under it.
        XCTAssertGreaterThanOrEqual(TranscriptScroller.quietPhoneTopGap, 18 - QuietHeaderVeil.foot + QuietHeaderVeil.fade)
    }
}

/// The bot's face beside a navigation bar's buttons (`QuietClearsBarItems`).
final class QuietFaceBesideBarButtonsTests: XCTestCase {
    func testTheFaceStaysInTheMiddleWhileTheButtonsAreClearOfIt() {
        // An open Duo held upright, no Live Activity: the call button at 440.
        XCTAssertEqual(QuietClearsBarItems.shift(middle: 335, buttonsStart: 440), 0)
    }

    func testAButtonPushedOntoItMovesItAside() {
        // One Live Activity moved the call button to 359: the face's edge was at 369.
        XCTAssertEqual(QuietClearsBarItems.shift(middle: 335, buttonsStart: 359), -20)
    }

    func testItNeverLeavesTheScreen() {
        XCTAssertEqual(QuietClearsBarItems.shift(middle: 100, buttonsStart: 20), -56)
        XCTAssertEqual(QuietClearsBarItems.shift(middle: 30, buttonsStart: 20), 0)
    }
}
