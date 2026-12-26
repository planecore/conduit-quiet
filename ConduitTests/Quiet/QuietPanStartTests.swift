import XCTest
@testable import Conduit

final class QuietPanStartTests: XCTestCase {
    private let start = QuietPanStart(began: 10)

    func testASidewaysSwipeOpensAndAScrollDoesNot() {
        XCTAssertTrue(start.opens(CGPoint(x: 30, y: 6), at: 10.1, isRightToLeft: false))
        XCTAssertFalse(start.opens(CGPoint(x: 3, y: 30), at: 10.1, isRightToLeft: false))
        XCTAssertFalse(start.opens(CGPoint(x: 30, y: -22), at: 10.1, isRightToLeft: false), "a slanted scroll")
        XCTAssertFalse(start.opens(CGPoint(x: -30, y: 0), at: 10.1, isRightToLeft: false), "the other way")
        XCTAssertFalse(start.opens(CGPoint(x: 14, y: 0), at: 10.1, isRightToLeft: false), "a thumb that slipped")
    }

    func testItWaitsForAShortMoveAndLeavesAScrollAtOnce() {
        XCTAssertEqual(QuietPanStart.verdict(CGPoint(x: 5, y: 5), isRightToLeft: false), .wait)
        XCTAssertEqual(QuietPanStart.verdict(CGPoint(x: 16, y: 2), isRightToLeft: false), .wait)
        XCTAssertEqual(QuietPanStart.verdict(CGPoint(x: 2, y: 9), isRightToLeft: false), .notOurs)
        XCTAssertEqual(QuietPanStart.verdict(CGPoint(x: -9, y: 0), isRightToLeft: false), .notOurs)
    }

    func testItOpensFromTheOtherSideInARightToLeftLayout() {
        XCTAssertTrue(start.opens(CGPoint(x: -30, y: 6), at: 10.1, isRightToLeft: true))
        XCTAssertFalse(start.opens(CGPoint(x: 30, y: 6), at: 10.1, isRightToLeft: true))
    }

    func testAHoldThenAMoveIsNotASwipe() {
        XCTAssertFalse(start.opens(CGPoint(x: 30, y: 0), at: 10.6, isRightToLeft: false))
    }

    func testLetGoOfItOpensAfterAFlickOrFarEnough() {
        XCTAssertTrue(QuietPanStart.staysOpen(after: 40, velocity: 900, width: 300))
        XCTAssertFalse(QuietPanStart.staysOpen(after: 40, velocity: 350, width: 300), "a nudge")
        XCTAssertTrue(QuietPanStart.staysOpen(after: 150, velocity: 0, width: 300))
        XCTAssertFalse(QuietPanStart.staysOpen(after: 200, velocity: -600, width: 300), "pushed back")
    }

    func testAWebPageGivesUpItsLeadingSide() {
        XCTAssertFalse(QuietPanStart.webKeeps(10, width: 400, canGoBack: false))
        XCTAssertFalse(QuietPanStart.webKeeps(150, width: 400, canGoBack: true))
        XCTAssertTrue(QuietPanStart.webKeeps(10, width: 400, canGoBack: true), "its own way back")
        XCTAssertTrue(QuietPanStart.webKeeps(300, width: 400, canGoBack: false), "its own carousels")
    }

    @MainActor
    func testWhatMovesSidewaysKeepsItsTouches() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let middle = CGPoint(x: 200, y: 400)
        let table = UIScrollView(frame: window.bounds)
        table.contentSize = CGSize(width: 900, height: 100)
        let cell = UIView(frame: CGRect(x: 0, y: 0, width: 900, height: 100))
        table.addSubview(cell)
        window.addSubview(table)
        XCTAssertFalse(QuietPanStart.belongsToContent(cell, at: middle, in: window), "a table at its start")
        table.contentOffset.x = 120
        XCTAssertTrue(QuietPanStart.belongsToContent(cell, at: middle, in: window), "a table scrolled along")
        XCTAssertTrue(QuietPanStart.belongsToContent(UISlider(), at: middle, in: window))
        XCTAssertFalse(QuietPanStart.belongsToContent(UIView(), at: middle, in: window))
    }
}
