import SwiftUI
import XCTest
@testable import Conduit

/// What the third review found: a message from the Watch and what became of
/// it, whose chat it goes to, and a sign-out on the iPhone.
final class QuietWatchOutboxTests: XCTestCase {
    private func mine(_ id: String, _ text: String) -> QuietWatchWire.Message { .init(id: id, isMine: true, text: text) }

    /// A message the iPhone took and then said this about.
    private func outbox(_ text: String, lastMine: String? = "1", then sending: QuietWatchWire.Sending, heard: String? = nil) -> QuietWatchOutbox {
        var outbox = QuietWatchOutbox()
        _ = outbox.begin(text, lastMine: lastMine, earlier: nil)
        outbox.ended(.taken)
        outbox.settle(sending, heard: heard)
        return outbox
    }

    // MARK: A recording that didn't go

    func testARecordingThatDidntGoStaysWhenAnotherMessageComes() {
        var outbox = outbox("", then: .failed("No words"))
        XCTAssertFalse(outbox.read([mine("1", "Book it"), mine("2", "Never mind")]), "said on the iPhone meanwhile")
        XCTAssertNotNil(outbox.unsent)
        XCTAssertFalse(outbox.mayHaveGone)
    }

    func testARecordingThatWentAfterAllIsKnownByWhatWasHeard() {
        var outbox = outbox("", then: .failed("No answer"), heard: "Book the 9:40 train")
        XCTAssertEqual(outbox.unsent?.text, "Book the 9:40 train", "its words show in place of its sound")
        XCTAssertFalse(outbox.read([mine("1", "Hello"), mine("2", "Never mind")]))
        XCTAssertNotNil(outbox.unsent)
        XCTAssertTrue(outbox.read([mine("1", "Hello"), mine("2", "Never mind"), mine("3", "Book the 9:40 train")]))
        XCTAssertNil(outbox.message)
    }

    func testAMessageThatWentIsShownUntilTheChatHasIt() {
        var outbox = outbox("", then: .sent(heard: "Book it"))
        XCTAssertEqual(outbox.pending?.text, "Book it")
        XCTAssertNil(outbox.asked)
        XCTAssertFalse(outbox.read([mine("1", "Hello")]))
        XCTAssertNotNil(outbox.pending)
        XCTAssertFalse(outbox.read([mine("1", "Hello"), mine("2", "Book it")]))
        XCTAssertNil(outbox.message)
    }

    // MARK: A message whose answer was lost

    private func part(_ index: Int = 0, of count: Int = 1) -> QuietWatchWire.Request {
        .voice(agent: "work", id: "a", part: index, of: count, data: Data())
    }

    /// Gives the iPhone `parts`, which replies as told, and says what it was asked.
    private func deliver(_ parts: Int, _ replies: [QuietWatchReply]) async -> (QuietWatchDelivery, [QuietWatchWire.Request]) {
        var left = replies
        var asked: [QuietWatchWire.Request] = []
        let question = QuietWatchWire.Request.chat(agent: "work", sending: "a")
        let delivery = await QuietWatchDelivery.deliver((0..<parts).map { part($0, of: parts) }, question: question) { request in
            asked.append(request)
            return left.isEmpty ? .outOfReach : left.removeFirst()
        }
        return (delivery, asked)
    }

    func testAMessageWhoseAnswersWereLostIsAskedAfterBeforeItIsGivenUp() async {
        let (sent, asked) = await deliver(1, [.lost, .lost, .answer(.init(sending: .sent(heard: "Book it")))])
        XCTAssertEqual(sent, .answered(.sent(heard: "Book it"), heard: nil))
        XCTAssertEqual(asked.last, .chat(agent: "work", sending: "a"), "the same message's id")
        let (unknown, _) = await deliver(1, [.lost, .outOfReach, .lost])
        XCTAssertEqual(unknown, .unknown)
        // An iPhone whose Conduit says nothing of a message.
        let (older, _) = await deliver(1, [.lost, .lost, .answer(.init())])
        XCTAssertEqual(older, .unknown)
    }

