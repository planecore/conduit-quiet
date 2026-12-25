#if DEBUG
import Foundation

/// Samples for the pages beside the chat, under the same switch as
/// QuietUITestFixture's chats.
extension QuietUITestFixture {
    /// Shows every page as it is before anything was set up.
    static let emptyArgument = "-QUIET_UI_TEST_EMPTY"
    /// Leaves the artifacts site real, for signing in to it.
    static let siteArgument = "-QUIET_UI_TEST_REAL_SITE"

    /// `-QUIET_UI_TEST_PLACE feed`: opens there instead of on the chat.
    static var place: QuietDestination? {
        guard isEnabled else { return nil }
        switch UserDefaults.standard.string(forKey: "QUIET_UI_TEST_PLACE") {
        case "library": return .library
        case "connectors": return .connectors
        case "space": return siteApps?.first.map { .space(QuietSpace($0)) }
        case let name?: return QuietTab(rawValue: name).map(QuietDestination.init)
        case nil: return nil
        }
    }

    private static func has(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    static let digestSource: QuietDigestSource? = isEnabled ? QuietSampleDigests(isEmpty: has(emptyArgument)) : nil

    static var siteApps: [QuietSiteApp]? {
        guard isEnabled, !has(siteArgument) else { return nil }
        guard !has(emptyArgument) else { return [] }
        return [
            app("orkney", "🌊 Orkney in May", "Ferries, beds and a list of stones", hours: 5),
            app("kiln", "Kiln log", "Every firing, and what went wrong", hours: 30, isPublic: true),
            app("practice", "🎻 Practice", "Minutes a day, with excuses", hours: 80),
        ]
    }

    private static func app(_ name: String, _ title: String, _ detail: String, hours: Double,
                            isPublic: Bool = false) -> QuietSiteApp {
        QuietSiteApp(name: name, title: title, detail: detail, isPublic: isPublic,
                     url: URL(string: "https://example.com/\(name)")!, updated: Date(timeIntervalSinceNow: -hours * 3_600))
    }

    static func addPages(to appState: AppState) {
        UserDefaults.standard.register(defaults: [Predictive.repliesKey: true])
        appState.predictiveSender = { _ in
            ["replies": [
                ["text": "Lovely, send it to Theo", "p": 0.6],
                ["text": "Make the second photo the cover", "p": 0.3],
                ["text": "Not yet, I want to fix the prices", "p": 0.1],
            ]]
        }
        guard !has(emptyArgument) else { return }
        appState.cronJobs = [
            job("j1", "Watch for cheap ferries to Orkney", next: 9, last: -15),
            job("j2", "Check if a kiln slot frees up", next: 2, last: -4),
            job("j3", "Sunday studio numbers", next: 70, last: -98, error: "timeout"),
            job("j4", "Remind me to oil the bike", next: nil, last: -200, isOn: false),
        ]
        let rows: [[String: Any]] = [
            ["ref": "w1", "kind": "workstream", "status": "running", "title": "Get Nora's wedding bowls out on time",
             "session_id": "quiet-side-1", "updated_at": Date().timeIntervalSince1970 - 300, "manage": ["resolve"],
             "checklist": [["step": "Settle on a glaze", "state": "done"], ["step": "Throw sixteen, to keep twelve", "state": "doing"],
                           ["step": "Fire them and pack them", "state": "todo"]]],
            ["ref": "w2", "kind": "workstream", "status": "ready", "title": "Find a cheaper clay supplier",
             "session_id": "quiet-side-4", "result": "Two are cheaper. The one in Leith also delivers.",
             "updated_at": Date().timeIntervalSince1970 - 9_000, "manage": ["resolve"]],
        ]
        if let work = BotWorkSnapshot(response: ["ok": true, "policy": "open", "work": rows], profile: "default") {
            appState.botWork.set(work)
        }
    }

    private static func job(_ id: String, _ name: String, next: Double?, last: Double, isOn: Bool = true,
                            error: String? = nil) -> CronJob {
        func time(_ hours: Double) -> String {
            ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: hours * 3_600))
        }
        return CronJob(
            enabled: isOn, id: id, lastError: error, lastRunAt: time(last), name: name, nextRunAt: next.map(time),
            prompt: "Look it up and tell me only when something changed.",
            schedule: CronSchedule(expr: "0 8 * * *", kind: "cron")
        )
    }
}

