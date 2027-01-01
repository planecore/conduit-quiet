#if DEBUG
import UIKit
import UserNotifications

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
        case "space":
            // `-QUIET_UI_TEST_SPACE http://localhost:8000/`: a page that loads.
            if let url = UserDefaults.standard.string(forKey: "QUIET_UI_TEST_SPACE").flatMap(URL.init(string:)) {
                return .space(QuietSpace(QuietSiteApp(name: "local", title: "Local", detail: "", isPublic: false, url: url, updated: .now)))
            }
            return siteApps?.first.map { .space(QuietSpace($0)) }
        case let name?: return QuietTab(rawValue: name).map(QuietDestination.init)
        case nil: return nil
        }
    }

    /// `-QUIET_UI_TEST_SETTINGS general`: the Mac app opens Settings there.
    static var settingsPage: String? { isEnabled ? UserDefaults.standard.string(forKey: "QUIET_UI_TEST_SETTINGS") : nil }

    /// `-QUIET_UI_TEST_NESTED`: a work's chat opens by itself, over the main one.
    static var opensWork: Bool { isEnabled && has("-QUIET_UI_TEST_NESTED") }
    /// `-QUIET_UI_TEST_PANELS`: the Mac's sidebar and the bot's panel open and close by themselves.
    static var movesPanels: Bool { isEnabled && has("-QUIET_UI_TEST_PANELS") }

    /// `-QUIET_UI_TEST_SCROLLED`: the Mac's chat is scrolled up.
    static var scrollsUp: Bool { isEnabled && has("-QUIET_UI_TEST_SCROLLED") }

    /// `-QUIET_UI_TEST_PICK`: the Mac app opens the last side chat, as a click does.
    static var picksSideChat: Bool { isEnabled && has("-QUIET_UI_TEST_PICK") }

    /// `-QUIET_UI_TEST_WALK`: the bot's page beside a Mac's chat opens each of its own in turn.
    static var walksAgentPages: Bool { isEnabled && has("-QUIET_UI_TEST_WALK") }

    private static func has(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    static let digestSource: QuietDigestSource? = isEnabled ? QuietSampleDigests(isEmpty: has(emptyArgument)) : nil

    /// What the pages the sample chat links say of themselves.
    @MainActor static func keepLinkedPages() {
        let picture = URL(string: "https://example.com/bowls.jpg")!
        QuietPictures.keep(bowls, for: picture)
        QuietPictures.keep(.init(title: "Autumn bowls, batch 14", picture: picture), for: URL(string: "https://example.com/page/")!)
        QuietPictures.keep(.init(title: "How to post a ceramic bowl so that it arrives as one bowl"), for: URL(string: "https://example.com/guide")!)
    }

    /// Three glazed bowls on a shelf.
    private static var bowls: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).image { page in
            func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
            color(0.95, 0.90, 0.83).setFill()
            page.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            color(0.76, 0.60, 0.44).setFill()
            page.fill(CGRect(x: 0, y: 300, width: 600, height: 100))
            let bowls = [(150.0, 105.0, color(0.55, 0.70, 0.62), color(0.40, 0.55, 0.48)),
                         (450.0, 105.0, color(0.36, 0.45, 0.60), color(0.24, 0.31, 0.45)),
                         (300.0, 130.0, color(0.71, 0.33, 0.22), color(0.50, 0.21, 0.14))]
            for (x, radius, glaze, inside) in bowls {
                let top = 325 - radius * 1.1
                glaze.setFill()
                UIBezierPath(rect: CGRect(x: x - radius * 0.35, y: 308, width: radius * 0.7, height: 17)).fill()
                let side = UIBezierPath()
                side.move(to: CGPoint(x: x - radius, y: top))
                side.addCurve(to: CGPoint(x: x + radius, y: top), controlPoint1: CGPoint(x: x - radius * 0.8, y: 350),
                              controlPoint2: CGPoint(x: x + radius * 0.8, y: 350))
                side.fill()
                UIBezierPath(ovalIn: CGRect(x: x - radius, y: top - radius * 0.2, width: radius * 2, height: radius * 0.4)).fill()
                inside.setFill()
                UIBezierPath(ovalIn: CGRect(x: x - radius * 0.93, y: top - radius * 0.155, width: radius * 1.86, height: radius * 0.31)).fill()
            }
        }
    }

    /// Two mornings' briefs, as Pulse hands them over.
    static var pulseCards: [PulseCard]? {
        guard isEnabled else { return nil }
        guard !has(emptyArgument) else { return [] }
        func brief(_ id: Int, hours: Double, _ summary: String, today: [String], open: [String]) -> PulseCard? {
            PulseCard(json: [
                "id": id, "kind": "brief", "level": "push", "created_at": Date().timeIntervalSince1970 - hours * 3_600,
                "news": ([summary, "", "Today:"] + today.map { "- " + $0 } + ["", "Still open:"] + open.map { "- " + $0 })
                    .joined(separator: "\n"),
                "look": ["shape": "brief", "line": summary,
                         "facts": ["summary": summary, "today": today, "open": open, "counts": ["held": 0]]],
            ])
        }
        let open = ["Theo needs the glaze order by Thursday", "Nora hasn't said how many bowls she wants for the wedding, and it's in five weeks"]
        return [
            brief(1, hours: 2, "A quiet evening: six mugs to wrap, and one cat to apologise to.",
                  today: ["19:00: Wrap the six mugs for the shop in Leith, and leave them by the door", "20:00: Cello, the slow version"], open: open),
            brief(2, hours: 26, "Yesterday: one firing, no casualties.", today: ["10:30: Opened the kiln"], open: open),
        ].compactMap { $0 }
    }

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
                     url: URL(string: "https://artifacts.example.com/\(name)/")!, updated: Date(timeIntervalSinceNow: -hours * 3_600))
    }

    /// A job's answer and Pulse's news came and weren't opened.
    static let newAnswerArgument = "-QUIET_UI_TEST_NEWS"
    static var hasNews: Bool { isEnabled && has(newAnswerArgument) }

    /// Takes notifications sent to a simulator, Pulse's from the chat `quiet-pulse`.
    static let pushesArgument = "-QUIET_UI_TEST_PUSHES"

    static func answer(_ run: String) -> String? {
        guard isEnabled else { return nil }
        return """
        **Thursday at 14:00** just came free, because someone's vase exploded. Nobody was hurt, except the vase.

        | Slot | Kiln | Price |
        | --- | --- | --- |
        | Thu 14:00 | The big one | £38 |
        | Sat 09:00 | The small one | £22 |

        1. Thursday fits all sixteen of Nora's bowls.
        2. Saturday fits nine, and leaves you with the cat.

        I haven't booked anything. Say the word and I'll take Thursday.
        """
    }

    static func addPages(to appState: AppState) {
        UserDefaults.standard.register(defaults: [Predictive.repliesKey: !QuietSampleMail.isOn && !QuietSampleBoards.isOn])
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
            job("j5", "kiln-temperature", next: 0.05, last: -0.05, every: "*/5 * * * *"),
            job("j6", "shop-stock", next: 0.1, last: -0.1, every: "*/10 * * * *"),
            job("j7", "Place rule: Leaving the studio: is the kiln off", next: 9_000, last: nil, every: "0 4 29 2 *"),
        ]
        appState.cronSessions = [("j1", 15.0), ("j2", 4.0), ("j3", 98.0)].map { job, hours in
            SessionSummary(
                id: "cron_\(job)_20270101_080000", alternateIds: [], title: "", model: "Hermes", updatedLabel: "",
                lastActivityAt: Date().timeIntervalSince1970 - hours * 3_600, profile: "default", source: .cron,
                isActive: false, isArchived: false
            )
        }
        if has(pushesArgument) {
            appState.pulseHomeChatID = "quiet-pulse"
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) }
        }
        if has(newAnswerArgument) {
            var unseen = QuietNews.Unseen()
            unseen.feed = true
            unseen.agents = ["money"]
            unseen.answers = [QuietJobAnswer(
                id: "cron_j2_20270101_080000", profile: "default", title: "Check if a kiln slot frees up",
                date: Date(timeIntervalSinceNow: -4 * 3_600), opening: "Thursday at 14:00 just came free, because someone's vase exploded."
            )]
            QuietNews.shared.note(unseen)
        }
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

    private static func job(_ id: String, _ name: String, next: Double?, last: Double?, isOn: Bool = true,
                            error: String? = nil, every: String = "0 8 * * *") -> CronJob {
        func time(_ hours: Double) -> String {
            ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: hours * 3_600))
        }
        return CronJob(
            enabled: isOn, id: id, lastError: error, lastRunAt: last.map(time), name: name, nextRunAt: next.map(time),
            prompt: "Look it up and tell me only when something changed.",
            schedule: CronSchedule(expr: every, kind: "cron")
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
            QuietPictures.keep(Self.picture, for: URL(string: "https://example.com/picture.jpg")!)
            briefs = [.feed: QuietDigestBrief(request: QuietDigestBrief.defaultFeedRequest), .ideas: QuietDigestBrief()]
            // `-QUIET_UI_TEST_FEED <file>`: a run's answer to show instead.
            let given = UserDefaults.standard.string(forKey: "QUIET_UI_TEST_FEED").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            written = [.feed: [Self.run("f1", hours: 1, given ?? Self.feed), Self.run("f2", hours: 25, Self.older)],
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

    /// Stands in for a picture from the web: northern lights over a dark sea.
    fileprivate static var picture: UIImage {
        let size = CGSize(width: 1_200, height: 800)
        return UIGraphicsImageRenderer(size: size).image { page in
            let context = page.cgContext
            func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
                CGColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
            }
            func fade(_ colors: [CGColor], from top: CGFloat, to bottom: CGFloat) {
                guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil) else { return }
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom), options: [])
            }
            fade([color(0x0B1033), color(0x1B2A5C), color(0x2F5C7A)], from: 0, to: 620)
            for star in 0..<90 {
                let side = CGFloat(star % 3) + 2
                context.setFillColor(color(0xFFFFFF, 0.35 + CGFloat(star % 5) * 0.12))
                context.fillEllipse(in: CGRect(x: CGFloat(star * 397 % 1_200), y: CGFloat(star * 211 % 480), width: side, height: side))
            }
            // Curtains of light: thin strips along a wave, bright at the foot.
            for (base, height, hue) in [(430.0, 300.0, 0x4DF0A8), (350.0, 260.0, 0x58D8E8), (480.0, 200.0, 0xA78BFA)] {
                for x in stride(from: 0.0, to: 1_200, by: 6) {
                    let foot = base + sin(x / 170 + base) * 55 + sin(x / 61) * 14
                    let tall = height * (0.7 + 0.3 * sin(x / 43 + height))
                    context.saveGState()
                    context.clip(to: CGRect(x: x, y: foot - tall, width: 6, height: tall))
                    fade([color(hue, 0), color(hue, 0.42)], from: foot - tall, to: foot)
                    context.restoreGState()
                }
            }
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: 620, width: 1_200, height: 180))
            fade([color(0x2A6A78), color(0x0B1530)], from: 620, to: 800)
            context.restoreGState()
            for (height, hue) in [(110.0, 0x16244A), (60.0, 0x0A1128)] {
                let hills = UIBezierPath()
                hills.move(to: CGPoint(x: 0, y: 625))
                for x in stride(from: 0.0, through: 1_200, by: 10) {
                    hills.addLine(to: CGPoint(x: x, y: 622 - height * abs(sin(x / 260 + height)) * (0.6 + 0.4 * sin(x / 90))))
                }
                hills.addLine(to: CGPoint(x: 1_200, y: 625))
                UIColor(cgColor: color(hue)).setFill()
                hills.fill()
            }
        }
    }

    private static let feed = """
    ```json
    {"items": [
     {"emoji": "🌌", "title": "The northern lights might reach Edinburgh tonight",
      "body": "Clear to the north, and strongest around 23:00.",
      "why": "You missed them twice, and were sad about it both times.", "image": "https://example.com/picture.jpg", "link": "https://example.com/link",
      "card": {"type": "timeline", "title": "If you go", "timeline": [{"label": "Tonight", "stops": [
       {"time": "22:30", "text": "Leave, with the big flask"}, {"time": "23:00", "text": "Calton Hill, facing north", "place": "Calton Hill, Edinburgh"}, {"time": "00:30", "text": "Last bus home"}]}]}},
     {"emoji": "🏃", "title": "Your easiest 40 km week so far",
      "card": {"type": "stats", "stats": [{"label": "Distance", "value": "41 km", "change": "+6 km", "trend": "up", "tone": "good"}, {"label": "Pace", "value": "5:52", "detail": "per km", "change": "-0:08", "trend": "down", "tone": "good"}, {"label": "Longest", "value": "16 km", "detail": "on Sunday"}]},
      "why": "You are training for the spring half."},
     {"emoji": "🔥", "title": "Three kilns that fit the shed", "body": "All under your limit, and all on a normal plug.",
      "link": "https://example.com/kilns", "why": "You asked me to keep an eye on them.",
      "card": {"type": "comparison", "options": [
       {"name": "Ember 30", "summary": "Small and quick", "facts": [{"label": "Price", "value": "£640"}, {"label": "Inside", "value": "30 l"}], "pros": ["Ready in six hours"], "cons": ["Four bowls at a time"]},
       {"name": "Ember 60", "summary": "Room for a whole set", "facts": [{"label": "Price", "value": "£890"}, {"label": "Inside", "value": "60 l"}], "pros": ["Nora's bowls in two firings"], "recommended": true},
       {"name": "Tor Studio", "summary": "The one with the good lid", "facts": [{"label": "Price", "value": "£910"}, {"label": "Inside", "value": "54 l"}], "cons": ["Six weeks to arrive"]}]}},
     {"emoji": "🎧", "title": "Worth your ears this week",
      "card": {"type": "list", "ranked": true, "list": [{"title": "The glaze that never was", "detail": "On the lost recipes of a small pottery", "value": "42 min", "url": "https://example.com/a"}, {"title": "Running slowly, on purpose", "detail": "Why easy days work", "value": "28 min", "url": "https://example.com/b"}]}},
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
