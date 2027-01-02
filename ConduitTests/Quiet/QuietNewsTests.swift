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

/// A bot's main chat opens from the last answer about where it is.
@MainActor
final class QuietMainChatLookupTests: XCTestCase {
    private func bot(_ chat: String?, tip: String? = nil) -> BotProfile {
        BotProfile(name: chat == "another" ? "sorrel" : "juniper", botTitle: nil, displayName: "Juniper", profileDescription: "",
                   model: nil, provider: nil, hasAvatar: false, isPinned: false, isHiddenByMeta: false, appearanceColor: nil,
                   canonicalSession: chat.map { BotCanonicalSession(id: $0, resolvedID: tip, lastActive: nil, preview: nil) },
                   lastActive: nil)
    }

    private func client() -> HermesClient {
        HermesClient(connection: HermesConnection(baseUrl: "https://127.0.0.9:1", ticket: "test"), profile: "default")
    }

    private let row = BotChatLookupRow(id: "root", resolvedID: "tip", title: BotMode.canonicalChatTitle)

    func testTheLastAnswerIsKeptForTheSameChatOnTheSameHermes() {
        let lookup = QuietMainChatLookup(), hermes = client()
        XCTAssertNil(lookup.answer(for: bot("root"), client: hermes, epoch: 1))
        lookup.keep([row], for: bot("root"), client: hermes, epoch: 1)
        XCTAssertEqual(lookup.answer(for: bot("root"), client: hermes, epoch: 1), [row])
        // Another list of bots, another Hermes, or a chat that moved on: asked again.
        XCTAssertNil(lookup.answer(for: bot("root"), client: hermes, epoch: 2))
        XCTAssertNil(lookup.answer(for: bot("root"), client: client(), epoch: 1))
        XCTAssertNil(lookup.answer(for: bot("root", tip: "newer"), client: hermes, epoch: 1))
        XCTAssertNil(lookup.answer(for: bot("another"), client: hermes, epoch: 1))
    }

    func testAnAnswerThatOpensNoChatIsNotKept() {
        let lookup = QuietMainChatLookup(), hermes = client()
        lookup.keep([], for: bot(nil), client: hermes, epoch: 1)
        XCTAssertNil(lookup.answer(for: bot(nil), client: hermes, epoch: 1))
        lookup.keep([BotChatLookupRow(id: "stray", title: "Some other chat")], for: bot(nil), client: hermes, epoch: 1)
        XCTAssertNil(lookup.answer(for: bot(nil), client: hermes, epoch: 1))
        lookup.keep([row], for: bot("root"), client: hermes, epoch: 1)
        lookup.forget(bot("root"))
        XCTAssertNil(lookup.answer(for: bot("root"), client: hermes, epoch: 1))
    }

    func testTheChatAnAnswerOpensIsTheOneUpstreamOpens() {
        XCTAssertEqual(QuietMainChatLookup.chat(in: [row], for: bot("root")), ["root", "tip"])
        XCTAssertNil(QuietMainChatLookup.chat(in: [], for: bot("root")))
    }
}

/// Where a sent message stops.
@MainActor
final class QuietSentMessageStopTests: XCTestCase {
    private var before: Any?

    override func setUp() {
        before = UserDefaults.standard.object(forKey: QuietPreference.key)
        UserDefaults.standard.set(true, forKey: QuietPreference.key)
    }

    override func tearDown() {
        UserDefaults.standard.set(before, forKey: QuietPreference.key)
    }

    func testASentMessageStopsRightUnderTheHeader() {
        // A row's gap under a Mac's toolbar; on a phone close under the
        // bot's name, so the message before it isn't left standing whole.
        XCTAssertEqual(TranscriptScroller.replyStartTopGap,
                       QuietMac.isMac ? TranscriptLayout.rowGap : TranscriptScroller.quietPhoneTopGap)
        UserDefaults.standard.set(false, forKey: QuietPreference.key)
        XCTAssertEqual(TranscriptScroller.replyStartTopGap, 37, "upstream's own stop, with Quiet off")
    }

    func testTheGlideEndsOnTheDotAndIsMostlyThereInHalfItsTime() {
        XCTAssertEqual(QuietGlide.progress(0), 0, accuracy: 0.0001)
        XCTAssertEqual(QuietGlide.progress(1), 1)
        XCTAssertGreaterThan(QuietGlide.progress(0.5), 0.8)
        XCTAssertLessThan(QuietGlide.progress(0.999), 1.0001)
        var last = 0.0
        for step in 1...20 {
            let now = QuietGlide.progress(Double(step) / 20)
            XCTAssertGreaterThanOrEqual(now, last, "never back")
            last = now
        }
    }

    func testASendIsComingUntilItsMessageLands() {
        let landing = QuietSendLanding.shared
        landing.landed()
        XCTAssertFalse(landing.isComing)
        landing.sendBegan()
        XCTAssertTrue(landing.isComing)
        landing.landed()
        XCTAssertFalse(landing.isComing)
    }
}

/// How far a bot's main chat was read, between devices.
@MainActor
final class QuietBotReadsTests: XCTestCase {
    func testAChatReadToItsEndIsToldByItsNewestMessage() {
        XCTAssertEqual(QuietBotReads.told(seen: 900, activity: 500), 500)
        XCTAssertEqual(QuietBotReads.told(seen: 1200, activity: 500), 500, "looked at again: nothing to send")
        XCTAssertEqual(QuietBotReads.told(seen: 400, activity: 500), 400, "left before the newest message")
        XCTAssertNil(QuietBotReads.told(seen: nil, activity: 500))
    }