    func testNothingWasSentIsSaidOnlyWhereThatIsSo() async {
        let (away, asked) = await deliver(1, [.outOfReach, .outOfReach])
        XCTAssertEqual(away, .nothing)
        XCTAssertEqual(asked.count, 2)
        // Only the last part makes the iPhone send it.
        let (half, _) = await deliver(3, [.answer(.init()), .lost, .lost])
        XCTAssertEqual(half, .nothing)
        let (whole, _) = await deliver(2, [.answer(.init()), .lost, .answer(.init())])
        XCTAssertEqual(whole, .taken)
    }

    func testAMessageThatMayHaveGoneSaysSoAndIsAskedAboutAgain() {
        var outbox = QuietWatchOutbox()
        let id = outbox.begin("Book it", lastMine: "1", earlier: nil)
        outbox.ended(.unknown)
        XCTAssertTrue(outbox.mayHaveGone)
        XCTAssertNotNil(outbox.unsent)
        XCTAssertEqual(outbox.asked, id, "the chat's next reading asks how it went")
        outbox.settle(.sent(heard: nil), heard: nil)
        XCTAssertFalse(outbox.mayHaveGone)
        XCTAssertNil(outbox.unsent)
    }

    func testTheSameWordsSaidAgainAreTheSameMessage() {
        var first = QuietWatchOutbox()
        let id = first.begin("Book it", lastMine: "1", earlier: nil)
        first.ended(.unknown)
        // By hand, perhaps in the chat opened anew.
        var again = QuietWatchOutbox()
        XCTAssertEqual(again.begin("Book it", lastMine: "1", earlier: first), id, "the iPhone sends one id once")
        again.ended(.nothing)
        XCTAssertTrue(again.mayHaveGone, "this try never left, and the first may have")
        var other = QuietWatchOutbox()
        XCTAssertNotEqual(other.begin("Never mind", lastMine: "1", earlier: first), id)
        // Hermes never had it, and said so: a new one, or the iPhone would say the same again.
        first.settle(.failed("No"), heard: nil)
        XCTAssertNotEqual(other.begin("Book it", lastMine: "1", earlier: first), id)
        // And one that went is over: said again, it is meant twice.
        var gone = QuietWatchOutbox()
        let goneID = gone.begin("Yes", lastMine: "1", earlier: nil)
        gone.ended(.answered(.sent(heard: nil), heard: nil))
        XCTAssertNotEqual(other.begin("Yes", lastMine: "1", earlier: gone), goneID)
    }

    // MARK: The other end is older

    func testAnOlderAppOnTheOtherEndIsUnderstood() throws {
        let answer = try JSONDecoder().decode(QuietWatchWire.Answer.self, from: JSONEncoder().encode(QuietWatchWire.Answer()))
        XCTAssertNil(answer.agent)
        XCTAssertNil(answer.heard)
        let plain = String(decoding: try JSONEncoder().encode(QuietWatchWire.Answer(isWorking: true)), as: UTF8.self)
        XCTAssertFalse(plain.contains("heard"))
        XCTAssertFalse(plain.contains("agent"))
        // An iPhone that doesn't tell of sign-outs: the dashboard alone, as the chats are kept today.
        var context = WatchPhoneContext(activeDashboardID: "a")
        XCTAssertEqual(context.quietAccount, "a")
        XCTAssertFalse(context.quietNeedsPhone)
        context.activeDashboardID = nil
        XCTAssertTrue(context.quietNeedsPhone)
        XCTAssertNil(context.quietAccount)
    }
}

@MainActor
final class QuietWatchMainBotTests: XCTestCase {
    private var dashboard: SavedDashboard!

    private func makeAppState(others: [SavedDashboard] = []) -> AppState {
        KeychainHelper.useBackendForTesting(InMemoryKeychainBackend())
        addTeardownBlock { KeychainHelper.useBackendForTesting(KeychainHelper.SystemKeychainBackend()) }
        dashboard = SavedDashboard(id: UUID(), label: "Studio", normalizedURL: "https://studio.example")
        let defaults = makeScratchDefaults("quiet-watch")
        return AppState(defaults: defaults, loadSavedConnection: false,
                        dashboardRegistry: .init(activeDashboardID: dashboard.id, dashboards: [dashboard] + others),
                        clearSessionPresentationCache: {},
                        sessionPresentationCache: SessionPresentationCache(defaults: defaults))
    }

