import SwiftUI
import XCTest
@testable import Conduit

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
