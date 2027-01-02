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

/// What ends a launch's cover (`QuietLaunchCover`).
final class QuietLaunchOutcomeTests: XCTestCase {
    private typealias Cover = QuietLaunchCover

    /// Looks at the app as often as `seconds` takes; the first verdict that
    /// isn't to stay, and after how long.
    private func look(_ cover: inout Cover, _ outlook: Cover.Outlook, seconds: Double) -> (Cover.Verdict, Double) {
        let looks = Int(seconds * 4)
        for look in 0..<looks {
            let verdict = cover.looked(outlook)
            if verdict != .stays { return (verdict, Double(look + 1) / 4) }
        }
        return (.stays, seconds)
    }

    func testASlowMainChatStaysCovered() {
        var cover = Cover()
        XCTAssertEqual(look(&cover, .waiting, seconds: 9).0, .stays, "connecting")
        cover.asked()
        XCTAssertEqual(look(&cover, .opening, seconds: 25).0, .stays, "six seconds ended it, on the side chat")
        let (end, after) = look(&cover, .over, seconds: 5)
        XCTAssertEqual(end, .ends)
        XCTAssertEqual(after, 0.5)
    }

    func testTheClockRunsOnlyWhileNobodyCanSay() {
        var cover = Cover()
        XCTAssertEqual(look(&cover, .unsaid, seconds: 3).0, .stays)
        XCTAssertEqual(look(&cover, .waiting, seconds: 20).0, .stays)
        let (end, after) = look(&cover, .unsaid, seconds: 10)
        XCTAssertEqual(end, .ends)
        XCTAssertEqual(after, 3, "six seconds of it in all")
    }

    func testNothingStaysCoveredForGood() {
        for outlook in [Cover.Outlook.opening, .waiting, .unsaid, .over, .outOfReach] {
            var cover = Cover()
            XCTAssertNotEqual(look(&cover, outlook, seconds: 60).0, .stays, "\(outlook)")
        }
        // Nor by going from one to the other, or by asking twice.
        var cover = Cover()
        var looks = 0
        var verdict = Cover.Verdict.stays
        while verdict == .stays, looks < 1_000 {
            if looks == 100 { cover.asked() }
            verdict = cover.looked([.opening, .waiting, .over][looks % 3])
            looks += 1
        }
        XCTAssertEqual(looks, Cover.longest)
    }

    func testAnOpenThatGaveUpOnTheConnectionIsAskedForAgainOnce() {
        var cover = Cover()
        cover.asked()
        _ = look(&cover, .opening, seconds: 15)
        _ = look(&cover, .waiting, seconds: 5)
        XCTAssertEqual(look(&cover, .over, seconds: 2).0, .asksAgain)
        cover.asked()
        _ = look(&cover, .opening, seconds: 2)
        _ = look(&cover, .waiting, seconds: 2)
        XCTAssertEqual(look(&cover, .over, seconds: 2).0, .ends)
        // Refused by Hermes, it isn't.
        var refused = Cover()
        refused.asked()
        _ = look(&refused, .opening, seconds: 1)
        XCTAssertEqual(look(&refused, .over, seconds: 2).0, .ends)
    }

    func testHermesOutOfReachIsSaid() {
        var cover = Cover()
        _ = look(&cover, .waiting, seconds: 2)
        let (end, after) = look(&cover, .outOfReach, seconds: 2)
        XCTAssertEqual(end, .endsOutOfReach)
        XCTAssertEqual(after, 0.5)
    }
}

/// What a launch finds in the app (`quietLaunchOutlook`).
@MainActor
final class QuietLaunchOutlookTests: XCTestCase {
    private func makeAppState() -> AppState {
        KeychainHelper.useBackendForTesting(InMemoryKeychainBackend())
        addTeardownBlock { KeychainHelper.useBackendForTesting(KeychainHelper.SystemKeychainBackend()) }
        let dashboard = SavedDashboard(id: UUID(), label: "Studio", normalizedURL: "https://studio.example")
        let defaults = makeScratchDefaults("quiet-launch")
        let appState = AppState(defaults: defaults, loadSavedConnection: false,
                                dashboardRegistry: .init(activeDashboardID: dashboard.id, dashboards: [dashboard]),
                                clearSessionPresentationCache: {},
                                sessionPresentationCache: SessionPresentationCache(defaults: defaults))
        appState.showLogin = false
        appState.activeProfile = "work"
        return appState
    }

