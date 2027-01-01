import XCTest
@testable import Conduit

/// Which page stays on screen when upstream uncovers a chat behind it
/// (`QuietUncoverRule`).
final class QuietPlaceGuardTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    // MARK: The page the person chose

    func testAnOpenAlreadyOnItsWayLandsUnderThePageChosenAfterIt() {
        var rule = QuietUncoverRule()
        // A bot switch is out; the person goes to the Feed.
        rule.went(toChat: false, openIsUnderWay: true, now: start)
        // The switch ends and opens the bot's chat in the same turn.
        XCTAssertFalse(rule.uncovered(openIsUnderWay: false, now: start.addingTimeInterval(1.4)))
        XCTAssertFalse(rule.chatShows)
    }

    func testARequestMadeAfterThePageWasChosenShowsTheChat() {
        var rule = QuietUncoverRule()
        rule.went(toChat: false, openIsUnderWay: false, now: start)
        // A notification's chat, tapped on the Feed.
        XCTAssertTrue(rule.uncovered(openIsUnderWay: true, now: start.addingTimeInterval(5)))
    }

    func testOnceWhatWasHeldHasLandedTheNextRequestShowsTheChat() {
        var rule = QuietUncoverRule()
        rule.went(toChat: false, openIsUnderWay: true, now: start)
        XCTAssertFalse(rule.uncovered(openIsUnderWay: false, now: start.addingTimeInterval(1)))
        XCTAssertTrue(rule.uncovered(openIsUnderWay: true, now: start.addingTimeInterval(3)))
    }

    func testAnOpenThatUncoversTwiceIsHeldUntilItEnds() {
        var rule = QuietUncoverRule()
        rule.went(toChat: false, openIsUnderWay: true, now: start)
        XCTAssertFalse(rule.uncovered(openIsUnderWay: true, now: start.addingTimeInterval(0.5)))
        XCTAssertFalse(rule.uncovered(openIsUnderWay: false, now: start.addingTimeInterval(1)))
    }

    func testItEndingWithoutAChatLetsGoOfTheHold() {
        var rule = QuietUncoverRule()
        rule.went(toChat: false, openIsUnderWay: true, now: start)
        rule.settle(openIsUnderWay: false, now: start.addingTimeInterval(1))
        XCTAssertNil(rule.heldSince)
        XCTAssertTrue(rule.uncovered(openIsUnderWay: true, now: start.addingTimeInterval(2)))
    }

    func testAnOpenThatNeverEndsHoldsNothingPastItsLimit() {
        var rule = QuietUncoverRule()
        rule.went(toChat: false, openIsUnderWay: true, now: start)
        XCTAssertTrue(rule.uncovered(openIsUnderWay: true, now: start.addingTimeInterval(QuietUncoverRule.longestHold + 1)))
    }

    func testGoingFromPageToPageKeepsWhatIsOnItsWayUnder() {
        var rule = QuietUncoverRule()
        rule.went(toChat: false, openIsUnderWay: true, now: start)
        rule.went(toChat: false, openIsUnderWay: true, now: start.addingTimeInterval(0.3))
        XCTAssertFalse(rule.uncovered(openIsUnderWay: false, now: start.addingTimeInterval(1)))
    }

    func testBackInTheChatNothingIsHeldAndNothingIsAsked() {
        var rule = QuietUncoverRule()
        rule.went(toChat: false, openIsUnderWay: true, now: start)
        rule.went(toChat: true, openIsUnderWay: true, now: start.addingTimeInterval(0.2))
        XCTAssertNil(rule.heldSince)
        // The chat shows already: there is nowhere to go.
        XCTAssertFalse(rule.uncovered(openIsUnderWay: false, now: start.addingTimeInterval(1)))
        XCTAssertTrue(rule.chatShows)
    }
}
