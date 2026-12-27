import XCTest
@testable import Conduit

/// Where notifications lead in Quiet, and what the icon's number counts.
@MainActor
final class QuietNewsTests: XCTestCase {
    private let run = "cron_ab_12_20261227_080000"

    private func target(_ session: String, type: String = "response.ready", profile: String? = "default",
                        room: String? = nil) -> ConduitNotificationTarget {
        ConduitNotificationTarget(profile: profile, sessionId: session, type: type, roomID: room)
    }

    private func place(_ target: ConduitNotificationTarget, isPulse: Bool = false,
                       digest: QuietDigestKind? = nil) -> QuietTapPlace? {
        .of(target, isPulse: isPulse) { _ in digest }
    }

    // MARK: Taps

    func testPulsesNewsOpensTheFeed() {
        XCTAssertEqual(place(target("home"), isPulse: true), .feed)
    }

    func testAJobsAnswerOpensInTheActivity() {
        XCTAssertEqual(place(target(run)), .answer(QuietJobAnswer(id: run, profile: "default")))
        XCTAssertEqual(place(target(run, type: "turn.failed")), .answer(QuietJobAnswer(id: run, profile: "default")))
    }

    func testTheFeedsOwnJobOpensTheFeed() {
        XCTAssertEqual(place(target(run), digest: .feed), .feed)
        XCTAssertEqual(place(target(run), digest: .ideas), .ideas)
    }

    func testAChatAQuestionARoomAndWordsSentBackOpenTheirChat() {
        XCTAssertNil(place(target("a chat")))
        XCTAssertNil(place(target(run, type: "approval.needed")))
        XCTAssertNil(place(target(run, room: "r")))
        var replied = target("home")
        replied.reply = "Thanks"
        XCTAssertNil(place(replied, isPulse: true))
    }

    func testARunNamesItsJob() {
        XCTAssertEqual(QuietJobAnswer.jobID(run: run), "ab_12")
        XCTAssertNil(QuietJobAnswer.jobID(run: "cron_20261227_080000"))
        XCTAssertNil(QuietJobAnswer.jobID(run: "a chat"))
    }

    // MARK: Answers

    private func session(_ id: String, at date: TimeInterval, title: String = "") -> SessionSummary {
        SessionSummary(id: id, alternateIds: [], title: title, model: "", updatedLabel: "", lastActivityAt: date,
                       profile: "default", source: .cron, isActive: false, isArchived: false)
    }

    private func job(_ id: String, _ name: String) -> CronJob {
        CronJob(enabled: true, id: id, lastError: nil, lastRunAt: nil, name: name, nextRunAt: nil, prompt: nil,
                schedule: CronSchedule(expr: "0 8 * * *", kind: "cron"))
    }

    func testEachJobShowsItsLastAnswerOnce() {
        let rows = QuietActivity.answers(
            [session("cron_a_20261226_080000", at: 1), session("cron_a_20261227_080000", at: 3),
             session("cron_b_20261227_070000", at: 2), session("cron_f_20261227_070000", at: 9),
             session("cron_gone_20261227_060000", at: 1, title: "Water the ferns")],
            jobs: [job("a", "Ferries"), job("b", "Kiln"), job("f", QuietDigestKind.feed.jobName)], new: []
        )
        XCTAssertEqual(rows.map(\.id), ["cron_a_20261227_080000", "cron_b_20261227_070000", "cron_gone_20261227_060000"])
        XCTAssertEqual(rows.map(\.title), ["Ferries", "Kiln", "Water the ferns"])
    }

    func testAJobWithANewAnswerIsntListedTwice() {
        let new = QuietJobAnswer(id: "cron_a_20261227_080000", profile: nil)
        XCTAssertTrue(QuietActivity.answers([session("cron_a_20261226_080000", at: 1)], jobs: [], new: [new]).isEmpty)
    }