/// The lists as an agent would have written them, kept in memory.
@MainActor
private final class QuietSampleDigests: QuietDigestSource {
    private var briefs: [QuietDigestKind: QuietDigestBrief] = [:]
    private var written: [QuietDigestKind: [QuietDigestRun]] = [:]

    nonisolated init(isEmpty: Bool) {
        guard !isEmpty else { return }
        MainActor.assumeIsolated {
            briefs = [.feed: QuietDigestBrief(request: QuietDigestBrief.defaultFeedRequest), .ideas: QuietDigestBrief()]
            written = [.feed: [Self.run("f1", hours: 1, Self.feed), Self.run("f2", hours: 25, Self.older)],
                       .ideas: [Self.run("i1", hours: 3, Self.ideas)]]
        }
    }

    func brief(_ kind: QuietDigestKind) async throws -> QuietDigestBrief? { briefs[kind] }
    func keptRuns(_ kind: QuietDigestKind) -> [QuietDigestRun] { written[kind] ?? [] }
    func runs(_ kind: QuietDigestKind) async throws -> [QuietDigestRun] { written[kind] ?? [] }
    func save(_ brief: QuietDigestBrief, _ kind: QuietDigestKind) async throws { briefs[kind] = brief }
    func generate(_ kind: QuietDigestKind) async throws {
        Task {
            try? await Task.sleep(for: .seconds(4))
            let answer = kind == .feed ? Self.feed : Self.ideas
            written[kind, default: []].insert(Self.run(UUID().uuidString, hours: 0, answer), at: 0)
        }
    }

    private static func run(_ id: String, hours: Double, _ answer: String) -> QuietDigestRun {
        let date = Date(timeIntervalSinceNow: -hours * 3_600)
        return QuietDigestRun(id: id, date: date, items: QuietDigestReader.items(in: answer, run: id, date: date) ?? [])
    }

    private static let feed = """
    ```json
    {"items": [
     {"emoji": "🌌", "title": "The northern lights might reach Edinburgh tonight",
      "body": "The forecast is strongest around 23:00, and the sky to the north should be clear. Here is [where to look](https://example.com/link) without leaving the city.",
      "why": "You asked about this last week.",
      "card": {"title": "If you go", "rows": [{"label": "When", "text": "From about 22:30"}, {"label": "Where", "text": "Anywhere dark, facing north"}, {"label": "Bring", "text": "The big flask"}]}},
     {"emoji": "🏺", "title": "Why glaze crawls, by someone who gave up on it twice", "body": "It's nearly always dust or oil on the bisque. A wipe with a damp sponge first, and nothing thicker than cream.", "why": "Your celadon crawled again on Tuesday."}
    ]}
    ```
    """

    private static let older = """
    {"items": [{"emoji": "🎻", "title": "A slower way into the Bach prelude", "body": "One bar a day, and never starting from the top. The recording that comes with it is lovely too.", "why": "You've been stuck on bar 12."}]}
    """

    private static let ideas = """
    {"items": [
     {"emoji": "🥣", "title": "I can sort out the packing for Nora's bowls", "body": "Sixteen bowls, one courier, and your history with bubble wrap. I'd find boxes that fit, order enough for all of them and write the labels.", "theme": "Studio", "start": "Sort out the packing for Nora's bowls."},
     {"emoji": "🏷️", "title": "I can give the shop photos real names", "body": "There are 214 files called IMG something. I'd look at each one and name it after the bowl in it.", "theme": "Studio"},
     {"emoji": "🚲", "title": "I can plan Orkney around the wind", "body": "You said never again about cycling into it. I'd check which way it usually blows in May, and order the stops so that it's behind you.", "theme": "Trips"}
    ]}
    """
}
#endif
