import XCTest

/// How an email ended is said in the chat Send was tapped in. The sample
/// sends nothing (`-QUIET_UI_TEST_MAIL`).
final class QuietMailUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ mail: String) -> XCUIApplication {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["CONDUIT_UITEST"] = "1"
        app.launchEnvironment["CONDUIT_HIDE_TIPS"] = "1"
        app.launchArguments += ["-QUIET_UI_TEST_CHATS", "-CONDUIT_UI_TEST_CONNECTED_DASHBOARD", "https://quiet-ui-test.invalid", "-QUIET_UI_TEST_MAIL", mail]
        app.launch()
        return app
    }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func anything(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func open(_ app: XCUIApplication, _ chat: String) {
        app.buttons["Show sidebar"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", chat)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
    }

    func testAnotherChatNeverHearsOfAnEmail() {
        let app = launch("slow")
        XCTAssertTrue(button(app, "Send").waitForExistence(timeout: 60))
        // Its first seconds on the screen take no Send.
        Thread.sleep(forTimeInterval: 2)
        button(app, "Send").tap()
        open(app, "Dinner for eight potters")
        XCTAssertTrue(anything(app, "Can you help me with this").waitForExistence(timeout: 10))
        XCTAssertFalse(anything(app, "I sent the email").waitForExistence(timeout: 18))
        open(app, "Main chat")
        XCTAssertTrue(anything(app, "I sent the email “Kiln on Friday” to mei@example.com.").waitForExistence(timeout: 20))
    }

    func testAnUncertainOneDidArrive() {
        let app = launch("uncertain")
        XCTAssertTrue(button(app, "Send").waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        button(app, "Send").tap()
        let arrived = button(app, "It did arrive")
        XCTAssertTrue(arrived.waitForExistence(timeout: 20))
        XCTAssertFalse(anything(app, "I sent the email").exists)
        arrived.tap()
        XCTAssertTrue(anything(app, "The email “Kiln on Friday” to mei@example.com did arrive.").waitForExistence(timeout: 20))
        XCTAssertFalse(button(app, "Send again…").exists)
    }

    /// Another chat's draft, and one that is on its way from another device:
    /// the card says so, with nothing to send.
    func testWhatIsntThisDevicesToSendHasNoSend() {
        for (mail, words) in [("foreign", "This email draft belongs to another chat."), ("elsewhere", "It's being sent from another of your devices.")] {
            let app = launch(mail)
            XCTAssertTrue(anything(app, words).waitForExistence(timeout: 60), mail)
            XCTAssertFalse(button(app, "Send").exists, mail)
            XCTAssertEqual(anything(app, "mei@example.com").exists, mail == "elsewhere", mail)
            app.terminate()
        }
    }
}