    func testAnAnswerIsNewUntilItIsRead() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        let news = QuietNews(defaults: defaults)
        news.note(.init(answers: [QuietJobAnswer(id: "a", profile: nil), QuietJobAnswer(id: "b", profile: nil)]))
        news.see(["a"])
        XCTAssertEqual(news.unseen.answers.map(\.id), ["b"])
        XCTAssertTrue(QuietNews(defaults: defaults).hasSeen("a"))
        XCTAssertFalse(news.hasSeen("b"))
    }

    func testNewAnswersAreSaidOnceNothingRunsOrWaits() {
        XCTAssertEqual(QuietStatusLine.resolve(waiting: 0, chatIsBusy: false, workstreams: 0, answers: 2), .answered(2))
        XCTAssertEqual(QuietStatusLine.resolve(waiting: 0, chatIsBusy: true, workstreams: 0, answers: 2), .working(1))
        XCTAssertEqual(QuietStatusLine.resolve(waiting: 0, chatIsBusy: false, workstreams: 1, answers: 2), .answered(2))
    }

    // MARK: The number

    private func appState(_ sessions: [SessionSummary], runs: [SessionSummary]) -> AppState {
        let appState = AppState()
        appState.activeProfile = "default"
        appState.sessions = sessions
        appState.cronSessions = runs
        return appState
    }

    private func unread(_ id: String, _ source: SessionSource) -> SessionSummary {
        SessionSummary(id: id, storedSessionId: id, alternateIds: [], title: id, model: "", updatedLabel: "", lastActivityAt: 10,
                       profile: "default", source: source, isActive: false, isArchived: false, isUnread: true)
    }

    func testTheNumberCountsOnlyChatsTheSidebarShows() {
        let appState = appState([unread("side", .chat), unread("tg", .telegram), unread("hook", .webhook)],
                                runs: [unread(run, .cron)])
        XCTAssertEqual(appState.quietBadgeChats(mode: .chats).map(\.ids), [["side"]])
        XCTAssertTrue(appState.quietBadgeChats(mode: .needsYou).isEmpty)
    }

    func testANotificationForAnAnswerCountsUntilItIsRead() {
        let appState = appState([], runs: [])
        let fresh = "cron_x_20261227_\(Int.random(in: 100_000...999_999))"
        let chat = AppIconBadge.Chat(ids: [fresh], waits: false)
        XCTAssertEqual(false, appState.quietIsThrough(chat, target: target(fresh), deliveredAt: .distantPast))
        QuietNews.shared.see([fresh])
        XCTAssertEqual(true, appState.quietIsThrough(chat, target: target(fresh), deliveredAt: .distantPast))
    }

    func testAnAnswerReadOnAnotherDeviceIsRead() {
        let id = "cron_x_20261227_\(Int.random(in: 100_000...999_999))"
        var row = unread(id, .cron)
        row.isUnread = false
        let chat = AppIconBadge.Chat(ids: [id], waits: false)
        // Hermes not flagging it says nothing: nobody opened it.
        XCTAssertEqual(false, appState([], runs: [row]).quietIsThrough(chat, target: target(id), deliveredAt: .distantPast))
        row.readWatermark = 1
        XCTAssertEqual(false, appState([], runs: [row]).quietIsThrough(chat, target: target(id), deliveredAt: .distantPast))
        row.readWatermark = 20
        XCTAssertEqual(true, appState([], runs: [row]).quietIsThrough(chat, target: target(id), deliveredAt: .distantPast))
    }

    func testAPulseNotificationCountsUntilPulseHasBeenReadSince() {
        let appState = appState([], runs: [])
        var news = target("home")
        news.isPulse = true
        let chat = AppIconBadge.Chat(ids: ["home"], waits: false), came = Date(timeIntervalSinceNow: -100)
        XCTAssertEqual(false, appState.quietIsThrough(chat, target: news, deliveredAt: came))
        appState.pulseFeedAppliedAt = (appState.activeDashboardID, Date())
        appState.pulseUnseen = 1
        XCTAssertEqual(false, appState.quietIsThrough(chat, target: news, deliveredAt: came))
        appState.pulseUnseen = 0
        XCTAssertEqual(true, appState.quietIsThrough(chat, target: news, deliveredAt: came))
        XCTAssertEqual(false, appState.quietIsThrough(chat, target: news, deliveredAt: Date(timeIntervalSinceNow: 5)))
    }
}