    func testAMessageForNobodyByNameGoesToTheMainBotAndNotTheOneOpenHere() {
        let appState = makeAppState()
        appState.profiles = ["work", "home"]
        appState.activeProfile = "work"
        appState.setHandsFreeProfileChoice("home")
        addTeardownBlock { @MainActor in appState.setHandsFreeProfileChoice(nil) }
        XCTAssertEqual(QuietWatchChats.bot("", in: appState), "home")
        XCTAssertEqual(appState.watchAgents()?.first?.profile, "home", "the one the Watch is told of first")
        XCTAssertEqual(QuietWatchChats.bot("work", in: appState), "work")
    }

    // MARK: Signing out

    func testSigningOutTellsTheWatchToLetTheChatsGo() throws {
        let appState = makeAppState()
        appState.showLogin = false
        appState.shareWatchCallVoices()
        let before = try XCTUnwrap(WatchVoiceLink.shared.context)
        XCTAssertFalse(before.quietNeedsPhone)
        XCTAssertNotNil(before.quietAccount)

        appState.signOutDashboard(dashboard.id)
        let out = try XCTUnwrap(WatchVoiceLink.shared.context)
        XCTAssertEqual(out.activeDashboardID, dashboard.id.uuidString, "upstream keeps the dashboard")
        XCTAssertTrue(out.quietNeedsPhone)
        XCTAssertNil(out.quietAccount)
        // And the word of it reaches the Watch whole.
        XCTAssertEqual(WatchPhoneContext.decode(out.encoded())?.quietNeedsPhone, true)
        // A launch later the sign-in screen is still up.
        appState.shareWatchCallVoices()
        XCTAssertEqual(WatchVoiceLink.shared.context?.quietNeedsPhone, true)

        // Someone signs in there again: not with the last one's chats, had
        // the Watch been off all the while.
        appState.showLogin = false
        appState.shareWatchCallVoices()
        let after = try XCTUnwrap(WatchVoiceLink.shared.context)
        XCTAssertFalse(after.quietNeedsPhone)
        XCTAssertNotEqual(after.quietAccount, before.quietAccount)
    }

    func testTheSignInScreenOfALaunchIsNoSignOut() {
        let appState = makeAppState()
        appState.showLogin = true
        appState.shareWatchCallVoices()
        XCTAssertEqual(WatchVoiceLink.shared.context?.quietNeedsPhone, false)
    }

    func testSigningOutOfAnotherDashboardLeavesThisOnesChats() throws {
        let other = SavedDashboard(id: UUID(), label: "Office", normalizedURL: "https://office.example")
        let appState = makeAppState(others: [other])
        appState.showLogin = false
        appState.shareWatchCallVoices()
        let before = WatchVoiceLink.shared.context?.quietAccount
        appState.signOutDashboard(other.id)
        XCTAssertEqual(WatchVoiceLink.shared.context?.quietNeedsPhone, false)
        XCTAssertEqual(WatchVoiceLink.shared.context?.quietAccount, before)
        XCTAssertEqual(QuietWatchSignOuts.count(of: other.id, in: appState.defaults), 1, "told once it is the one in use")
    }

    func testWhatWasAskedBeforeASignOutIsNotKeptAfterIt() {
        XCTAssertTrue(QuietWatchRules.isStale(askedOn: "a", now: nil))
        XCTAssertTrue(QuietWatchRules.isStale(askedOn: "a", now: "a#1"))
        XCTAssertFalse(QuietWatchRules.isStale(askedOn: "a", now: "a"))
        XCTAssertFalse(QuietWatchRules.isStale(askedOn: nil, now: "a"), "asked before the iPhone's first word")
    }
}

/// A launch whose first chat is a side chat (`QuietComingChat`).
@MainActor
final class QuietLaunchCoverTests: XCTestCase {
    private var before: Any?

