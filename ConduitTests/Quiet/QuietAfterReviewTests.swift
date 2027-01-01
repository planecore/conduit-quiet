import XCTest
@testable import Conduit
/// How long Quiet waits before asking after Hermes again (`QuietReconnectPace`).
final class QuietReconnectPaceTests: XCTestCase {
    func testLookingGrowsSlowerUpToHalfAMinute() {
        var pace = QuietReconnectPace()
        XCTAssertEqual(pace.pause, 5)
        pace.foundNothing()
        XCTAssertEqual(pace.pause, 7.5)
        for _ in 0..<10 { pace.foundNothing() }
        XCTAssertEqual(pace.pause, QuietReconnectPace.slowestLook)
    }

    func testATryThatFailedWaitsLongerEachTimeUpToFiveMinutes() {
        var pace = QuietReconnectPace()
        // Something answers and Hermes isn't behind it: not five seconds again.
        pace.tryFailed()
        XCTAssertEqual(pace.pause, 60)
        pace.tryFailed()
        XCTAssertEqual(pace.pause, 120)
        for _ in 0..<5 { pace.tryFailed() }
        XCTAssertEqual(pace.pause, QuietReconnectPace.slowestTry)
    }

    func testTheWaitIsKeptWhileNothingAnswersBetweenTries() {
        var pace = QuietReconnectPace()
        pace.tryFailed()
        pace.tryFailed()
        pace.foundNothing()
        XCTAssertEqual(pace.pause, 120)
    }

    func testOnlyAConnectionStartsItOver() {
        var pace = QuietReconnectPace()
        pace.tryFailed()
        pace.connected()
        XCTAssertEqual(pace, QuietReconnectPace())
    }

    func testAGatewaysNothingBehindMeIsNoAnswer() {
        for status in [200, 204, 301, 302, 401, 403, 404, 405] { XCTAssertTrue(QuietReconnectPace.isAnswer(status: status), "\(status)") }
        for status in [500, 502, 503, 504, 521, 522, 523, 530] { XCTAssertFalse(QuietReconnectPace.isAnswer(status: status), "\(status)") }
    }

    func testSignInIsLeftOutOnlyWhenTheWayToHermesIsAllThatIsWrong() {
        for failure in [ConnectionFailure.hostNotFound, .unreachable, .connectionRefused, .timedOut, .offline, .localNetworkDenied] {
            XCTAssertTrue(AppState.quietIsOnlyOutOfReach(failure), "\(failure)")
        }
        // Refused by what stands in front of Hermes, or answered by something else.
        for failure in [ConnectionFailure.accessDenied, .dashboardUnavailable, .unexpectedServerResponse, .loginRequired, .unknown] {
            XCTAssertFalse(AppState.quietIsOnlyOutOfReach(failure), "\(failure)")
        }
        XCTAssertFalse(AppState.quietIsOnlyOutOfReach(nil))
    }
}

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
