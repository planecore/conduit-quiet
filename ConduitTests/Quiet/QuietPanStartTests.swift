import XCTest
@testable import Conduit

final class QuietPanStartTests: XCTestCase {
    private let start = QuietPanStart(began: 10)

    func testASidewaysSwipeOpensAndAScrollDoesNot() {
        XCTAssertTrue(start.opens(CGPoint(x: 12, y: 3), at: 10.1, isRightToLeft: false))
        XCTAssertFalse(start.opens(CGPoint(x: 3, y: 12), at: 10.1, isRightToLeft: false))
        XCTAssertFalse(start.opens(CGPoint(x: 10, y: -10), at: 10.1, isRightToLeft: false), "a slanted scroll")
        XCTAssertFalse(start.opens(CGPoint(x: -12, y: 0), at: 10.1, isRightToLeft: false), "the other way")
    }

    func testItOpensFromTheOtherSideInARightToLeftLayout() {
        XCTAssertTrue(start.opens(CGPoint(x: -12, y: 3), at: 10.1, isRightToLeft: true))
        XCTAssertFalse(start.opens(CGPoint(x: 12, y: 3), at: 10.1, isRightToLeft: true))
    }

    func testAHoldThenAMoveIsNotASwipe() {
        XCTAssertFalse(start.opens(CGPoint(x: 12, y: 0), at: 10.6, isRightToLeft: false))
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