    override func setUp() {
        before = UserDefaults.standard.object(forKey: QuietPreference.key)
        UserDefaults.standard.set(true, forKey: QuietPreference.key)
    }

    override func tearDown() { UserDefaults.standard.set(before, forKey: QuietPreference.key) }

    func testTheKeptChatArrivingDoesntEndTheLaunch() async {
        let coming = QuietComingChat()
        coming.launched { $0 ? .opening : .over }
        coming.arrived()
        XCTAssertTrue(coming.isLanding, "a side chat can be the one that came")
        // The main chat is opened in its place, and is there.
        var opens = true
        coming.landsSoon { opens }
        coming.arrived()
        XCTAssertTrue(coming.isLanding)
        opens = false
        for _ in 0..<40 where coming.isLanding { try? await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(coming.isLanding, "and no longer than the opening takes")
    }

    func testAPersonsChoiceEndsTheLaunchAtOnce() {
        let coming = QuietComingChat()
        coming.launched()
        coming.landed()
        XCTAssertFalse(coming.isLanding)
        coming.begin()
        coming.arrived()
        XCTAssertFalse(coming.isComing)
    }
}

/// A chat kept out of sight can't be touched (`quietHidesChat`).
@MainActor
final class QuietHiddenChatTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    func testAChatOutOfSightTakesNoTouches() throws {
        let defaults = makeScratchDefaults("quiet-hidden-chat")
        let appState = AppState(defaults: defaults, loadSavedConnection: false)
        appState.messages = (0..<12).map {
            ChatMessage(id: "row-\($0)", role: $0 % 2 == 0 ? .user : .assistant, content: "Words of row \($0).", timestamp: "2026-01-01T00:00:00Z")
        }
        let host = UIHostingController(rootView: DormancyHarnessEnvironment.applying(
            ChatView(chatTextSizeOverride: DormancyHarnessEnvironment.pinnedChatTextSize).environmentObject(appState)
        ))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        QuietComingChat.shared.landed()
        QuietComingChat.shared.arrived()

        XCTAssertTrue(PerformanceFixtureWait.eventually(pumpingLayoutOf: host.view) { self.transcript(in: host.view)?.visibleCells.isEmpty == false })
        XCTAssertTrue(PerformanceFixtureWait.eventually(pumpingLayoutOf: host.view) { !appState.quietHidesChat })
        XCTAssertTrue(PerformanceFixtureWait.eventually(pumpingLayoutOf: host.view) { self.takesTouches(in: host.view) })
        XCTAssertFalse(refusesTouches(in: host.view))

        // A chat picked in the menu is on its way.
        QuietComingChat.shared.begin()
        addTeardownBlock { @MainActor in QuietComingChat.shared.arrived() }
        XCTAssertTrue(appState.quietHidesChat)
        XCTAssertTrue(PerformanceFixtureWait.eventually(pumpingLayoutOf: host.view) { !self.takesTouches(in: host.view) }, "a touch reaches it")
        XCTAssertTrue(PerformanceFixtureWait.eventually(pumpingLayoutOf: host.view) { self.refusesTouches(in: host.view) }, "not refused")

        QuietComingChat.shared.arrived()
        XCTAssertTrue(PerformanceFixtureWait.eventually(pumpingLayoutOf: host.view) { self.takesTouches(in: host.view) })
    }

    private func transcript(in view: UIView) -> TranscriptCollectionView? {
        if let match = view as? TranscriptCollectionView { return match }
        return view.subviews.lazy.compactMap { self.transcript(in: $0) }.first
    }

    private func takesTouches(in view: UIView) -> Bool {
        guard let list = transcript(in: view), let cell = list.visibleCells.first else { return false }
        let point = cell.convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: view)
        return view.hitTest(point, with: nil)?.isDescendant(of: list) == true
    }

    /// Whether the page itself turns touches away, and not only for being
    /// drawn with no color at all.
    private func refusesTouches(in view: UIView) -> Bool {
        var next: UIView? = transcript(in: view)
        while let view = next {
            if !view.isUserInteractionEnabled { return true }
            next = view.superview
        }
        return false
    }
}