    func testOnlyALaterReadIsTaken() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(QuietBotReads.taken(500, seen: 400, now: now)?.timeIntervalSince1970, 500)
        XCTAssertNil(QuietBotReads.taken(300, seen: 400, now: now))
        XCTAssertNil(QuietBotReads.taken(nil, seen: 400, now: now), "gone from the host: this device's stays")
        XCTAssertEqual(QuietBotReads.taken(5000, seen: nil, now: now), now, "never in the future")
    }

    func testOnlyNamesThePluginTakesAreSent() {
        XCTAssertEqual(QuietBotReads.key("Better-Rail"), "quiet.seen.better-rail")
        XCTAssertNil(QuietBotReads.key("two words"))
    }

    func testANotificationStopsCallingOnceItsBotWasOpened() throws {
        let suite = "QuietBotReadsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let came = Date(timeIntervalSince1970: 1000)
        let news = QuietNews(defaults: defaults)
        XCTAssertFalse(news.hasVisited("juniper", since: came))
        news.visit("juniper", at: came.addingTimeInterval(-60))
        XCTAssertFalse(news.hasVisited("juniper", since: came))
        news.visit("juniper", at: came.addingTimeInterval(60))
        XCTAssertTrue(news.hasVisited("juniper", since: came))
        XCTAssertFalse(news.hasVisited("atlas", since: came))
        XCTAssertTrue(QuietNews(defaults: defaults).hasVisited("juniper", since: came), "after a restart too")
    }

    func testABotsDotGoesAsSoonAsItIsOnScreen() throws {
        let suite = "QuietBotReadsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let news = QuietNews(defaults: defaults)
        news.note(.init(agents: ["Juniper", "atlas"]))
        news.visit("juniper")
        XCTAssertEqual(news.unseen.agents, ["atlas"], "not at the next count of the notifications")
        XCTAssertTrue(news.hasVisited("Juniper", since: Date(timeIntervalSinceNow: -5)), "one bot, however it is written")
    }

    /// A look at a bot too short for the notifications to be counted again.
    func testTheShellNotesTheBotOnScreenByItself() throws {
        try XCTSkipUnless(UIApplication.shared.applicationState == .active)
        let appState = AppState()
        appState.activeProfile = "juniper-\(UUID().uuidString.prefix(8))"
        let came = Date(timeIntervalSinceNow: -5), before = QuietNews.shared.unseen
        addTeardownBlock { @MainActor in QuietNews.shared.note(before) }
        QuietNews.shared.note(.init(agents: [appState.activeProfile, "atlas"]))
        QuietShellModel().follow(appState)
        XCTAssertEqual(QuietNews.shared.unseen.agents, ["atlas"])
        XCTAssertTrue(QuietNews.shared.hasVisited(appState.activeProfile, since: came))
    }

    func testAReportReadInTheChatIsItsNotificationsAnswer() throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        func said(_ words: String) -> ChatMessage {
            ChatMessage(id: UUID().uuidString, role: .user, content: words, timestamp: ISO8601DateFormatter().string(from: at))
        }
        let report = #"[Cron job "kiln-daily-check" report: shown in the chat, no reply asked for]"# + "\nAll quiet."
        let reports = QuietChatReport.all(in: [said("Hello"), said(report)])
        XCTAssertEqual(reports.map(\.job), ["kiln-daily-check"])
        let found = try XCTUnwrap(reports.first)
        func answer(_ title: String, after: TimeInterval) -> QuietJobAnswer {
            QuietJobAnswer(id: "cron_k_20270101_080000", profile: nil, title: title, date: at.addingTimeInterval(after))
        }
        XCTAssertTrue(found.tells(answer("kiln-daily-check", after: 20), job: nil))
        XCTAssertTrue(found.tells(answer("Cron", after: 20), job: "Kiln daily check"))
        XCTAssertFalse(found.tells(answer("kiln-daily-check", after: 86_400), job: nil), "the next day's is another")
        XCTAssertFalse(found.tells(answer("Ferries", after: 20), job: nil))
    }
}

/// Hermes' own notes aren't an item's headline.
final class QuietFeedNoticeTests: XCTestCase {
    private let notice = "⚠️ Provider fallback: one/model unavailable; using other/model for this response."

    func testTheWordsUnderANoticeOpenTheItem() {
        let said = QuietFeedItem.withoutNotice(notice, AttributedString("Six new charges\nThe largest was the kiln."))
        XCTAssertEqual(said.title, "Six new charges")
        XCTAssertEqual(String(said.body.characters), "The largest was the kiln.")
    }

    func testANoticeAtTheHeadOfTheWordsGoes() {
        let said = QuietFeedItem.withoutNotice("Six new charges", AttributedString(notice + "\nThe largest was the kiln."))
        XCTAssertEqual(said.title, "Six new charges")
        XCTAssertEqual(String(said.body.characters), "The largest was the kiln.")
    }

    func testAnItemThatSaysNothingElseKeepsItsTitle() {
        XCTAssertEqual(QuietFeedItem.withoutNotice(notice, AttributedString()).title, notice)
        XCTAssertEqual(QuietFeedItem.withoutNotice("Provider news: a new kiln", AttributedString("Words")).title, "Provider news: a new kiln")
    }
}
