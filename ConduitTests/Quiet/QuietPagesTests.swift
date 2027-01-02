import SwiftUI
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
        var refusesRuns = false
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
            if refusesRuns { throw Refused() }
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
        await settle { !model.isWriting }
        XCTAssertEqual(source.generated, 1)
        XCTAssertEqual(model.runs.map(\.id), ["new"])
    }

    /// Only what couldn't be kept is an error: a run Hermes won't start now
    /// leaves the list in place.
    @MainActor
    func testARunThatIsRefusedLeavesTheListKept() async {
        let source = Source(), model = QuietDigestModel(kind: .ideas)
        model.pollEvery = .seconds(60)
        source.refusesRuns = true
        model.follow(source, scope: "a")
        let kept = await model.write(request: nil)
        XCTAssertTrue(kept)
        await settle { model.runFailed }
        XCTAssertTrue(model.runFailed)
        XCTAssertFalse(model.isWriting)
        XCTAssertNotNil(model.brief)
    }

    func testIdeasAreForAllTheAgentsAndNameOne() throws {
        let team = [QuietTeammate(id: "default", name: "Ada", role: "Home\nand family"),
                    QuietTeammate(id: "work", name: "Bo", role: "")]
        var brief = QuietDigestBrief()
        brief.decline("Stocks")
        let prompt = brief.prompt(for: .ideas, team: team)
        XCTAssertTrue(prompt.contains("- default: Ada, Home and family\n- work: Bo"))
        XCTAssertEqual(QuietDigestBrief(prompt: prompt).declined, ["Stocks"])
        XCTAssertEqual(QuietDigestBrief(prompt: prompt).liked, [], "the agents aren't taken for titles")
        XCTAssertEqual(brief.prompt(for: .ideas, team: [team[0]]), brief.prompt(for: .ideas), "one agent needs no list")
        let items = try XCTUnwrap(QuietDigestReader.items(in: #"{"items":[{"title":"A","agent":"work"}]}"#, run: "r", date: now))
        XCTAssertEqual(QuietIdea(items[0]).agent, "work")
        XCTAssertEqual(QuietJobDigestSource.searchOrder(["work", "default"], first: "default"), ["default", "work"])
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

    func testTheFeedToldForAllTheAgentsAsksForNoAgentPerItem() {
        let team = [QuietTeammate(id: "default", name: "Ada", role: ""), QuietTeammate(id: "work", name: "Bo", role: "")]
        let prompt = QuietDigestBrief(request: "First").prompt(for: .feed, team: team)
        XCTAssertTrue(prompt.contains("- work: Bo"))
        XCTAssertFalse(prompt.contains("Give each idea"))
        // Before Hermes has said who its agents are, those it was for stay.
        XCTAssertEqual(QuietDigestBrief(prompt: prompt).prompt(for: .feed), prompt)
    }

    func testListsFromWhenEachAgentHadItsOwnBecomeOne() {
        var first = QuietDigestBrief(request: QuietDigestBrief.defaultFeedRequest), second = QuietDigestBrief(request: "First")
        first.like("A")
        first.decline("B")
        second.like("B")
        second.like("C")
        let all = QuietDigestBrief.merged([first, second])
        XCTAssertEqual(all.request, "First", "the words nobody chose give way")
        XCTAssertEqual(all.liked, ["A", "C"])
        XCTAssertEqual(all.declined, ["B"])
        second.request = "Second"
        first.request = "First"
        XCTAssertEqual(QuietDigestBrief.merged([first, second, first]).request, "First\n\nSecond")

        func run(_ id: String, _ age: TimeInterval) -> QuietDigestRun { QuietDigestRun(id: id, date: now - age, items: []) }
        let runs = QuietJobDigestSource.newest([run("b", 20), run("a", 10), run("b", 20)] + (0..<9).map { run("\($0)", 100) })
        XCTAssertEqual(runs.prefix(2).map(\.id), ["a", "b"])
        XCTAssertEqual(runs.count, 7)
    }

    /// Hermes with a job list for each agent, as its dashboard answers.
    @MainActor
    private final class Hermes {
        var jobs: [String: [[String: Any]]] = [:]
        var changes: [String] = []
        /// Called as each request arrives.
        var onRequest: (String, String) -> Void = { _, _ in }

        func answer(_ path: String, _ method: String, _ body: [String: Any]?) async throws -> [String: Any] {
            // Others get their turn, as they would over a network.
            await Task.yield()
            onRequest(method, path)
            let url = try XCTUnwrap(URLComponents(string: path))
            let agent = try XCTUnwrap(url.queryItems?.first { $0.name == "profile" }?.value)
            let steps = url.path.split(separator: "/").dropFirst(3).map(String.init)
            if method != "GET" { changes.append(([method, agent] + steps).joined(separator: " ")) }
            guard let id = steps.first else {
                if method == "POST" {
                    jobs[agent, default: []].append((body ?? [:]).merging([
                        "id": "made-\(agent)", "enabled": true, "schedule": ["kind": "cron", "expr": body?["schedule"]],
                    ]) { $1 })
                }
                return ["_array": jobs[agent] ?? []]
            }
            if steps.last == "runs" { return ["runs": [["id": "run-\(id)", "started_at": id == "old" ? 100 : 200]]] }
            guard let index = jobs[agent]?.firstIndex(where: { $0["id"] as? String == id }) else { throw URLError(.badServerResponse) }
            switch steps.last {
            case "pause": jobs[agent]?[index]["enabled"] = false
            case "resume": jobs[agent]?[index]["enabled"] = true
            default: jobs[agent]?[index].merge(body?["updates"] as? [String: Any] ?? [:]) { $1 }
            }
            return [:]
        }
    }

    @MainActor
    private func host(_ agents: [String]) -> AppState {
        let operations = ChatResumeLifecycleOperations(
            loadCatalog: { _, _ in [] }, openSession: { _, _, _ in throw HermesError.notConnected },
            persistedTranscript: { id, _, _ in
                .payload(["messages": [["id": 1, "role": "assistant", "content": #"{"items":[{"title":"\#(id)"}]}"#]]])
            },
            refreshContext: { _, _ in }, loadBotRoster: {}
        )
        let appState = AppState(defaults: makeScratchDefaults("QuietDigests"), loadSavedConnection: false,
                                chatResumeLifecycleOperations: operations)
        appState.botModePhase = .available
        appState.botRoster = agents.map { name in
            var bot = BotProfile(name: name, botTitle: nil, displayName: name.capitalized, profileDescription: "", model: nil,
                                 provider: nil, hasAvatar: false, isPinned: false, isHiddenByMeta: false,
                                 appearanceColor: nil, canonicalSession: nil, lastActive: nil)
            bot.isDefault = name == "home"
            return bot
        }
        return appState
    }

    @MainActor
    func testEachAgentsOwnFeedBecomesOneForAllOfThem() async throws {
        let hermes = Hermes(), appState = host(["work", "home"])
        QuietRunStore(scope: appState.quietTeamScope).keep([], .feed)
        var brief = QuietDigestBrief(request: "First")
        brief.like("Third")
        hermes.jobs["work"] = [["id": "old", "name": "Quiet Feed", "enabled": true, "prompt": brief.prompt(for: .feed)]]
        let source = QuietJobDigestSource(appState: appState, defaults: makeScratchDefaults("QuietDigestHome"), hermes: hermes.answer)

        // The page can ask twice at once.
        async let one = source.brief(.feed)
        async let other = source.brief(.feed)
        let read = try await [one, other]
        XCTAssertEqual(read.map { $0?.request }, ["First", "First"])
        XCTAssertEqual(read[0]?.liked, ["Third"])
        XCTAssertEqual(hermes.changes, ["POST home", "POST work old pause"], "one job made, the old one only paused")
        let prompt = try XCTUnwrap(hermes.jobs["home"]?.first?["prompt"] as? String)
        XCTAssertTrue(prompt.contains("- home: Home") && prompt.contains("- work: Work"))

        let runs = try await source.runs(.feed)
        XCTAssertEqual(runs.flatMap(\.items).map(\.title), ["run-made-home", "run-old"], "what was written before stays")
        XCTAssertEqual(source.keptRuns(.feed), runs)
        QuietRunStore(scope: appState.quietTeamScope).keep([], .feed)
    }

    @MainActor
    func testADashboardSwitchInBetweenSendsNothingToTheOtherOne() async throws {
        let hermes = Hermes(), appState = host(["work", "home"])
        let (one, other) = (UUID(), UUID())
        appState.savedDashboardRegistry.activeDashboardID = one
        hermes.jobs["work"] = [["id": "old", "name": "Quiet Feed", "enabled": true, "prompt": ""]]
        // The switch ends while the old list's runs are read.
        hermes.onRequest = { [weak appState] _, path in
            if path.contains("/runs") { appState?.savedDashboardRegistry.activeDashboardID = other }
        }
        let source = QuietJobDigestSource(appState: appState, defaults: makeScratchDefaults("QuietDigestHome"), hermes: hermes.answer)
        do {
            _ = try await source.brief(.feed)
            XCTFail("the work was for the other dashboard")
        } catch {}
        XCTAssertEqual(hermes.changes, [], "nothing is made or paused there")
        withExtendedLifetime(appState) {}
    }

    @MainActor
    func testAListThePersonPausedStaysPaused() async throws {
        let hermes = Hermes(), appState = host(["home", "work"])
        hermes.jobs["work"] = [["id": "old", "name": "Quiet Ideas", "enabled": false, "prompt": ""]]
        let source = QuietJobDigestSource(appState: appState, defaults: makeScratchDefaults("QuietDigestHome"), hermes: hermes.answer)
        _ = try await source.brief(.ideas)
        XCTAssertFalse(hermes.changes.contains { $0.contains("resume") || $0.contains("pause") || $0 == "POST home" })
        XCTAssertNil(hermes.jobs["home"])
        withExtendedLifetime(appState) {}
    }

    // MARK: A prompt somebody wrote in

    private let pair = [QuietTeammate(id: "home", name: "Ada", role: ""), QuietTeammate(id: "work", name: "Bo", role: "Work")]

    /// The Feed's prompt as the version before the cards had it.
    private func olderPrompt(_ brief: QuietDigestBrief) -> String {
        let older = """
        Write the next items of the person's personal feed. Use what you know about them and look things up; \
        only include what is true, new since your last run and useful to them. Two to five items, best first; \
        none is fine when nothing is worth their time. Write in the language they write to you in.

        Answer with one fenced json block and nothing else:
        ```json
        {"items": [{"emoji": "🎾", "title": "One short sentence", "body": "One or two short sentences, 200 characters at most. Markdown links are fine.", \
        "why": "One sentence on why they are seeing this", \
        "image": "https://… the address of a picture", \
        "card": {"title": "Optional: a short timeline or list", "rows": [{"label": "Jan 13", "text": "What happens"}]}}]}
        ```
        Leave "card" out unless a few dates or facts read better as a list.
        Give "image" whenever you can: the picture the page you read shows for itself (its og:image), or a photo on it, \
        as a full https address you saw there. Never guess an address, and never use a logo or an icon. \
        When there is none, leave it out and link the page in "body".
        """
        return brief.prompt(for: .feed, team: pair).replacingOccurrences(of: QuietDigestBrief().prompt(for: .feed), with: older)
    }

    private func updated(_ old: String, _ change: (inout QuietDigestBrief) -> Void = { _ in }) -> String {
        var brief = QuietDigestBrief(prompt: old)
        change(&brief)
        return QuietDigestPrompt.updated(old, with: brief, for: .feed, team: pair)
    }

    private var tended: QuietDigestBrief {
        var brief = QuietDigestBrief(request: "Pottery, and ferries")
        brief.like("Kilns")
        brief.decline("Stocks")
        return brief
    }

    /// Changing what the job is asked for? Add the old words' size and hash
    /// to `QuietDigestPrompt.former`, or every Feed that has them is taken
    /// for one the person wrote, and then the new ones here.
    func testEarlierInstructionsAreKnown() {
        let now = Dictionary(uniqueKeysWithValues: QuietDigestKind.allCases.map { kind in
            let words = Data(QuietDigestBrief().prompt(for: kind).utf8)
            return (kind, "\(words.count) \(QuietMailAttachment.hash(words))")
        })
        XCTAssertEqual(now, [
            .feed: "3081 2fe19184b99b035ca731e17c8afe7c626a5e0f76ca4b00aebe8e9233fa37069a",
            .ideas: "623 cc1e3c4af882f407cdbdb76f27317881cf666fd9de13ad41064624c60f7467bc",
        ])
    }

    func testAnOlderPromptIsBroughtUpToDate() {
        let old = olderPrompt(tended)
        XCTAssertFalse(QuietDigestBrief(prompt: old).isOwn)
        XCTAssertEqual(updated(old), tended.prompt(for: .feed, team: pair))
    }

    func testWhatIsUpToDateStaysAsItIsAndListsGrowInPlace() {
        for brief in [QuietDigestBrief(), QuietDigestBrief(request: "Pottery"), tended] {
            let prompt = brief.prompt(for: .feed, team: pair)
            XCTAssertEqual(updated(prompt), prompt)
            var more = brief
            let change: (inout QuietDigestBrief) -> Void = { brief in
                brief.like("Glazes")
                brief.accept("A visit")
                brief.request = "Ferries"
            }
            change(&more)
            XCTAssertEqual(updated(prompt, change), more.prompt(for: .feed, team: pair))
            var none = brief
            (none.liked, none.declined, none.accepted, none.request) = ([], [], [], "")
            XCTAssertEqual(updated(prompt) { ($0.liked, $0.declined, $0.accepted, $0.request) = ([], [], [], "") }, none.prompt(for: .feed, team: pair))
            XCTAssertEqual(QuietDigestPrompt.updated(prompt, with: brief, for: .feed, team: [pair[0]]), brief.prompt(for: .feed))
        }
    }

    /// Anything beside the app's own words stays where it was put, whatever
    /// else changes.
    func testWordsWrittenIntoThePromptByHandStay() {
        let old = olderPrompt(tended)
        let edited = ("Write in Hebrew.\n\n" + old + "\n\nNever more than three items.")
            .replacingOccurrences(of: "REQUEST>>>", with: "REQUEST>>>\nNothing about my work.")
            .replacingOccurrences(of: "- Kilns", with: "- Kilns\nMore of those on Fridays.")
        XCTAssertFalse(QuietDigestBrief(prompt: edited).isOwn, "the app's words are all still there")
        let now = updated(edited) { $0.like("Glazes") }
        for words in ["Write in Hebrew.\n\nWrite the next", "REQUEST>>>\nNothing about my work.", "- Glazes\n- Kilns\nMore of those on Fridays.", "- Stocks\n\nNever more than three items."] {
            XCTAssertTrue(now.contains(words), words)
        }
        XCTAssertTrue(now.contains(#"{"type": "timeline""#), "and the new words are in")
        XCTAssertEqual(updated(now), now)
    }

    func testInstructionsChangedByHandAreLeftAlone() {
        let old = olderPrompt(tended).replacingOccurrences(of: "Two to five items", with: "One item")
        XCTAssertTrue(QuietDigestBrief(prompt: old).isOwn)
        // A like still goes in, and nothing else changes.
        XCTAssertEqual(updated(old) { $0.like("Glazes") }, old.replacingOccurrences(of: "- Kilns", with: "- Glazes\n- Kilns"))
        XCTAssertEqual(updated(old) { $0.request = "Ferries" }, old.replacingOccurrences(of: "Pottery, and ferries", with: "Ferries"))
        XCTAssertEqual(updated(old) { $0.takesOurs = true }, tended.prompt(for: .feed, team: pair), "until the person takes the app's")
    }

    func testARequestWithoutItsMarksIsStillTheRequest() {
        let bare = olderPrompt(tended).replacingOccurrences(of: "<<<REQUEST\n", with: "").replacingOccurrences(of: "\nREQUEST>>>", with: "")
        XCTAssertEqual(QuietDigestBrief(prompt: bare).request, "Pottery, and ferries")
        XCTAssertEqual(updated(bare), tended.prompt(for: .feed, team: pair))
        let half = olderPrompt(tended).replacingOccurrences(of: "\nREQUEST>>>", with: "")
        XCTAssertEqual(updated(half), tended.prompt(for: .feed, team: pair))
        // Words alone, with nothing of the app's.
        XCTAssertEqual(updated("Tell me about pottery."), "Tell me about pottery.\n\n" + QuietDigestBrief().prompt(for: .feed, team: pair).components(separatedBy: "\n\n").last!)
    }

    @MainActor
    func testOpeningTheFeedLeavesThePersonsPromptAlone() async throws {
        let hermes = Hermes(), appState = host(["home"])
        let own = olderPrompt(tended).replacingOccurrences(of: "Two to five items", with: "One item")
        hermes.jobs["home"] = [["id": "own-prompt", "name": "Quiet Feed", "enabled": true, "prompt": own]]
        let source = QuietJobDigestSource(appState: appState, defaults: makeScratchDefaults("QuietDigestHome"), hermes: hermes.answer)
        func prompt() -> String? { hermes.jobs["home"]?.first?["prompt"] as? String }
        let opened = try await source.brief(.feed)
        var brief = try XCTUnwrap(opened)
        XCTAssertTrue(brief.isOwn)
        XCTAssertEqual(prompt(), own)
        brief.like("Glazes")
        try await source.save(brief, .feed)
        XCTAssertEqual(prompt()?.contains("One item"), true)
        XCTAssertEqual(prompt()?.contains("- Glazes"), true)
        (brief.isOwn, brief.takesOurs) = (false, true)
        try await source.save(brief, .feed)
        XCTAssertEqual(prompt()?.contains("One item"), false)
        XCTAssertEqual(QuietDigestBrief(prompt: prompt() ?? "").liked, ["Glazes", "Kilns"])

        hermes.jobs["home"] = [["id": "older-prompt", "name": "Quiet Feed", "enabled": true, "prompt": olderPrompt(tended) + "\n\nNever sport."]]
        let other = QuietJobDigestSource(appState: appState, defaults: makeScratchDefaults("QuietDigestHome"), hermes: hermes.answer)
        _ = try await other.brief(.feed)
        XCTAssertEqual(prompt()?.contains(#"{"type": "timeline""#), true, "an older one is brought up to date")
        XCTAssertEqual(prompt()?.hasSuffix("Never sport."), true)
        withExtendedLifetime(appState) {}
    }

    // MARK: Pictures

    /// A card's pictures in the Feed, both kinds: from the web, and never from
    /// where the web sends the phone in its own network.
    @MainActor
    func testACardsPictureInTheFeedStaysOnTheOpenWeb() async throws {
        QuietFakeWeb.start()
        defer { QuietFakeWeb.stop() }
        func drawn(_ url: URL) async throws -> (row: Bool, header: Bool) {
            var seen = (row: false, header: false)
            let row = QuietCardPicture(url: url).frame(width: 100, height: 100)
            let header = RichCardImage(url: url, maxPixelSize: 200) { phase in
                if case .success(let image) = phase { image.resizable() } else { Color.clear }
            }
            .frame(width: 100, height: 100)
            let host = UIHostingController(rootView: VStack(spacing: 0) { row; header }.environment(\.quietGuardsPictures, true).ignoresSafeArea())
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 100, height: 200)
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            for _ in 0..<60 {
                try await Task.sleep(for: .milliseconds(50))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let shot = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                func isBlue(_ y: Int) -> Bool {
                    var pixel = [UInt8](repeating: 0, count: 4)
                    guard let point = shot.cgImage?.cropping(to: CGRect(x: 50, y: y, width: 1, height: 1)),
                          let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                    context.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    return pixel[2] > 200 && pixel[0] < 90
                }
                seen = (isBlue(50), isBlue(150))
                if seen == (true, true) { break }
            }
            return seen
        }
        let open = try await drawn(QuietFakeWeb.picture)
        XCTAssertTrue(open.row && open.header, "\(open)")
        let moved = try await drawn(QuietFakeWeb.moved)
        XCTAssertTrue(moved.row && moved.header, "on the open web it is followed: \(moved)")
        let inside = try await drawn(QuietFakeWeb.inward)
        XCTAssertFalse(inside.row || inside.header)
        XCTAssertTrue(QuietFakeWeb.asked.contains(QuietFakeWeb.inward))
        XCTAssertFalse(QuietFakeWeb.asked.contains(QuietFakeWeb.router), "the phone never calls its own network")
    }

    func testAnItemsPictureIsOnTheOpenWeb() throws {
        XCTAssertNotNil(QuietPictures.address("https://news.example.com/a.jpg"))
        for closed in ["http://example.com/a.jpg", "https://192.168.1.4/a.jpg", "https://localhost/a.jpg", "https://[::1]/a.jpg",
                       "https://box.example.ts.net/a.jpg", "https://me@example.com/a.jpg", "file:///a.jpg", "a.jpg", ""] {
            XCTAssertNil(QuietPictures.address(closed), closed)
        }
        let answer = #"{"items":[{"title":"A","image":"https://example.com/a.jpg"},{"title":"B","image":"a.jpg"},"#
            + #"{"title":"C","body":"[In](https://10.0.0.1/x) and [out](https://example.com/c)"}]}"#
        let items = try XCTUnwrap(QuietDigestReader.items(in: answer, run: "r", date: now)).map(QuietFeedItem.init)
        XCTAssertEqual(items.map(\.image?.absoluteString), ["https://example.com/a.jpg", nil, nil])
        XCTAssertEqual(items[2].page?.absoluteString, "https://example.com/c")
    }

    func testAnItemCanShowACardOfTheChats() throws {
        func item(_ card: String, title: String = "A", more: String = "") throws -> QuietDigestItem {
            let answer = #"{"items":[{"title":"\#(title)"\#(more),"card":\#(card)}]}"#
            return try XCTUnwrap(QuietDigestReader.items(in: answer, run: "r", date: now)?.first)
        }
        let stats = #""stats":[{"label":"Distance","value":"41 km","change":"+6 km"}]"#
        let shown = try item("{\"type\":\"stats\",\(stats)}", more: #","link":"https://example.com/p""#)
        XCTAssertNil(shown.card)
        // Kept with the run, and the same when read again.
        let again = try JSONDecoder().decode(QuietDigestItem.self, from: JSONEncoder().encode(shown))
        XCTAssertEqual(again, shown)
        let drawn = QuietFeedItem(again)
        XCTAssertEqual(drawn.card?.kind, .stats)
        XCTAssertEqual(drawn.summary, "Distance: 41 km, +6 km")
        XCTAssertEqual(drawn.page?.absoluteString, "https://example.com/p")
        XCTAssertTrue(drawn.discussPrompt.contains("A\nDistance: 41 km, +6 km\nhttps://example.com/p"))
        // A writer that forgot the type, or said the item's title again.
        XCTAssertEqual(QuietFeedItem(try item("{\(stats),\"title\":\"My week\"}", title: "My week")).card?.kind, .stats)
        XCTAssertNil(QuietFeedItem(try item("{\(stats),\"title\":\"My week\"}", title: "My week")).card?.title)
        // One that can't be read leaves the item as it was.
        XCTAssertNil(try item(#"{"type":"stats","stats":[]}"#).shown)
        XCTAssertNil(try item(#"{"type":"stats"}"#).shown)
    }

    func testACardInTheFeedAsksNothingAndLoadsNothingOfTheHosts() throws {
        func card(_ raw: [String: Any]) -> RichCard? { QuietFeedCards.kept(raw, under: "A").flatMap(QuietFeedCards.card) }
        let stats: [[String: Any]] = [["label": "A", "value": "1"]]
        let asking = card(["type": "stats", "stats": stats, "live": "x",
                           "actions": [["label": "Go", "style": "primary", "action": ["type": "reply", "text": "Go"]]]])
        XCTAssertEqual(asking?.actions.count, 0)
        XCTAssertNotNil(asking)
        XCTAssertNil(asking?.live)
        // A forecast needs to say where it's from: the item's own page will do.
        let forecast: [String: Any] = ["type": "weather", "weather": ["unit": "C", "days": [["day": "Sat", "low": 8, "high": 15] as [String: Any]]] as [String: Any]]
        XCTAssertNil(card(forecast))
        XCTAssertNotNil(QuietFeedCards.kept(forecast, under: "A", from: URL(string: "https://example.com/w")))
        for kind in ["composed", "media", "review", "checklist", "diff", "contact", "status", "made up"] {
            XCTAssertNil(card(["type": kind, "stats": stats]), kind)
        }
        for (address, isKept) in [("https://example.com/a.jpg", true), ("https://192.168.1.4/a.jpg", false), ("http://example.com/a.jpg", false)] {
            let photo = ["url": address, "source": "example.com"]
            let list = card(["type": "list", "list": [["title": "One", "photo": photo] as [String: Any]]])
            XCTAssertEqual(list?.list.count, 1, address)
            XCTAssertEqual(list?.list.first?.photo != nil, isKept, address)
        }
    }

    /// What the prompt shows the agent is what the app can read.
    func testEveryShapeInThePromptIsOne() throws {
        let prompt = QuietDigestBrief().prompt(for: .feed)
        XCTAssertEqual(try XCTUnwrap(QuietDigestReader.items(in: prompt, run: "r", date: now)).compactMap(\.shown).count, 1)
        for kind in ["timeline", "list", "stats", "chart", "comparison", "places", "weather", "table", "progress"] {
            XCTAssertTrue(prompt.contains(#"{"type": "\#(kind)", "#), kind)
        }
    }

    func testAPageNamesItsPicture() throws {
        let page = try XCTUnwrap(URL(string: "https://example.com/news/1"))
        func shown(_ html: String) -> String? { QuietPictures.read(html, at: page).picture?.absoluteString }
        XCTAssertEqual(shown(#"<head><META content="/a.jpg?x=1&amp;y=2" property="og:image"/>"#), "https://example.com/a.jpg?x=1&y=2")
        XCTAssertEqual(shown("<meta name='twitter:image' content='http://cdn.example.com/b.png'>"), "https://cdn.example.com/b.png")
        XCTAssertEqual(shown(#"<meta property="og:image:width" content="9"><meta property="og:image" content="https://example.com/c">"#),
                       "https://example.com/c")
        XCTAssertNil(shown(#"<meta property="og:title" content="A"><img src="/d.png">"#))
        XCTAssertNil(shown(#"<meta property="og:image" content="https://127.0.0.1/e.png">"#))
    }

    func testAllowAllIsEveryKindEachReadingAndAllHistory() {
        XCTAssertEqual(QuietHealthShare.categories.count, HealthCategory.allCases.count)
        XCTAssertFalse(QuietHealthShare.detailed.contains(.sleep))
        var shared = HealthSyncPreferences()
        shared.categories = QuietHealthShare.categories
        shared.detailed = QuietHealthShare.detailed
        shared.history = QuietHealthShare.history
        XCTAssertFalse(QuietHealthShare.isEverything(shared), "off")
        shared.destination = HealthSyncDestination(dashboardID: UUID(), profile: "default", host: "example.com")
        XCTAssertTrue(QuietHealthShare.isEverything(shared))
        shared.detailed.remove(.heart)
        XCTAssertFalse(QuietHealthShare.isEverything(shared))
    }

    func testAPageSaysItsTitle() throws {
        let page = try XCTUnwrap(URL(string: "https://example.com/a"))
        func title(_ html: String) -> String? { QuietPictures.read(html, at: page).title }
        XCTAssertEqual(title("<title>\n  One &amp; two &#8211; &#x5D0;&quot;\n</title>"), "One & two – א\"")
        XCTAssertEqual(title(#"<title>Site</title><meta property="og:title" content="The page">"#), "The page")
        XCTAssertEqual(title("<title>&amp;lt;b</title>"), "&lt;b")
        XCTAssertNil(title("<title> </title>"))
    }

    func testAMessagesLinksAreReadOnceAndNotFromCode() {
        func pages(_ text: String) -> [String] { QuietMessageLinks.pages(in: text).map(\.absoluteString) }
        XCTAssertEqual(pages("See [this](https://example.com/a), https://example.com/b. And https://example.com/a"),
                       ["https://example.com/a", "https://example.com/b"])
        XCTAssertEqual(pages("קישור כאן: https://example.com/public/page/ ועוד"), ["https://example.com/public/page/"])
        XCTAssertEqual(pages("[w](https://example.com/Swift_(bird))"), ["https://example.com/Swift_(bird)"])
        XCTAssertEqual(pages("`https://example.com/a`\n```\nhttps://example.com/b\n```\n![p](https://example.com/c.png)"), [])
        XCTAssertEqual(pages("http://example.com example.com https://10.0.0.1/x https://box.example.ts.net me@example.com"), [])
        XCTAssertEqual(pages((1...5).map { "https://example.com/\($0)" }.joined(separator: "\n")).count, QuietMessageLinks.limit)
    }

    func testALinkFindsTheAppItIsIn() throws {
        func app(_ name: String) throws -> QuietSiteApp {
            QuietSiteApp(name: name, title: name, detail: "", isPublic: true,
                         url: try XCTUnwrap(URL(string: "https://apps.example.com/\(name)/")), updated: nil)
        }
        let apps = try [app("trip"), app("trips")]
        func found(_ link: String) -> String? { URL(string: link).flatMap { QuietArtifactSite.app(at: $0, among: apps)?.name } }
        XCTAssertEqual(found("https://apps.example.com/trips"), "trips")
        XCTAssertEqual(found("https://apps.example.com/public/trip/day/2?x=1"), "trip")
        XCTAssertNil(found("https://apps.example.com/"))
        XCTAssertNil(found("https://other.example.com/trip/"))
    }

    /// The agent writes the site's public address, and the app reaches it by another.
    @MainActor
    func testALinkToTheSitesOtherAddressOpensAtOurs() throws {
        let ours = try XCTUnwrap(URL(string: "https://apps.example.net"))
        let data = Data("""
        [{"name": "trip-plan", "title": "🏔️ The page [2026]", "url": "https://apps.example.com/public/trip-plan/", "public": true},
         {"name": "notes", "title": "Notes", "url": "https://apps.example.com/notes/"}]
        """.utf8)
        let links = QuietAppLinks(site: .init(base: ours, apps: try QuietArtifactSite.decode(data, base: ours),
                                              hosts: QuietArtifactSite.otherHosts(data, base: ours)))
        func opened(_ link: String) -> String? { URL(string: link).flatMap(links.space(at:))?.url?.absoluteString }
        XCTAssertEqual(opened("https://apps.example.com/public/trip-plan/"), "https://apps.example.net/public/trip-plan/")
        XCTAssertEqual(opened("https://apps.example.net/public/trip-plan/day/2?x=1"), "https://apps.example.net/public/trip-plan/day/2?x=1")
        XCTAssertEqual(opened("https://apps.example.com/share/notes/"), "https://apps.example.net/notes/")
        // Made since the list was read.
        XCTAssertEqual(opened("https://apps.example.com/new-one/"), "https://apps.example.net/new-one/")
        for other in ["https://apps.example.com/", "https://apps.example.com/_login", "https://apps.example.com/share/abc/",
                      "https://example.org/notes/", "https://apps.example.com/logo.png"] { XCTAssertNil(opened(other), other) }
    }

    @MainActor
    func testAnAppsBareAddressReadsAsItsName() throws {
        let base = try XCTUnwrap(URL(string: "https://apps.example.com"))
        let app = QuietSiteApp(name: "trip", title: "The page [2026]", detail: "", isPublic: true,
                               url: base.appending(path: "public/trip/"), updated: nil)
        let links = QuietAppLinks(site: .init(base: base, apps: [app]))
        let url = "https://apps.example.com/public/trip/", named = "[The page 2026](\(url))"
        XCTAssertEqual(links.naming("קישור: \(url)\n\nIn short: done."), "קישור: \(named)\n\nIn short: done.")
        XCTAssertEqual(links.naming("See **\(url)**, or (\(url))."), "See **\(named)**, or (\(named)).")
        XCTAssertEqual(links.naming("It's at \(url)."), "It's at \(named).")
        for kept in ["[here](\(url))", "`\(url)`", "```\n\(url)\n```", "<a href=\"\(url)\">x</a>", "https://apps.example.com/other/",
                     "https://example.org/trip/"] { XCTAssertEqual(links.naming(kept), kept) }
    }

    func testABodyOpensWithItsFirstParagraph() {
        let words = QuietFeedWords(QuietFeedItem.words("A calm day.\n\nToday:\n- 19:00: Water [them](https://example.com)\n- Call\n\nThat's all"))
        XCTAssertEqual(String(words.lead.characters), "A calm day.")
        XCTAssertEqual(words.rest.count, 4)
        XCTAssertEqual(words.rest.first, .heading("Today"))
        guard case .line("19:00", let line) = words.rest[1], case .line(nil, _) = words.rest[2] else { return XCTFail("lines") }
        XCTAssertEqual(String(line.characters), "Water them")
        XCTAssertTrue(line.runs.contains { $0.link != nil })
    }

    func testOnlyTheLastMorningBriefIsInTheFeed() throws {
        let cards = try [
            XCTUnwrap(PulseCard(json: ["id": 1, "kind": "brief", "created_at": 1_000.0, "news": "Old"])),
            XCTUnwrap(PulseCard(json: ["id": 2, "kind": "brief", "created_at": 2_000.0, "news": "New"])),
        ]
        XCTAssertEqual(QuietFeedItem.items(of: cards).map(\.plainBody), ["New"])
    }

    func testAPlaceRuleIsBackgroundWorkWithoutADate() {
        let rule = CronJob(enabled: true, id: "j", name: "Place rule: First list", nextRunAt: "2028-02-29T04:00:00Z")
        XCTAssertTrue(QuietBackgroundJob.isUpkeep(rule))
        let goal = QuietGoal(rule)
        XCTAssertEqual(goal.title, "First list")
        XCTAssertEqual(goal.status, "Runs when you arrive at or leave a place.")
        XCTAssertNil(QuietBackgroundJob.placeRule(CronJob(enabled: true, id: "k", name: "Place rules")))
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

    func testAScheduledJobIsAGoalOnlyWhenThePersonSaysSo() {
        func upkeep(_ expr: String? = nil, every minutes: Int? = nil, shown: String? = nil, noAgent: Bool? = nil) -> Bool {
            var job = self.job(next: 1, last: nil)
            job.schedule = expr != nil || minutes != nil ? CronSchedule(expr: expr, minutes: minutes) : nil
            job.scheduleDisplay = shown
            job.noAgent = noAgent
            return QuietBackgroundJob.isUpkeep(job)
        }
        for often in ["*/5 * * * *", "* * * * *", "0,30 9-17 * * 1-5", "5/10 * * * *", "0-20/10 * * * *"] {
            XCTAssertTrue(upkeep(often), often)
        }
        for seldom in ["0 8 * * *", "0 * * * *", "15 */2 * * *", "a b c d e", "@daily"] { XCTAssertFalse(upkeep(seldom), seldom) }
        XCTAssertTrue(upkeep(every: 15))
        XCTAssertFalse(upkeep(every: 60))
        XCTAssertTrue(upkeep(shown: "every 5m"))
        XCTAssertFalse(upkeep(shown: "every 2 months"))
        XCTAssertFalse(upkeep())
        XCTAssertTrue(upkeep("0 3 * * *", noAgent: true), "a script the agent has no part in")

        let job = self.job(next: 1, last: nil)
        XCTAssertTrue(QuietBackgroundJob.holds(job, moved: [:]), "a job on a schedule is no goal by itself")
        XCTAssertTrue(QuietBackgroundJob.holds(job, moved: ["j": true]))
        var often = job
        often.schedule = CronSchedule(expr: "*/5 * * * *")
        XCTAssertFalse(QuietBackgroundJob.holds(often, moved: ["j": false]))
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

    private func goal(_ status: String, paused: String? = nil, last: String? = nil) -> SessionControlSnapshot.Goal {
        .init(title: "Plan the move", status: status, turnsUsed: 3, maxTurns: 20, subgoals: ["Book a van"],
              pausedReason: paused, lastReason: last)
    }

    func testAChatsGoalIsAGoal() {
        func text(_ goal: SessionControlSnapshot.Goal) -> String { QuietGoal.status(of: QuietChatGoal(chat: "c", goal: goal)) }
        XCTAssertEqual(text(goal("active")), "Working on it: 3 of 20 turns.")
        XCTAssertEqual(text(goal("active", last: "Two vans to compare")), "Two vans to compare")
        XCTAssertEqual(text(goal("paused", paused: "Out of turns")), "Paused. Out of turns")
        XCTAssertEqual(text(goal("done", last: "x")), "Done.")
        let goals = QuietGoal.all(jobs: [], work: [work("w", "running")], chats: [QuietChatGoal(chat: "c", goal: goal("active"))])
        XCTAssertEqual(goals.map(\.id), ["work|w", "chat|c"])
        XCTAssertEqual(goals[1].chat, "c")
        XCTAssertEqual(goals[1].steps.map(\.text), ["Book a van"])
    }

    @MainActor
    func testTheLastWordOnAChatsGoalIsKeptByAgent() throws {
        let suite = "QuietChatGoalsTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let goals = QuietChatGoals(defaults: defaults)
        XCTAssertTrue(goals.note(goal("active"), chat: "a", scope: "one"))
        XCTAssertFalse(goals.note(goal("active"), chat: "a", scope: "one"), "nothing new")
        XCTAssertTrue(goals.note(goal("active"), chat: "b", scope: "one"))
        XCTAssertTrue(goals.note(goal("done"), chat: "a", scope: "one"))
        XCTAssertFalse(goals.note(nil, chat: "c", scope: "one"))
        let again = QuietChatGoals(defaults: defaults)
        XCTAssertEqual(again.goals(in: "one").map(\.chat), ["b", "a"])
        XCTAssertEqual(again.goals(in: "one").last?.isDone, true)
        XCTAssertEqual(again.goals(in: "two"), [])
        XCTAssertTrue(again.note(nil, chat: "a", scope: "one"))
        XCTAssertEqual(again.goals(in: "one").map(\.chat), ["b"])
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
         {"name":"c","url":"http://artifacts.example.com/c"}, {"title":"no name"}]
        """.utf8)
        let apps = try QuietArtifactSite.decode(data, base: base)
        XCTAssertEqual(apps.map(\.name), ["b", "a"])
        XCTAssertEqual(apps.map(\.title), ["b", "A"])
        XCTAssertEqual(apps[1].url.absoluteString, "https://artifacts.example.com/a")
        // Summer time there is three hours ahead.
        XCTAssertEqual(apps[1].updated, ISO8601DateFormatter().date(from: "2026-07-01T07:00:00Z"))
        XCTAssertThrowsError(try QuietArtifactSite.decode(Data("<html>".utf8), base: base))
    }

    /// The site names its own address in every link, whichever one it was
    /// reached by.
    func testAppsOpenAtTheAddressTheSiteWasReachedBy() throws {
        let data = Data(#"[{"name":"a","url":"https://artifacts.example.com/me/a/?v=1"}]"#.utf8)
        let tailnet = try XCTUnwrap(QuietArtifactSite.url("host.tailnet.example:8443"))
        XCTAssertEqual(try QuietArtifactSite.decode(data, base: tailnet).map(\.url.absoluteString),
                       ["https://host.tailnet.example:8443/me/a/?v=1"])
    }

    func testTheBrowsersWindowIsPlacedAtTheOrigin() throws {
        let window = try XCTUnwrap(QuietBrowserWindow([1920, 1080, 100, 50, 1100, 850]))
        XCTAssertEqual(window.frame, CGRect(x: 100, y: 50, width: 1000, height: 800))
        // 1000 of its pixels in 500 points: half, with the window's corner at the origin.
        XCTAssertEqual(window.placed(width: 500), CGRect(x: -50, y: -25, width: 960, height: 540))
        // A black screen, and a lone speck, show all of it.
        XCTAssertEqual(QuietBrowserWindow([1600, 1600, -1, -1, 0, 0])?.frame, CGRect(x: 0, y: 0, width: 1600, height: 1600))
        XCTAssertEqual(QuietBrowserWindow([1600, 1600, 5, 5, 25, 25])?.shape, 1)
        XCTAssertNil(QuietBrowserWindow([]))
    }

    func testTheBrowsersWindowGrowsAtOnceAndShrinksOnceItLasts() throws {
        let large = try XCTUnwrap(QuietBrowserWindow([1920, 1080, 0, 0, 1280, 800]))
        let small = try XCTUnwrap(QuietBrowserWindow([1920, 1080, 0, 0, 1280, 300]))
        let blank = try XCTUnwrap(QuietBrowserWindow([1920, 1080, -1, -1, 0, 0]))
        var finder = QuietBrowserWindowFinder()
        // Connected before anything is drawn: the first window shows at once.
        finder.see(blank, isHeld: false)
        XCTAssertEqual(finder.window, blank)
        finder.see(small, isHeld: false)
        XCTAssertEqual(finder.window, small)
        // A black moment later isn't a window.
        finder.see(blank, isHeld: false)
        XCTAssertEqual(finder.window, small)
        finder.see(large, isHeld: true)
        XCTAssertEqual(finder.window, large)
        for _ in 1..<QuietBrowserWindowFinder.looksNeeded { finder.see(small, isHeld: false) }
        XCTAssertEqual(finder.window, large)
        // A moment of the large one starts the wait again.
        finder.see(large, isHeld: false)
        for _ in 0..<20 { finder.see(small, isHeld: true) }
        XCTAssertEqual(finder.window, large, "not under a finger")
        finder.see(small, isHeld: false)
        XCTAssertEqual(finder.window, small)
        // Turned on its side: narrower, and taller.
        let turned = try XCTUnwrap(QuietBrowserWindow([1920, 1080, 0, 0, 393, 900]))
        finder.see(turned, isHeld: false)
        XCTAssertEqual(finder.window, turned)
        // Another screen, after connecting again.
        let other = try XCTUnwrap(QuietBrowserWindow([1600, 1600, 0, 0, 393, 900]))
        finder.see(other, isHeld: true)
        XCTAssertEqual(finder.window, other)
    }

    private func browserWindow(_ width: Double, _ height: Double, screen: Double = 1080) -> QuietBrowserWindow {
        QuietBrowserWindow(screen: CGSize(width: 1920, height: screen), frame: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func testTheBrowsersPageTakesTheScreensShape() {
        var fit = QuietBrowserFit()
        let tall = CGSize(width: 390, height: 700)
        XCTAssertNil(fit.page(for: tall, window: .unknown), "nothing drawn yet")
        XCTAssertEqual(fit.page(for: tall, window: browserWindow(1280, 765)), CGSize(width: 390, height: 615))
        // Its toolbar is taller than thought: once more, and then it fits.
        XCTAssertEqual(fit.page(for: tall, window: browserWindow(390, 710)), CGSize(width: 390, height: 605))
        XCTAssertNil(fit.page(for: tall, window: browserWindow(390, 700)))
        // Turned, with what it learned.
        XCTAssertEqual(fit.page(for: CGSize(width: 700, height: 390), window: browserWindow(390, 700)), CGSize(width: 700, height: 295))
        XCTAssertNil(fit.page(for: CGSize(width: 700, height: 390), window: browserWindow(700, 390)))
        // The agent opened another tab, at its own size.
        XCTAssertNotNil(fit.page(for: CGSize(width: 700, height: 390), window: browserWindow(1280, 765)))
    }

    func testAPhoneOnItsSideGetsAPageHighEnoughToRead() {
        var fit = QuietBrowserFit()
        let low = CGSize(width: 734, height: 238)
        let page = fit.page(for: low, window: browserWindow(1280, 765))
        XCTAssertEqual(page, CGSize(width: 1002, height: 240))
        XCTAssertNil(fit.page(for: low, window: browserWindow(1002, 325)))
    }

    func testTwoPhonesDontPullTheSameBrowserBackAndForth() {
        var fit = QuietBrowserFit()
        let mine = CGSize(width: 390, height: 700), start = Date.now
        var asked = 0
        for second in 0..<20 {
            let fits = second % 2 == 1
            let window = fits ? browserWindow(390, 700) : browserWindow(800, 600)
            if fit.page(for: mine, window: window, at: start + Double(second)) != nil { asked += 1 }
        }
        XCTAssertEqual(asked, 2)
        // Turning the phone is its owner's word again.
        XCTAssertNotNil(fit.page(for: CGSize(width: 700, height: 390), window: browserWindow(800, 600), at: start + 21))
    }

    func testABrowserThatWontGoNarrowerKeepsTheShape() {
        var fit = QuietBrowserFit()
        let tall = CGSize(width: 390, height: 780)
        XCTAssertEqual(fit.page(for: tall, window: browserWindow(1280, 765)), CGSize(width: 390, height: 695))
        XCTAssertEqual(fit.page(for: tall, window: browserWindow(450, 780)), CGSize(width: 450, height: 815))
        XCTAssertNil(fit.page(for: tall, window: browserWindow(450, 900)))
        // A window that never follows is let be.
        var stuck = QuietBrowserFit()
        let asked = (0..<10).compactMap { _ in stuck.page(for: tall, window: browserWindow(1280, 765)) }
        XCTAssertEqual(asked.count, QuietBrowserFit.mostTries)
        // Never larger than the server's screen.
        var small = QuietBrowserFit()
        XCTAssertEqual(small.page(for: CGSize(width: 800, height: 1200), window: browserWindow(1280, 565, screen: 600)),
                       CGSize(width: 400, height: 515))
    }

    @MainActor
    func testTheBrowsersPageSizeGoesToTheHostsPlugin() async {
        final class Host: DashboardJSONRequester {
            var status = 200
            var answer: [String: Any] = ["ok": true]
            var asked: [(path: String, body: [String: Any]?)] = []
            func requestJSON(path: String, method: String, body: [String: Any]?, timeoutMilliseconds: Int,
                             maxResponseBytes: Int) async throws -> [String: Any] {
                asked.append((path, body))
                if status != 200 { throw DashboardTicketBridgeError.http(status: status, detail: "") }
                return answer
            }
        }
        let host = Host()
        let sizer = QuietBrowserSizer(chats: ["one", "two"], profile: "work", requester: host)
        let page = CGSize(width: 390, height: 615)
        let changed = await sizer.send(page)
        XCTAssertEqual(changed, .changed)
        XCTAssertEqual(host.asked.first?.path, "/api/plugins/hermes-plugin-conduit-quiet-browser/viewport?profile=work")
        XCTAssertEqual(host.asked.first?.body as NSDictionary?, ["session_ids": ["one", "two"], "width": 390, "height": 615])
        host.answer = ["typing": true]
        let typing = await sizer.isTyping()
        XCTAssertEqual(typing, true)
        XCTAssertEqual(host.asked.last?.path, "/api/plugins/hermes-plugin-conduit-quiet-browser/typing?profile=work")
        host.answer = ["typing": NSNull()]
        let unknown = await sizer.isTyping()
        XCTAssertNil(unknown)
        host.asked = []
        host.status = 404
        _ = await sizer.isTyping()
        XCTAssertEqual(host.asked.map(\.path), [
            "/api/plugins/hermes-plugin-conduit-quiet-browser/typing?profile=work", "/api/plugins/quiet_browser/typing?profile=work",
        ], "a host that still has it by its old name")
        for (status, answer) in [(404, QuietBrowserSizer.Answer.missing), (501, .unsupported), (409, .notNow), (502, .notNow)] {
            host.status = status
            let got = await sizer.send(page)
            XCTAssertEqual(got, answer, "\(status)")
        }
    }

    @MainActor
    func testTheBrowsersPluginIsOnlyTurnedOnWhereItIsThere() async throws {
        var asked: [String] = []
        var rows: [[String: Any]] = [["name": "hermes-plugin-conduit-quiet-browser"]]
        var source: String?
        var answer: [String: Any] = ["ok": true]
        let manage: QuietHostPlugin.Manage = { action, params in
            asked.append(action)
            if action == "install" { source = params["identifier"] as? String }
            return action == "list" ? ["plugins": rows] : answer
        }
        try await QuietHostPlugin.browser.install(manage)
        XCTAssertEqual(asked, ["list", "toggle"])
        rows = []
        asked = []
        try await QuietHostPlugin.browser.install(manage)
        XCTAssertEqual(asked, ["list", "install"])
        XCTAssertEqual(source, "planecore/hermes-plugin-conduit-quiet-browser")
        let missing = try await QuietHostPlugin.artifacts.state(manage)
        XCTAssertEqual(missing, .missing)
        rows = [["name": "artifacts", "runtime_status": "enabled"]]
        let on = try await QuietHostPlugin.artifacts.state(manage)
        XCTAssertEqual(on, .on)
        answer = ["ok": false, "error": "No git"]
        do {
            try await QuietHostPlugin.browser.install(manage)
            XCTFail("a refusal is an error")
        } catch { XCTAssertEqual(error.localizedDescription, "No git") }
    }

    /// Nobody is offered an install that can only fail: until the plugin has
    /// its public copy, Settings shows how to put it there by hand.
    @MainActor
    func testAPluginWithoutAPublicCopyIsPutThereByHand() async throws {
        var asked: [String] = []
        var rows: [[String: Any]] = []
        var given: [String: Any] = [:]
        let manage: QuietHostPlugin.Manage = { action, params in
            asked.append(action)
            given = params
            return action == "list" ? ["plugins": rows] : ["ok": true]
        }
        var plugin = QuietHostPlugin.mail
        plugin.isPublished = false
        do {
            try await plugin.install(manage)
            XCTFail("there is nothing to install from")
        } catch {}
        XCTAssertEqual(asked, ["list"])
        // There, and only off.
        rows = [["name": plugin.name]]
        try await plugin.install(manage)
        XCTAssertEqual(asked.last, "toggle")
        // And never at a commit that isn't one.
        plugin.isPublished = true
        rows = []
        let commit = "0123456789abcdef0123456789abcdef01234567"
        for odd in ["", "main", "v0.2.1", String(commit.prefix(7)), commit + "0", commit.uppercased(), commit + "\n", "\(commit) --force", String(repeating: "0", count: 40)] {
            plugin.commit = odd
            XCTAssertFalse(plugin.isOffered, odd)
            do {
                try await plugin.install(manage)
                XCTFail("not a commit: \(odd)")
            } catch {}
            XCTAssertEqual(asked.last, "list", odd)
        }
        plugin.commit = commit
        try await plugin.install(manage)
        XCTAssertEqual(asked.last, "install")
        XCTAssertEqual(given["ref"] as? String, commit)
        XCTAssertEqual(given["identifier"] as? String, "planecore/hermes-plugin-conduit-quiet-mail")
    }

    /// Red from when `mailIsPublished` is on until `mailCommit` is filled in.
    func testTheMailPluginIsInstalledAtTheCommitThisBuildGoesWith() throws {
        guard QuietHostPlugin.mail.isPublished else { return }
        XCTAssertTrue(
            QuietHostPlugin.isCommit(try XCTUnwrap(QuietHostPlugin.mail.commit)),
            "Set mailCommit in QuietHostPlugin.swift to what `git rev-parse HEAD` says in the plugin's public copy."
        )
    }

    /// A row as Hermes' `plugins.manage` gives it, which has no `runtime_status`.
    func testAPluginThatIsOnIsKnownToBe() async throws {
        func state(_ row: [String: Any]) async throws -> QuietHostPlugin.State {
            try await QuietHostPlugin.mail.state { _, _ in ["plugins": [["name": "disk-cleanup", "status": "enabled"], row]] }
        }
        let name = QuietHostPlugin.mail.name
        let on = try await state(["name": name, "key": name, "version": "0.2.0", "source": "git", "status": "enabled"])
        XCTAssertEqual(on, .on)
        for word in ["not enabled", "disabled"] {
            let off = try await state(["name": name, "status": word])
            XCTAssertEqual(off, .off, word)
        }
        let dashboard = try await state(["name": name, "runtime_status": "enabled"])
        XCTAssertEqual(dashboard, .on)
        let missing = try await state(["name": "conduit-push", "status": "enabled"])
        XCTAssertEqual(missing, .missing)
    }

    /// A named profile's bot loads plugins from its own folder, and the
    /// dashboard from the main one.
    func testThePluginsStepsNameEachPlaceItIsMissingFrom() {
        var plugin = QuietHostPlugin(name: "mail", source: "someone/mail", isPublished: false)
        func steps(_ agent: QuietHostPlugin.State, _ dashboard: Bool?, _ profile: String = "default") -> [String] {
            QuietMailPlaces(agent: agent, dashboard: dashboard, profile: profile).commands(plugin)
        }
        let main = ["mkdir -p ~/.hermes/plugins", "cp -R mail ~/.hermes/plugins/", "hermes plugins enable mail", "hermes gateway restart"]
        XCTAssertEqual(steps(.missing, false), main)
        XCTAssertEqual(steps(.missing, nil), main)
        XCTAssertEqual(steps(.off, false), ["hermes plugins enable mail", "hermes gateway restart"])

        let dashboard = ["mkdir -p ~/.hermes/plugins", "cp -R mail ~/.hermes/plugins/", "hermes -p default plugins enable mail"]
        let agent = [
            "mkdir -p ~/.hermes/profiles/work/plugins", "cp -R mail ~/.hermes/profiles/work/plugins/", "hermes -p work plugins enable mail",
            "hermes -p work gateway restart",
        ]
        XCTAssertEqual(steps(.missing, false, "work"), dashboard + agent)
        XCTAssertEqual(steps(.missing, nil, "work"), dashboard + agent)
        XCTAssertEqual(steps(.missing, true, "work"), agent, "the dashboard has it already")
        XCTAssertEqual(steps(.on, false, "work"), dashboard, "and here the bot does")
        XCTAssertEqual(steps(.off, true, "work"), ["hermes -p work plugins enable mail", "hermes -p work gateway restart"])

        XCTAssertTrue(QuietMailPlaces(agent: .on, dashboard: true, profile: "work").isWhole)
        XCTAssertTrue(QuietMailPlaces(agent: .on, dashboard: nil).isWhole, "nothing is said of what couldn't be asked")
        XCTAssertFalse(QuietMailPlaces(agent: .on, dashboard: false, profile: "work").isWhole)
        XCTAssertTrue(QuietMailPlaces(agent: .on, dashboard: false).onlyNeedsRestart)
        XCTAssertFalse(QuietMailPlaces(agent: .on, dashboard: false, profile: "work").onlyNeedsRestart)

        plugin.isPublished = true
        XCTAssertEqual(steps(.missing, false).first, "hermes plugins install someone/mail --enable")
        XCTAssertEqual(steps(.missing, false, "work"), [
            "hermes -p default plugins install someone/mail --enable", "hermes -p work plugins install someone/mail --enable", "hermes -p work gateway restart",
        ])
        XCTAssertEqual(steps(.on, false, "work"), ["hermes -p default plugins install someone/mail --enable"])
        plugin.commit = "0123456789abcdef0123456789abcdef01234567"
        XCTAssertEqual(steps(.missing, false), [
            "hermes plugins install someone/mail --ref 0123456789abcdef0123456789abcdef01234567 --enable", "hermes gateway restart",
        ])
        plugin.commit = ""
        XCTAssertEqual(steps(.missing, false), main, "by hand, rather than whatever is the newest there")
    }

    func testWhatIsTypedGoesKeyByKey() {
        XCTAssertEqual(QuietBrowserKeys.keys("aA\tש\n"), ["a", "A", "Tab", "ש", "Enter"])
    }

    func testTheBrowsersPasswordIsKeptForItsOwnAddressOnly() throws {
        let base = try XCTUnwrap(QuietBrowserAddress.url("https://browser.example.com:9443"))
        let other = try XCTUnwrap(QuietBrowserAddress.url("https://browser.example.com"))
        defer { QuietBrowserAddress.keep(password: nil, for: base) }
        QuietBrowserAddress.keep(password: "one", for: base)
        try XCTSkipIf(QuietBrowserAddress.password(base) == nil, "an unsigned build has no Keychain")
        QuietBrowserAddress.keep(password: "two", for: base)
        XCTAssertEqual(QuietBrowserAddress.password(base), "two")
        XCTAssertNil(QuietBrowserAddress.password(other))
        QuietBrowserAddress.keep(password: nil, for: base)
        XCTAssertNil(QuietBrowserAddress.password(base))
    }

    func testCloudflaresRedirectAndRefusalsMeanSignedOut() {
        let login = "https://team.cloudflareaccess.com/cdn-cgi/access/login"
        XCTAssertTrue(QuietArtifactSite.isSignedOut(status: 302, location: login))
        XCTAssertTrue(QuietArtifactSite.isSignedOut(status: 403, location: nil))
        XCTAssertFalse(QuietArtifactSite.isSignedOut(status: 302, location: "https://evilcloudflareaccess.com/"))
        XCTAssertFalse(QuietArtifactSite.isSignedOut(status: 500, location: nil))
    }

    func testTheSitesOwnSignInPageIsASignIn() throws {
        let login = try XCTUnwrap(URL(string: "https://artifacts.example.com/_login?next=/report/"))
        XCTAssertTrue(QuietArtifactSite.isSignIn(login, on: "artifacts.example.com"))
        XCTAssertFalse(QuietArtifactSite.isSignIn(login, on: "other.example.com"))
        let page = try XCTUnwrap(URL(string: "https://artifacts.example.com/report/_login"))
        XCTAssertFalse(QuietArtifactSite.isSignIn(page, on: "artifacts.example.com"), "an app's own page")
    }

    func testOnlyTheSitesOwnCookieCounts() {
        func cookie(_ domain: String, _ value: String, name: String = "CF_Authorization") -> HTTPCookie {
            HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/"])!
        }
        let host = "artifacts.example.com"
        XCTAssertNil(QuietAccessCookie.header(in: [cookie("team.cloudflareaccess.com", "team"), cookie(host, "x", name: "other")], host: host))
        XCTAssertEqual(QuietAccessCookie.header(in: [cookie("team.cloudflareaccess.com", "team"), cookie(host, "mine")], host: host),
                       "CF_Authorization=mine")
        XCTAssertEqual(QuietAccessCookie.header(in: [cookie(host, "own", name: "artifacts_session")], host: host), "artifacts_session=own")
    }

    /// The Keychain refuses writes in an unsigned build; the sign-in the web
    /// view keeps is enough.
    @MainActor
    func testTheWebViewsSignInIsUsedWithoutTheKeychain() async throws {
        let host = "artifacts.quiet.test"
        let store = QuietArtifactSite.webStore.httpCookieStore
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: QuietAccessCookie.cloudflare, .value: "kept", .domain: host, .path: "/", .secure: "TRUE",
            .expires: Date().addingTimeInterval(600)
        ]))
        await store.setCookie(cookie)
        let found = await QuietAccessCookie.current(host: host)
        await store.deleteCookie(cookie)
        XCTAssertEqual(found, "CF_Authorization=kept")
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
        XCTAssertEqual(QuietArtifactSite.url("a.example.com")?.absoluteString, "https://a.example.com")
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
        XCTAssertTrue(QuietQuestionMessage.draws(ask(ClarifyQuestion(id: "q", question: "?", choices: []))))
        XCTAssertFalse(QuietQuestionMessage.draws(ask(ClarifyQuestion(id: "q", question: "?", choices: choices, multiSelect: true))))
    }

    // MARK: Widgets

    func testWidgetLinksComeBackAsTheyWent() throws {
        for link in [QuietWidgetLink.chat, .feed, .ideas, .goals, .library, .space("app||work|a b&c=d/é")] {
            XCTAssertEqual(QuietWidgetLink(url: link.url), link)
        }
        for text in ["conduit://quiet/settings", "conduit://quiet/space", "https://quiet/feed", "conduit://widget/v1/open"] {
            XCTAssertNil(QuietWidgetLink(url: try XCTUnwrap(URL(string: text))), text)
        }
    }

    @MainActor
    func testWidgetDataIsOneDashboardsAndKeepsOnlyItsPictures() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let publisher = QuietWidgetPublisher(folder: folder, reload: {})
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["new.jpg", "old.jpg"] { try Data([1]).write(to: folder.appending(path: name)) }
        publisher.update(scope: "one") { $0.feed = [.init(id: "1", title: "Title", text: "", emoji: nil, picture: "new.jpg")] }
        XCTAssertNotNil(QuietWidgetData.picture("new.jpg", in: folder))
        XCTAssertNil(QuietWidgetData.picture("old.jpg", in: folder))
        XCTAssertNil(QuietWidgetData.picture("../new.jpg", in: folder))

        publisher.show(agent: .init(name: "Hermes", profile: "default", dashboardID: nil), scope: "one")
        XCTAssertEqual(QuietWidgetData.read(from: folder)?.feed.count, 1)
        publisher.show(agent: .init(name: "Other", profile: "default", dashboardID: nil), scope: "two")
        XCTAssertEqual(QuietWidgetData.read(from: folder)?.feed, [])
        XCTAssertEqual(QuietWidgetData.read(from: folder)?.agent?.name, "Other")
    }

    // MARK: Watch

    func testWatchRequestsComeBackAsTheyWent() {
        let sound = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0) })
        let parts = QuietWatchWire.parts(of: sound)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts.reduce(Data(), +), sound)
        let request = QuietWatchWire.Request.voice(agent: "a", id: "1", part: 0, of: 3, data: parts[0])
        let message = QuietWatchWire.encode(request)
        XCTAssertLessThan((message[QuietWatchWire.key] as? Data)?.count ?? .max, 65_536)
        XCTAssertEqual(QuietWatchWire.decode(QuietWatchWire.Request.self, from: message), request)
        XCTAssertNil(QuietWatchWire.decode(QuietWatchWire.Request.self, from: ["other": Data()]))
    }

    func testWatchShowsWhatWasSaidAndEachTurnsLastWords() {
        func row(_ id: String, _ role: MessageRole, _ text: String) -> ChatMessage {
            ChatMessage(id: id, role: role, content: text, timestamp: "")
        }
        let shown = QuietWatchChats.shown([
            row("1", .user, "Book it"), row("2", .assistant, "Looking now"), row("3", .assistant, "**Booked** for Friday"),
            row("4", .user, "Thanks"), row("5", .assistant, String(repeating: "a", count: 5_000)),
        ])
        XCTAssertEqual(shown.map(\.id), ["1", "3", "4", "5"])
        XCTAssertEqual(shown[1].text, "Booked for Friday")
        // Cut, with where the rest is: three dots alone read as the reply's end.
        XCTAssertTrue(shown[3].text.hasPrefix(String(repeating: "a", count: QuietWatchWire.longestMessage) + "…"))
        XCTAssertTrue(shown[3].text.hasSuffix("The rest is in Conduit on your iPhone."))
        XCTAssertLessThan(shown[3].text.count, QuietWatchWire.longestMessage + 80)
    }

    /// The iPhone is in a pocket when the Watch asks: with Conduit off
    /// screen, only a run like this one may connect to Hermes again.
    @MainActor func testTheWatchsRequestLetsConduitConnectOffScreen() async {
        let appState = AppState()
        appState.isSceneActive = false
        XCTAssertFalse(appState.canRunTransportRecovery)
        let during = await QuietWatchChats.whileConnecting(appState) { appState.canRunTransportRecovery }
        XCTAssertTrue(during)
        // A connect it started may still finish: nothing new starts.
        XCTAssertEqual(appState.shortcutSendsRunning, 0)
    }

    /// A reply with a line that wraps anyway fills its row without being
    /// measured for it, and so does a long one; a short one of short lines hugs.
    func testOnlyAReplyWithALongLineFillsItsRow() {
        XCTAssertFalse(QuietBubbleMetrics.fillsRow("Done. Ten o'clock."))
        XCTAssertFalse(QuietBubbleMetrics.fillsRow((1...12).map { "\($0). Fill the flask" }.joined(separator: "\n")))
        // A long reply of short lines fills the row while it is written
        // (`QuietStreamingMessage`), so it does when it is done: it shrank
        // to its words as it ended, or was stopped.
        XCTAssertTrue(QuietBubbleMetrics.fillsRow((1...40).map { "\($0). Fill the flask" }.joined(separator: "\n")))
        XCTAssertTrue(QuietBubbleMetrics.fillsRow(String(repeating: "Out along the coast with the wind behind you. ", count: 5)))
        // A link's address is not on the line.
        let linked = "See [the guide](https://example.com/" + String(repeating: "a", count: 300) + ") first."
        XCTAssertFalse(QuietBubbleMetrics.fillsRow(linked))
    }

    /// A Watch call's chat is held on screen by both its ids, under the
    /// profile it lives in, for three renewals.
    func testAWatchCallHoldsItsChatOnScreen() {
        let chat = VoiceThreadTarget(runtimeSessionID: "run-1", storedSessionID: "kept-1", title: "Chat", profile: "travel")
        let claim = QuietWatchCallHold.claim(for: chat, bot: "travel")
        XCTAssertEqual(claim.profile, "travel")
        XCTAssertEqual(Set(claim.sessionIDs), ["run-1", "kept-1"])
        let plain = QuietWatchCallHold.claim(for: VoiceThreadTarget(runtimeSessionID: "run-2", storedSessionID: nil, title: "Chat"), bot: "default")
        XCTAssertEqual(plain.profile, "default")
        XCTAssertEqual(plain.sessionIDs, ["run-2"])
        let body = ChatOnScreen.body(device: "iphone", claim: claim, holdSeconds: 90)
        XCTAssertEqual(body["hold_s"] as? Int, 90)
    }

    // MARK: The Lock Screen's and Control Center's links

    /// Each link comes back from its address as it went, with its bot or
    /// with none.
    func testABotsLinkKeepsItsBot() {
        let links: [QuietWidgetLink] = [.bot("travel"), .bot(nil), .call("Ada Lovelace"), .call(nil), .voice("a/b&c"), .voice(nil), .open]
        for link in links {
            XCTAssertEqual(QuietWidgetLink(url: link.url), link, "\(link.url)")
        }
        XCTAssertEqual(QuietWidgetLink(url: URL(string: "conduit://quiet/call?bot=")!), .call(nil))
        XCTAssertNil(QuietWidgetLink(url: URL(string: "conduit://quiet/ring")!))
        XCTAssertEqual(QuietControlTarget.voice.link(bot: "travel"), .voice("travel"))
        XCTAssertEqual(QuietControlTarget.chat.link(bot: nil), .bot(nil))
        XCTAssertEqual(QuietControlTarget.open.link(bot: "travel"), .open)
    }

    /// A bot Hermes no longer has, or none, is the main bot.
    func testALinkWithNoBotGoesToTheMainOne() {
        let bots = ["default", "Travel"]
        XCTAssertEqual(AppState.quietBot("travel", among: bots, main: "default"), "Travel")
        XCTAssertEqual(AppState.quietBot(nil, among: bots, main: "default"), "default")
        XCTAssertEqual(AppState.quietBot("  ", among: bots, main: "default"), "default")
        XCTAssertEqual(AppState.quietBot("gone", among: bots, main: "Travel"), "Travel")
    }

    // MARK: A Mac's trackpad swipe (QuietFlick)

    private func frames(_ rows: [(Double, CGFloat)]) -> [QuietFlick.Sample] { rows.map { .init(at: $0.0, y: $0.1) } }

    /// Frames a steady 8 ms apart: the swipe is as fast as UIKit says, and
    /// its glide is left alone.
    @MainActor func testACleanSwipeKeepsItsGlide() {
        var samples: [QuietFlick.Sample] = []
        for frame in 0..<6 {
            samples.append(QuietFlick.Sample(at: 10 + Double(frame) * 0.008, y: 940 - CGFloat(frame) * 60))
        }
        let honest = QuietFlick.velocity(at: .init(at: 10.040, y: 640), since: .init(at: 10, y: 940), samples: samples)
        XCTAssertEqual(honest, -7.5, accuracy: 0.3)
        XCTAssertNil(QuietFlick.rest(from: 640, velocity: -7, honest: honest, proposed: -1_400, within: -52...8_000))
    }

    /// A swipe a Mac recorded (2026-12-29): fingers down, the app busy, then
    /// 322 points in one step 2 ms after the frame before. UIKit read 30
    /// points a millisecond; over the 54 ms since the fingers came down it
    /// was 6.
    @MainActor func testASwipeHandedOverAtOnceGlidesAsFarAsItWas() throws {
        let touch = QuietFlick.Sample(at: 27.929, y: 6_274)
        let samples = frames([(27.826, 6_274), (27.980, 6_282), (27.982, 6_604)])
        let honest = QuietFlick.velocity(at: .init(at: 27.983, y: 6_604), since: touch, samples: samples)
        XCTAssertEqual(honest, 6.1, accuracy: 0.3)
        let rest = try XCTUnwrap(QuietFlick.rest(from: 4_000, velocity: 29.94, honest: honest, proposed: 14_000, within: -52...14_000))
        XCTAssertGreaterThan(rest, 8_000)
        XCTAssertLessThan(rest, 9_200)
    }

    /// The worst recorded: from a bounce past the chat's end, 40 points of
    /// movement read as 83 points a millisecond, and the chat was at its top
    /// a frame later.
    @MainActor func testASmallMoveFromABounceDoesNotCrossTheChat() throws {
        let touch = QuietFlick.Sample(at: 28.517, y: 7_954)
        let samples = frames([(28.585, 7_928), (28.586, 7_914)])
        let honest = QuietFlick.velocity(at: .init(at: 28.587, y: 7_914), since: touch, samples: samples)
        XCTAssertEqual(honest, -0.57, accuracy: 0.1)
        let rest = try XCTUnwrap(QuietFlick.rest(from: 7_914, velocity: -82.94, honest: honest, proposed: -52, within: -52...7_897))
        XCTAssertGreaterThan(rest, 7_500)
        // One that went the other way doesn't glide where UIKit says either.
        let turned = try XCTUnwrap(QuietFlick.rest(from: 4_000, velocity: 30, honest: -3, proposed: 7_897, within: -52...7_897))
        XCTAssertLessThan(turned, 4_100)
    }

    /// A long drag that ends in a flick is measured over its last stretch,
    /// not from where the fingers came down.
    @MainActor func testALongDragIsMeasuredAtItsEnd() {
        var samples: [QuietFlick.Sample] = []
        for frame in 0..<100 {
            samples.append(QuietFlick.Sample(at: Double(frame) * 0.008, y: CGFloat(frame)))
        }
        for frame in 0..<10 {
            samples.append(QuietFlick.Sample(at: 0.8 + Double(frame) * 0.008, y: 160 + CGFloat(frame) * 60))
        }
        let now = QuietFlick.Sample(at: 0.872, y: 700)
        let honest = QuietFlick.velocity(at: now, since: QuietFlick.Sample(at: 0, y: 0), samples: samples)
        XCTAssertEqual(honest, 7.5, accuracy: 0.8)
    }

    /// An ordinary flick reads up to twice its average speed, since a swipe
    /// speeds up towards its end: it keeps the glide UIKit gives it.
    @MainActor func testAnOrdinaryFlickKeepsItsGlide() {
        XCTAssertNil(QuietFlick.rest(from: 5_248, velocity: -9.56, honest: -4.46, proposed: 2_051, within: -52...7_897))
        XCTAssertNil(QuietFlick.rest(from: 5_841, velocity: 8.51, honest: 4.69, proposed: 7_897, within: -52...7_897))
    }

    /// A chat bouncing further out is UIKit's to bring back, and a slow
    /// drift has nothing to rein in.
    @MainActor func testAChatLeavingItsEndOrDriftingIsLeftAlone() {
        XCTAssertNil(QuietFlick.rest(from: -120, velocity: -17, honest: -0.3, proposed: -52, within: -52...7_897))
        XCTAssertNil(QuietFlick.rest(from: 500, velocity: 0.6, honest: 0, proposed: 620, within: -52...7_897))
    }

    func testWidgetPicturesAreSmallInPixels() async throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800)).image { $0.fill(CGRect(x: 0, y: 0, width: 1200, height: 800)) }
        let small = await QuietWidgetPublisher.small(big)
        let pixels = try XCTUnwrap(small?.cgImage)
        XCTAssertEqual(pixels.width, 800)
        XCTAssertEqual(pixels.height, 533)
    }

    func testWatchFaceIsSquareAndFitsOneMessage() throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).image { context in
            for x in stride(from: 0, to: 900, by: 3) {
                UIColor(hue: CGFloat((x * 37) % 900) / 900, saturation: 1, brightness: 1, alpha: 1).setFill()
                context.fill(CGRect(x: x, y: 0, width: 3, height: 600))
            }
        }
        let data = try XCTUnwrap(QuietWatchChats.square(picture))
        XCTAssertLessThanOrEqual(data.count, QuietWatchWire.partSize)
        let size = try XCTUnwrap(UIImage(data: data)).size
        XCTAssertEqual(size.width, size.height)
    }

    func testWebPagesStayInTheApp() throws {
        for link in ["https://example.com/guide", "http://box.example:8443/app", "HTTPS://Example.com"] {
            XCTAssertTrue(QuietLinks.staysInside(try XCTUnwrap(URL(string: link))), link)
        }
        for link in ["mailto:a@example.com", "tel:123", "conduit://new", "https://apps.apple.com/app/id1", "https://maps.apple.com/?q=x"] {
            XCTAssertFalse(QuietLinks.staysInside(try XCTUnwrap(URL(string: link))), link)
        }
    }

    // MARK: Changing bots

    @MainActor private func changing(mint: @escaping @MainActor (String) async throws -> String) -> AppState {
        let defaults = makeScratchDefaults("QuietChangingBots")
        let operations = ChatResumeLifecycleOperations(
            connectClient: { _ in }, loadCatalog: { _, _ in [] }, mintTicket: mint, refreshContext: { _, _ in }, loadProfiles: {},
            loadBusyInputMode: { _ in }, loadProfileDisplayPreferences: {}, loadSlashCommands: {}
        )
        let appState = AppState(defaults: defaults, loadSavedConnection: false, clearSessionPresentationCache: {},
                                chatResumeLifecycleOperations: operations)
        appState.connection = HermesConnection(baseUrl: "https://127.0.0.1:1", ticket: "saved")
        appState.isConnected = true
        appState.showLogin = false
        return appState
    }

    @MainActor func testChangingBotsSaysOnceTheOtherIsInUse() async {
        let appState = changing { _ in "ticket" }
        let failure = await appState.quietMove(to: "work")
        XCTAssertNil(failure)
        XCTAssertEqual(appState.activeProfile, "work")
    }

    @MainActor func testABotThatCantBeChangedToSaysWhyAndNothingOlder() async {
        let appState = changing { _ in throw URLError(.notConnectedToInternet) }
        let before = appState.activeProfile
        appState.errorMessage = "Something older"
        let failure = await appState.quietMove(to: "work")
        XCTAssertNotNil(failure)
        XCTAssertNotEqual(failure, "Something older")
        XCTAssertEqual(appState.activeProfile, before)
    }

    // MARK: Feeds

    func testAFeedsRowSaysItsFolderAndThatItIsMutedOnlyWhenTheySaySomething() {
        XCTAssertNil(QuietFeedWordsOfAFeed.detail(group: "  ", muted: false))
        XCTAssertEqual(QuietFeedWordsOfAFeed.detail(group: "Home", muted: false), "Home")
        XCTAssertEqual(QuietFeedWordsOfAFeed.detail(group: "", muted: true), "Muted")
        XCTAssertEqual(QuietFeedWordsOfAFeed.detail(group: "Home ", muted: true), "Home · Muted")
    }
}

/// The web as the tests have it: one picture, one page that sends the phone to
/// it, and one that sends the phone into its own network.
private final class QuietFakeWeb: URLProtocol, @unchecked Sendable {
    static let picture = URL(string: "https://pictures.example.com/kiln.png")!
    static let moved = URL(string: "https://pictures.example.com/moved.png")!
    static let inward = URL(string: "https://pictures.example.com/inward.png")!
    static let router = URL(string: "https://192.168.1.1/kiln.png")!
    private static let lock = NSLock()
    nonisolated(unsafe) private static var heard: [URL] = []
    static var asked: [URL] { lock.withLock { heard } }
    private static let png = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).pngData { context in
        UIColor(red: 0, green: 0, blue: 1, alpha: 1).setFill()
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
    }

    /// For the Feed's own connection and the system's shared one.
    @MainActor
    static func start() {
        lock.withLock { heard = [] }
        URLProtocol.registerClass(QuietFakeWeb.self)
        QuietPictures.testSession = QuietPictures.connection([QuietFakeWeb.self])
    }

    @MainActor
    static func stop() {
        URLProtocol.unregisterClass(QuietFakeWeb.self)
        QuietPictures.testSession = nil
    }

    override class func canInit(with request: URLRequest) -> Bool {
        [picture, moved, inward, router].contains { $0.host() == request.url?.host() }
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        Self.lock.withLock { Self.heard.append(url) }
        if let next = [Self.moved: Self.picture, Self.inward: Self.router][url] {
            let answer = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": next.absoluteString])!
            client.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: answer)
            client.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
            return client.urlProtocolDidFinishLoading(self)
        }
        let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "image/png"])!
        client.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Self.png)
        client.urlProtocolDidFinishLoading(self)
    }
}