    func testALaunchWaitsWhileSomethingCanStillSay() {
        let appState = makeAppState()
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .unsaid, "nothing has begun")
        appState.isConnecting = true
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .waiting)
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: true), .opening)
        appState.isConnecting = false
        appState.isConnected = true
        appState.botModePhase = .loading
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .waiting)
        appState.botModePhase = .failed(message: "No")
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .unsaid)
        appState.botModePhase = .gatewayUnsupported
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .over, "there is no main chat to wait for")
        appState.botModePhase = .available
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .over)
    }

    /// Launched with no way to Hermes, on the saved copy of a side chat.
    private func makeOfflineAppState(keepsMainChat: Bool) throws -> AppState {
        let appState = makeAppState()
        let dashboard = try XCTUnwrap(appState.activeDashboardID)
        appState.botRoster = [BotProfile(
            name: "work", botTitle: nil, displayName: "Juniper", profileDescription: "", model: nil, provider: nil,
            hasAvatar: false, isPinned: false, isHiddenByMeta: false, appearanceColor: nil, canonicalSession: nil, lastActive: nil
        )]
        appState.botModePhase = .available
        appState.activeSessionId = "side"
        if keepsMainChat {
            appState.keptBotChatCopies[AppState.keptBotChatCopyKey(dashboardID: dashboard, bot: "work")] = .init(
                sessionIDs: ["main"],
                transcript: OfflineCachedTranscript(
                    sessionID: "main", title: "Juniper", savedAt: Date(),
                    messages: [OfflineCachedMessage(ChatMessage(id: "1", role: .assistant, content: "Hello", timestamp: "1"))].compactMap { $0 }
                )
            )
        }
        appState.offlineChatPresentation = OfflineChatPresentation(
            dashboardID: dashboard, profile: "work",
            snapshot: OfflineChatSnapshot(sessions: [], transcripts: []),
            displayedTranscript: nil, picked: nil
        )
        XCTAssertTrue(appState.quietCantReachHermes)
        return appState
    }

    func testWithoutHermesTheSavedMainChatTakesTheSideChatsPlace() async throws {
        let appState = try makeOfflineAppState(keepsMainChat: true)
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: true), .opening)
        appState.openQuietMainChat()
        for _ in 0..<40 where !appState.quietMainChatIsOpen { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(appState.quietMainChatIsOpen)
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .over)
        XCTAssertFalse(appState.quietMissesMainChat(showing: appState.quietChatOnScreenID))
    }

    func testWithoutHermesAndACopyOfTheMainChatItSaysSo() throws {
        let appState = try makeOfflineAppState(keepsMainChat: false)
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: false), .outOfReach)
        XCTAssertEqual(appState.quietLaunchOutlook(isOpening: true), .outOfReach, "not once the open has waited out its time")
        XCTAssertTrue(appState.quietMissesMainChat(showing: "side"), "under the side chat's saved copy")
        XCTAssertFalse(appState.quietMissesMainChat(showing: nil), "not for a side chat the person opened")
        XCTAssertFalse(appState.quietMissesMainChat(showing: "another"))
    }
}

/// The bots were never saved here, Hermes comes back, and they arrive.
@MainActor
final class QuietLateBotsTests: XCTestCase {
    func testTheBotsComingLaterMoveNobody() {
        let coming = QuietComingChat()
        coming.launched { _ in .outOfReach }
        XCTAssertFalse(coming.endedBeforeTheBotsCame(), "a launch still under way goes to the main chat")
        coming.endedOutOfReach(on: "side", knowsBots: false)
        XCTAssertEqual(coming.standsIn, "side")
        XCTAssertFalse(coming.isLanding)
        XCTAssertTrue(coming.endedBeforeTheBotsCame())
        XCTAssertFalse(coming.endedBeforeTheBotsCame(), "once: a window opened later starts on the main chat")
    }

