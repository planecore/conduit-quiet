import XCTest
@testable import Conduit

/// What the fourth review found: a recording Conduit was closed on, a launch
/// with a slow main chat, and a Watch app older or newer than the iPhone's.
final class QuietWatchTakenTests: XCTestCase {
    private var folder: URL!
    private var taken: QuietWatchTaken { QuietWatchTaken(folder: folder) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "taken-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func mine(_ id: String, _ text: String) -> QuietWatchWire.Message { .init(id: id, isMine: true, text: text) }

    /// What Conduit, opened anew, says of a recording one before it took.
    private func told(_ id: String) -> QuietWatchWire.Answer {
        QuietWatchChats.tell(in: .init(), live: nil, kept: taken.entry(id), wasTaken: true)
    }

    /// A Watch that waits on a recording, told that.
    private func outbox(told answer: QuietWatchWire.Answer) throws -> QuietWatchOutbox {
        var outbox = QuietWatchOutbox()
        _ = outbox.begin("", lastMine: "1", earlier: nil)
        outbox.ended(.taken)
        outbox.settle(try XCTUnwrap(answer.sending), heard: answer.heard, mayHaveGone: answer.mayHaveGone == true)
        return outbox
    }

    func testARecordingSentAsConduitWasClosedIsKnownInTheChat() throws {
        taken.note("a", heard: "Book the 9:40 train")
        var outbox = try outbox(told: told("a"))
        XCTAssertEqual(outbox.unsent?.text, "Book the 9:40 train")
        XCTAssertTrue(outbox.mayHaveGone, "not \"Not sent\"")
        XCTAssertTrue(outbox.read([mine("1", "Hello"), mine("2", "Book the 9:40 train")]))
        XCTAssertNil(outbox.message, "so nobody records it again")
    }

    func testARecordingNobodyMadeWordsOfMayHaveGone() throws {
        var outbox = try outbox(told: told("a"))
        XCTAssertTrue(outbox.mayHaveGone)
        XCTAssertFalse(outbox.read([mine("1", "Hello"), mine("2", "Something else")]), "another message isn't taken for it")
        XCTAssertNotNil(outbox.unsent)
        XCTAssertNil(outbox.asked, "the iPhone can't say more, however often it is asked")
        // It won't send that id again, so the next try is a message of its own.
        var text = QuietWatchOutbox()
        let id = text.begin("Book it", lastMine: "1", earlier: nil)
        text.ended(.answered(.failed("closed"), heard: nil, mayHaveGone: true))
        XCTAssertTrue(text.mayHaveGone)
        XCTAssertNotEqual(text.begin("Book it", lastMine: "1", earlier: text), id)
    }

    func testAnOutcomeWrittenDownIsSaidAsItWas() {
        taken.note("a", heard: "Book it")
        taken.note("a", ended: .sent(heard: "Book it"))
        XCTAssertEqual(told("a").sending, .sent(heard: "Book it"))
        XCTAssertNil(told("a").mayHaveGone)
        taken.note("b", ended: .failed("No words"))
        XCTAssertEqual(told("b").sending, .failed("No words"))
        XCTAssertNil(told("b").mayHaveGone)
        // One this app is sending now goes before what is on disk.
        let live = QuietWatchChats.tell(in: .init(), live: (.working, nil), kept: taken.entry("a"), wasTaken: true)
        XCTAssertEqual(live.sending, .working)
        // And one that never came is not sent, without a doubt.
        let lost = QuietWatchChats.tell(in: .init(), live: nil, kept: taken.entry("c"), wasTaken: false)
        XCTAssertNil(lost.mayHaveGone)
        guard case .failed = lost.sending else { return XCTFail("\(String(describing: lost.sending))") }
    }

    func testTheWordsStayForADayAndAFewMessages() {
        let now = Date()
        taken.note("old", heard: "Yesterday's", now: now.addingTimeInterval(-QuietWatchTaken.keptFor - 1))
        XCTAssertNil(taken.entry("old", now: now))
        XCTAssertTrue(FileManager.default.fileExists(atPath: taken.file.path))
        taken.tidy(now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: taken.file.path), "a launch clears what is past its day")
        for index in 0..<12 { taken.note("\(index)", heard: "Number \(index)", now: now) }
        XCTAssertNil(taken.entry("1", now: now))
        XCTAssertEqual(taken.entry("11", now: now)?.heard, "Number 11")
    }

    @MainActor
    func testSigningOutTakesTheWordsAlong() {
        KeychainHelper.useBackendForTesting(InMemoryKeychainBackend())
        addTeardownBlock { KeychainHelper.useBackendForTesting(KeychainHelper.SystemKeychainBackend()) }
        let dashboard = SavedDashboard(id: UUID(), label: "Studio", normalizedURL: "https://studio.example")
        let defaults = makeScratchDefaults("quiet-watch-taken")
        let appState = AppState(defaults: defaults, loadSavedConnection: false,
                                dashboardRegistry: .init(activeDashboardID: dashboard.id, dashboards: [dashboard]),
                                clearSessionPresentationCache: {},
                                sessionPresentationCache: SessionPresentationCache(defaults: defaults))
        let app = QuietWatchTaken()
        app.note("sign-out", heard: "Book it")
        XCTAssertNotNil(app.entry("sign-out"))
        appState.signOutDashboard(dashboard.id)
        XCTAssertNil(app.entry("sign-out"))
    }
}
