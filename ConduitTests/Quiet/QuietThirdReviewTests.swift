import SwiftUI
import XCTest
@testable import Conduit

/// Whose chat a message from the Watch goes to, and a sign-out on the iPhone.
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

    func testAnIPhoneThatDoesntTellOfSignOutsIsUnderstood() {
        // An iPhone that doesn't tell of sign-outs: the dashboard alone, as the chats are kept today.
        var context = WatchPhoneContext(activeDashboardID: "a")
        XCTAssertEqual(context.quietAccount, "a")
        XCTAssertFalse(context.quietNeedsPhone)
        context.activeDashboardID = nil
        XCTAssertTrue(context.quietNeedsPhone)
        XCTAssertNil(context.quietAccount)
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
        coming.launched()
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