    func testAnEmptyPageOrAKnownBotIsAnotherMatter() {
        let empty = QuietComingChat()
        empty.endedOutOfReach(on: nil, knowsBots: false)
        XCTAssertFalse(empty.endedBeforeTheBotsCame(), "nothing is on the screen to keep")
        let known = QuietComingChat()
        known.endedOutOfReach(on: "side", knowsBots: true)
        XCTAssertFalse(known.endedBeforeTheBotsCame(), "the shell has landed already")
        let signedIn = QuietComingChat()
        signedIn.endedOutOfReach(on: "side", knowsBots: false)
        signedIn.launched { _ in .over }
        XCTAssertFalse(signedIn.endedBeforeTheBotsCame(), "a new shell")
    }
}

/// The iPhone's app and the Watch's are updated together, but the Watch's can
/// come hours later. The other one is the build before sign-outs were told
/// (4698797aa), as it read and wrote these.
final class QuietWatchOtherVersionTests: XCTestCase {
    /// What that Watch app knows of the context.
    private struct OlderContext: Codable {
        struct Bot: Codable { var profile: String }
        var activeDashboardID: String?
        var agents: [Bot]?
        /// Its rule for letting every chat go.
        var needsPhone: Bool { activeDashboardID == nil && agents?.isEmpty != false }
    }

    private func older(_ context: WatchPhoneContext) throws -> OlderContext {
        try JSONDecoder().decode(OlderContext.self, from: JSONEncoder().encode(context.quietToldToAnyWatch))
    }

    func testAnOlderWatchLetsTheChatsGoAtASignOut() throws {
        var context = WatchPhoneContext(activeDashboardID: "a", agents: [.init(profile: "work", name: "Juniper")])
        context.quietSignedOut = false
        XCTAssertFalse(try older(context).needsPhone)
        XCTAssertEqual(try older(context).activeDashboardID, "a")
        context.quietSignedOut = true
        XCTAssertTrue(try older(context).needsPhone)
        XCTAssertTrue(context.quietToldToAnyWatch.quietNeedsPhone, "and so does this one")
    }

    func testAnOlderWatchStillReadsHowAMessageWent() throws {
        struct OlderAnswer: Codable { var isWorking: Bool; var needsPhone: Bool; var sending: QuietWatchWire.Sending? }
        let answer = QuietWatchChats.tell(in: .init(), live: nil, kept: nil, wasTaken: true)
        let read = try JSONDecoder().decode(OlderAnswer.self, from: JSONEncoder().encode(answer))
        guard case .failed(let words) = read.sending else { return XCTFail("nothing it knows") }
        XCTAssertFalse(words.isEmpty)
    }

    func testAnOlderIPhoneWithSeveralBotsIsntAskedForNobodys() {
        // It hasn't said anything: whether it knows "nobody" can't be told.
        XCTAssertFalse(QuietWatchRules.isNamed("", in: nil))
        // It says who its bots are: the chat is about to take the first one's name.
        var older = WatchPhoneContext(activeDashboardID: "a", agents: [.init(profile: "home", name: "Juniper"), .init(profile: "work", name: "Atlas")])
        XCTAssertFalse(QuietWatchRules.isNamed("", in: older))
        XCTAssertTrue(QuietWatchRules.isNamed("home", in: older))
        // With a single one it lists none, and that one is who is open there.
        older.agents = nil
        XCTAssertTrue(QuietWatchRules.isNamed("", in: older))
        // Today's says whether it is signed out, and takes "nobody" for its main bot.
        var today = older
        today.quietSignedOut = false
        today.agents = [.init(profile: "home", name: "Juniper")]
        XCTAssertTrue(QuietWatchRules.isNamed("", in: today))
    }
}
