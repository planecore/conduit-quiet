import XCTest
@testable import Conduit

final class QuietPagesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_200_000)

    // MARK: The agent's lists

    private let answer = """
    Here you go:
    ```json
    {"items": [{"emoji": "🔵", "title": "One", "body": "See [this](https://example.com)", "why": "You asked",
      "card": {"title": "Dates", "rows": [{"label": "Mon", "text": "Start"}, {"label": "x"}]}},
     {"title": "  "}, {"title": "Two", "theme": "Home", "start": "Do it"}]}
    ```
    """

    func testAnAnswerBecomesItemsAndRowsWithoutATitleAreLeftOut() throws {
        let items = try XCTUnwrap(QuietDigestReader.items(in: answer, run: "r", date: now))
        XCTAssertEqual(items.map(\.title), ["One", "Two"])
        XCTAssertEqual(items[0].card?.rows, [.init(label: "Mon", text: "Start")])
        XCTAssertEqual(items[1].theme, "Home")
        XCTAssertEqual(items[1].start, "Do it")
        XCTAssertEqual(Set(items.map(\.id)).count, 2)
    }

    func testAnAnswerWithoutAFenceIsReadAndProseIsNot() {
        XCTAssertEqual(QuietDigestReader.items(in: "Sure. {\"items\": [{\"title\": \"A\"}]} Done", run: "r", date: now)?.count, 1)
        XCTAssertEqual(QuietDigestReader.items(in: "{\"items\": []}", run: "r", date: now), [])
        XCTAssertNil(QuietDigestReader.items(in: "Nothing worth your time today.", run: "r", date: now))
    }

    func testABriefSurvivesTheJobsPrompt() {
        var brief = QuietDigestBrief(request: "First,\nand # second")
        brief.like("Second\ntopic")
        brief.like("First")
        brief.decline("Stocks")
        brief.accept("Album")
        for kind in QuietDigestKind.allCases {
            XCTAssertEqual(QuietDigestBrief(prompt: brief.prompt(for: kind)), brief)
        }
        XCTAssertEqual(brief.liked, ["First", "Second topic"])
        XCTAssertTrue(brief.isSettled("Stocks"))
        XCTAssertTrue(brief.isSettled("Album"))
        XCTAssertFalse(brief.isSettled("First"))
    }

    func testABriefRemembersOnlySoMuchAndDecliningTakesALikeBack() {
        var brief = QuietDigestBrief()
        for index in 0..<50 { brief.like("Item \(index)") }
        XCTAssertEqual(brief.liked.count, QuietDigestBrief.remembered)
        XCTAssertEqual(brief.liked.first, "Item 49")
        brief.decline("Item 49")
        XCTAssertFalse(brief.isLiked("Item 49"))
    }

    func testRunsWithoutAChatAreLeftOut() {
        let rows = QuietRunRow.rows(in: ["runs": [
            ["id": "a", "started_at": 10, "source": "cron"], ["id": "b", "started_at": 11, "source": "cron_output"], ["id": "c"],
        ]])
        XCTAssertEqual(rows, [QuietRunRow(id: "a", date: Date(timeIntervalSince1970: 10))])
    }

    // MARK: Edits reach Hermes

    @MainActor
    private final class Source: QuietDigestSource {
        var kept: QuietDigestBrief?
        var saves: [QuietDigestBrief] = []
        var generated = 0
        var fails = false
        var list: [QuietDigestRun] = []
        struct Refused: Error {}

        func brief(_ kind: QuietDigestKind) async throws -> QuietDigestBrief? { kept }
        func keptRuns(_ kind: QuietDigestKind) -> [QuietDigestRun] { [] }
        func runs(_ kind: QuietDigestKind) async throws -> [QuietDigestRun] { list }
        func save(_ brief: QuietDigestBrief, _ kind: QuietDigestKind) async throws {
            if fails { throw Refused() }
            saves.append(brief)
            kept = brief
        }
        func generate(_ kind: QuietDigestKind) async throws {
            generated += 1
            list = [QuietDigestRun(id: "new", date: Date(), items: [])]
        }
    }

    @MainActor
    private func settle(_ condition: @escaping () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @MainActor
    func testIdeaChoicesAreSavedOverWhatHermesHolds() async {
        let source = Source(), model = QuietDigestModel(kind: .ideas)
        source.kept = QuietDigestBrief()
        model.follow(source, scope: "a")
        await model.load()
        // Another device liked something since.
        source.kept?.like("Elsewhere")
        model.change { $0.decline("Stocks") }
        model.change { $0.accept("Album") }
        XCTAssertTrue(model.brief?.isSettled("Stocks") == true, "shows at once")
        await settle { source.kept?.accepted == ["Album"] }
        XCTAssertEqual(source.kept?.liked, ["Elsewhere"])
        XCTAssertEqual(source.kept?.declined, ["Stocks"])
        XCTAssertEqual(source.kept?.accepted, ["Album"])
    }

    @MainActor
    func testAChoiceThatCannotBeSavedIsTakenBack() async {
        let source = Source(), model = QuietDigestModel(kind: .feed)
        source.kept = QuietDigestBrief(request: "x")
        model.follow(source, scope: "a")
        await model.load()
        source.fails = true
        model.change { $0.like("One") }
        await settle { model.saveFailed && model.brief?.isLiked("One") == false }
        XCTAssertTrue(model.saveFailed)
        XCTAssertEqual(model.brief?.isLiked("One"), false)
    }

    @MainActor
    func testGenerateKeepsTheRequestThenRunsTheJobAndWaitsForIt() async {
        let source = Source(), model = QuietDigestModel(kind: .feed)
        model.pollEvery = .milliseconds(5)
        model.follow(source, scope: "a")
        let asked = await model.write(request: "First")
        XCTAssertTrue(asked)
        XCTAssertEqual(source.saves.map(\.request), ["First"])
        XCTAssertEqual(source.generated, 1)
        await settle { !model.isWriting }
        XCTAssertEqual(model.runs.map(\.id), ["new"])
    }

    // MARK: Feed

    private func card(_ id: Int, kind: String = "followup", at seconds: Double, _ more: [String: Any] = [:]) -> PulseCard {
        PulseCard(json: ["id": id, "kind": kind, "title": "Card \(id)", "news": "News", "created_at": seconds]
            .merging(more) { $1 })!
    }

    private func report(_ id: String, at date: Date) throws -> FeedReportRow {
        let raw: [String: Any] = ["id": id, "feed": "f", "feed_name": "Backups", "title": "✅ Done",
                                  "at": ISO8601DateFormatter().string(from: date)]
        return FeedReportRow(source: FeedSource(profile: "default"), report: try XCTUnwrap(FeedReport(raw)))
    }

    func testTheFeedIsNewestFirstAndKeepsTheOrderOfWhatWasWrittenTogether() {
        let written = QuietDigestReader.items(in: answer, run: "r", date: now)!.map(QuietFeedItem.init)
        let cards = [card(1, at: now.timeIntervalSince1970 - 60), card(2, at: now.timeIntervalSince1970 + 60)]
            .compactMap(QuietFeedItem.init)
        XCTAssertEqual(QuietFeedItem.merged([written, cards]).map(\.title), ["Card 2", "One", "Two", "Card 1"])
    }

    func testDoneHeldAndSuggestedCardsStayOutOfTheFeed() {
        XCTAssertNil(QuietFeedItem(card(1, at: 1, ["done_at": 5])))
        XCTAssertNil(QuietFeedItem(card(2, at: 1, ["level": "brief"])))
        XCTAssertNil(QuietFeedItem(card(3, kind: "proposal", at: 1)))
        XCTAssertNotNil(QuietFeedItem(card(4, at: 1)))
    }

    func testAnEmojiThatStartsATitleStandsBesideIt() {
        XCTAssertEqual(QuietEmoji.leading(of: "🔵 First").emoji, "🔵")
        XCTAssertEqual(QuietEmoji.leading(of: "🔵 First").rest, "First")
        XCTAssertNil(QuietEmoji.leading(of: "3 things").emoji)
        XCTAssertNil(QuietEmoji.leading(of: "🔵").emoji)
    }

    func testAHebrewTextReadsFromTheRight() {
        XCTAssertEqual(QuietTextDirection.isRightToLeft("12 פריטים"), true)
        XCTAssertEqual(QuietTextDirection.isRightToLeft("🔵 First"), false)
        XCTAssertNil(QuietTextDirection.isRightToLeft("123 …"))
    }

    // MARK: Ideas

    func testIdeasGroupByThemeOnceEachWithoutWhatWasSettled() {
        func run(_ id: String, _ date: Date, _ titles: [(String, String)]) -> QuietDigestRun {
            QuietDigestRun(id: id, date: date, items: titles.enumerated().map {
                QuietDigestItem(id: "\(id)\($0.offset)", title: $0.element.0, body: "", theme: $0.element.1, date: date)
            })
        }
        var brief = QuietDigestBrief()
        brief.decline("Stocks")
        let sections = QuietIdea.sections(
            runs: [run("old", now - 100, [("Album", "Old name"), ("Trip", "Travel")]),
                   run("new", now, [("Album", "Family"), ("Stocks", "Money"), ("Gift", "Family")])],
            cards: [], brief: brief
        )
        XCTAssertEqual(sections.map(\.title), ["Family", "Travel"])
        XCTAssertEqual(sections[0].ideas.map(\.title), ["Album", "Gift"])
    }

    // MARK: Goals

    private func job(next: Double?, last: Double?, enabled: Bool = true, state: String? = nil, error: String? = nil) -> CronJob {
        func time(_ hours: Double) -> String { ISO8601DateFormatter().string(from: now + hours * 3_600) }
        return CronJob(enabled: enabled, id: "j", lastError: error, lastRunAt: last.map(time), name: "Job",
                       nextRunAt: next.map(time), state: state)
    }

    func testAJobsLineSaysWhatHappenedAndWhatComesNext() {
        func text(_ hours: Double) -> String { CronScheduleText.runTimeText(now + hours * 3_600, now: now) }
        XCTAssertEqual(QuietGoal.status(of: job(next: 3, last: -2), now: now), "Last checked \(text(-2)). Next: \(text(3)).")
        XCTAssertEqual(QuietGoal.status(of: job(next: 3, last: nil), now: now), "Hasn't run yet. Next: \(text(3)).")
        XCTAssertEqual(QuietGoal.status(of: job(next: nil, last: -2, error: "x"), now: now), "Last run, \(text(-2)), didn't work.")
        XCTAssertEqual(QuietGoal.status(of: job(next: 3, last: nil, enabled: false), now: now), "Paused. Hasn't run yet.")
        XCTAssertEqual(QuietGoal.status(of: job(next: nil, last: -2, state: "completed"), now: now), "Finished \(text(-2)).")
        // A next run already past says nothing.
        XCTAssertEqual(QuietGoal.status(of: job(next: -1, last: -2), now: now), "Last checked \(text(-2)).")
    }

    private func work(_ ref: String, _ status: String, _ more: [String: Any] = [:]) -> BotWorkItem {
        BotWorkItem(row: ["ref": ref, "kind": "workstream", "status": status, "title": ref, "manage": ["resolve"]]
            .merging(more) { $1 })!
    }

    func testGoalsPutWhatGoesOnFirstAndLeaveQuietsOwnJobsOut() {
        var feed = job(next: 1, last: nil)
        feed.name = QuietDigestKind.feed.jobName
        let goals = QuietGoal.all(jobs: [job(next: 1, last: nil, enabled: false), feed], work: [work("w", "running")], now: now)
        XCTAssertEqual(goals.map(\.id), ["work|w", "job|j"])
        XCTAssertEqual(goals.map(\.isTicked), [false, true])
        XCTAssertEqual(QuietGoal.shown(goals, kept: [], showsAll: false).rows.map(\.id), ["work|w"])
        XCTAssertEqual(QuietGoal.shown(goals, kept: [], showsAll: false).hidden, 1)
        XCTAssertEqual(QuietGoal.shown(goals, kept: ["job|j"], showsAll: false).hidden, 0)
        XCTAssertEqual(QuietGoal.shown(goals, kept: [], showsAll: true).rows.count, 2)
    }

    func testWorkSaysWhatItIsOnThenWhatCameOfIt() {
        let steps: [[String: Any]] = [["step": "Ask", "state": "done"], ["step": "Book", "state": "doing"]]
        XCTAssertEqual(QuietGoal.status(of: work("w", "running", ["checklist": steps])), "Book")
        XCTAssertEqual(QuietGoal.status(of: work("w", "ready", ["result": "Two\nfit"])), "Two fit")
        XCTAssertEqual(QuietGoal.status(of: work("w", "needs_you")), "Needs you.")
        XCTAssertEqual(QuietGoal(work("w", "running", ["checklist": steps])).steps.map(\.isDone), [true, false])
    }

    // MARK: Library

    private let base = URL(string: "https://artifacts.example.com")!

    func testTheSitesListIsNewestFirstInJerusalemTimeAndStaysOnTheSite() throws {
        let data = Data("""
        [{"name":"a","title":"A","description":"d","public":true,"url":"/a","updated":"2026-07-01T10:00:00","shared_with":["x@example.com"]},
         {"name":"b","title":"","url":"https://artifacts.example.com/b","updated":"2026-07-02T10:00:00.123456"},
         {"name":"c","url":"https://elsewhere.example/c"}, {"title":"no name"}]
        """.utf8)
        let apps = try QuietArtifactSite.decode(data, base: base)
        XCTAssertEqual(apps.map(\.name), ["b", "a"])
        XCTAssertEqual(apps.map(\.title), ["b", "A"])
        XCTAssertEqual(apps[1].url.absoluteString, "https://artifacts.example.com/a")
        // Summer time there is three hours ahead.
        XCTAssertEqual(apps[1].updated, ISO8601DateFormatter().date(from: "2026-07-01T07:00:00Z"))
        XCTAssertThrowsError(try QuietArtifactSite.decode(Data("<html>".utf8), base: base))
    }

    func testCloudflaresRedirectAndRefusalsMeanSignedOut() {
        let login = "https://team.cloudflareaccess.com/cdn-cgi/access/login"
        XCTAssertTrue(QuietArtifactSite.isSignedOut(status: 302, location: login))
        XCTAssertTrue(QuietArtifactSite.isSignedOut(status: 403, location: nil))
        XCTAssertFalse(QuietArtifactSite.isSignedOut(status: 302, location: "https://evilcloudflareaccess.com/"))
        XCTAssertFalse(QuietArtifactSite.isSignedOut(status: 500, location: nil))
    }

    func testOnlyTheSitesOwnCookieCounts() {
        func cookie(_ domain: String, _ value: String, name: String = "CF_Authorization") -> HTTPCookie {
            HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/"])!
        }
        let host = "artifacts.example.com"
        XCTAssertNil(QuietAccessCookie.value(in: [cookie("team.cloudflareaccess.com", "team"), cookie(host, "x", name: "other")], host: host))
        XCTAssertEqual(QuietAccessCookie.value(in: [cookie("team.cloudflareaccess.com", "team"), cookie(host, "mine")], host: host), "mine")
    }

    /// The Keychain refuses writes in an unsigned build; the sign-in the web
    /// view keeps is enough.
    @MainActor
    func testTheWebViewsSignInIsUsedWithoutTheKeychain() async throws {
        let host = "artifacts.quiet.test"
        let store = QuietArtifactSite.webStore.httpCookieStore
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: QuietAccessCookie.name, .value: "kept", .domain: host, .path: "/", .secure: "TRUE",
            .expires: Date().addingTimeInterval(600)
        ]))
        await store.setCookie(cookie)
        let found = await QuietAccessCookie.current(host: host)
        await store.deleteCookie(cookie)
        XCTAssertEqual(found, "kept")
    }

    func testACoverIsTakenAgainWhenThePageChangedOrAfterAWeek() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(QuietAppCovers.isStale(taken: nil, updated: nil, now: now))
        XCTAssertFalse(QuietAppCovers.isStale(taken: now - 60, updated: now - 120, now: now))
        XCTAssertTrue(QuietAppCovers.isStale(taken: now - 120, updated: now - 60, now: now))
        XCTAssertTrue(QuietAppCovers.isStale(taken: now - 8 * 86_400, updated: nil, now: now))
    }

    @MainActor
    func testCoversOfAppsThatLeftAreRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = try XCTUnwrap(URL(string: "https://a.example.com/trips/"))
        let gone = try XCTUnwrap(URL(string: "https://a.example.com/../old/"))
        for url in [kept, gone] {
            XCTAssertFalse(QuietAppCovers.fileName(url).contains("/"))
            try Data().write(to: folder.appending(path: QuietAppCovers.fileName(url) + "-light.jpg"))
        }
        let app = QuietSiteApp(name: "trips", title: "Trips", detail: "", isPublic: false, url: kept, updated: nil)
        QuietAppCovers(folder: folder).removeOthers(than: [app])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path),
                       [QuietAppCovers.fileName(kept) + "-light.jpg"])
    }

    func testThereIsNoSiteUntilItsAddressIsTypedIn() throws {
        let suite = "QuietPagesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(QuietArtifactSite.base(defaults))
        defaults.set("http://a.example.com", forKey: QuietArtifactSite.addressKey)
        XCTAssertNil(QuietArtifactSite.base(defaults))
        defaults.set("https://a.example.com", forKey: QuietArtifactSite.addressKey)
        XCTAssertEqual(QuietArtifactSite.base(defaults)?.absoluteString, "https://a.example.com")
    }

    func testTheSitesAddressMustBeHTTPS() {
        XCTAssertEqual(QuietArtifactSite.url(" https://A.example.com/path?q=1 ")?.absoluteString, "https://a.example.com")
        XCTAssertNil(QuietArtifactSite.url("http://a.example.com"))
        XCTAssertNil(QuietArtifactSite.url("a.example.com"))
    }

    @MainActor
    func testSpacesKeepTheirOrderAndFollowNewTitles() throws {
        let suite = "QuietPagesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func space(_ name: String, title: String? = nil) -> QuietSpace {
            QuietSpace(QuietSiteApp(name: name, title: title ?? name, detail: "", isPublic: false,
                                    url: base.appending(path: name), updated: nil))
        }
        let spaces = QuietSpaces(defaults: defaults)
        ["a", "b", "c"].forEach { spaces.toggle(space($0)) }
        spaces.move(from: [2], to: 0)
        spaces.toggle(space("a"))
        spaces.refresh(with: [space("b", title: "🟢 Page")])
        let kept = QuietSpaces(defaults: defaults).pinned
        XCTAssertEqual(kept.map(\.ref), ["c", "b"])
        XCTAssertEqual(kept[1].emoji, "🟢")
        XCTAssertEqual(kept[1].name, "Page")
    }

    // MARK: Suggested replies

    func testAQuestionWithChoicesIsDrawnAsQuickReplies() {
        func ask(_ question: ClarifyQuestion) -> ClarifyActivity {
            ClarifyActivity(requestId: "r", questions: [question])
        }
        let choices = [ClarifyChoice(label: "Yes", value: "y")]
        XCTAssertTrue(QuietQuestionMessage.draws(ask(ClarifyQuestion(id: "q", question: "?", choices: choices))))
        XCTAssertFalse(QuietQuestionMessage.draws(ask(ClarifyQuestion(id: "q", question: "?", choices: []))))
        XCTAssertFalse(QuietQuestionMessage.draws(ask(ClarifyQuestion(id: "q", question: "?", choices: choices, multiSelect: true))))
    }
}
