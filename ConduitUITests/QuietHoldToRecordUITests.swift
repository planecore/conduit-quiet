import XCTest

/// Holding the mic with the keyboard up. The sound is upstream's made-up
/// tone (`-CONDUIT_UI_TEST_VOICE_MESSAGE`), and nothing is sent anywhere.
final class QuietHoldToRecordUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication.conduit()
        app.launchEnvironment["CONDUIT_UITEST"] = "1"
        app.launchEnvironment["CONDUIT_HIDE_TIPS"] = "1"
        app.launchArguments += [
            "-QUIET_UI_TEST_CHATS", "-CONDUIT_UI_TEST_CONNECTED_DASHBOARD", "https://quiet-ui-test.invalid",
            "-CONDUIT_UI_TEST_VOICE_MESSAGE",
        ]
        app.launch()
        // One the test before couldn't send waits in the mic's place.
        let left = app.buttons["Delete voice message"].firstMatch
        if left.waitForExistence(timeout: 8) { left.tap() }
    }

    private var mic: XCUIElement { app.descendants(matching: .any)["composer.voiceMessage"].firstMatch }

    /// It closed as the recording began, and the chat moved under the finger.
    func testTheKeyboardStaysWhileTheMicIsHeld() {
        XCTAssertTrue(mic.waitForExistence(timeout: 60))
        app.textViews.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        let resting = mic.frame
        // Slid up, the recording goes on by itself and can be looked at.
        let start = mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 1.5, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -140)))
        XCTAssertTrue(app.buttons["voiceMessage.cancel"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertEqual(mic.frame.midY, resting.midY, accuracy: 1)
        XCTAssertEqual(app.buttons["voiceMessage.cancel"].firstMatch.frame.midY, mic.frame.midY, accuracy: 1)
        app.buttons["voiceMessage.cancel"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        // The field is the one that was typed in.
        app.typeText("Still here")
        XCTAssertEqual(app.textViews.firstMatch.value as? String, "Still here")
    }

    /// Let go, it is sent, and the next thing can be typed at once.
    func testTheKeyboardStaysAfterTheMicIsLetGo() {
        XCTAssertTrue(mic.waitForExistence(timeout: 60))
        app.textViews.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        mic.press(forDuration: 2)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }
}
