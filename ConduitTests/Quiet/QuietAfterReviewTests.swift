import XCTest
@testable import Conduit
/// A New Chat that never starts, and one that arrives (`QuietComingChat`).
@MainActor
final class QuietComingChatTests: XCTestCase {
    func testANewChatThatNeverStartedShowsTheChatLeftAtOnce() {
        let coming = QuietComingChat()
        coming.askKeyboard(over: "open")
        coming.begin(new: true)
        XCTAssertTrue(coming.isNew)
        XCTAssertTrue(coming.holdsField)
        // Hermes out of reach: upstream started nothing, the same chat is open.
        coming.startEnded(chat: "open")
        XCTAssertFalse(coming.isComing)
        XCTAssertFalse(coming.isNew)
        XCTAssertFalse(coming.holdsField)
    }

    func testTheNewChatsFieldIsHeldAMomentAfterItArrives() async {
        let coming = QuietComingChat()
        coming.askKeyboard(over: "open")
        coming.begin(new: true)
        // The shell sees the new chat, then the start ending.
        coming.arrived()
        coming.startEnded(chat: "new")
        XCTAssertFalse(coming.isNew)
        XCTAssertTrue(coming.holdsField, "the field is read for a moment yet")
        try? await Task.sleep(for: .milliseconds(900))
        XCTAssertFalse(coming.holdsField)
    }

    func testTheStartEndingFirstStillCountsAsArrived() {
        let coming = QuietComingChat()
        coming.askKeyboard(over: nil)
        coming.begin(new: true)
        coming.startEnded(chat: "new")
        XCTAssertFalse(coming.isNew)
        XCTAssertTrue(coming.holdsField)
    }

    func testItAsksWhatBecameOfAStartThatSaysNothing() async {
        let coming = QuietComingChat()
        var isUnderWay = true
        coming.askKeyboard(over: "open") { (isUnderWay, "open") }
        coming.begin(new: true)
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(coming.isNew, "still being made")
        // The switch to the other bot was refused, and nothing announced it.
        isUnderWay = false
        try? await Task.sleep(for: .milliseconds(900))
        XCTAssertFalse(coming.isNew)
        XCTAssertFalse(coming.holdsField)
    }

    func testAnotherChatPickedMeanwhileIsNotGivenUpOn() {
        let coming = QuietComingChat()
        coming.askKeyboard(over: "open")
        coming.dropKeyboardAsk()
        coming.begin()
        coming.startEnded(chat: "open")
        XCTAssertTrue(coming.isComing)
    }
}
