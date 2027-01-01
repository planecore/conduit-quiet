import Foundation

/// A list the agent writes on a schedule: the Feed's own items, and Ideas.
///
/// Neither needs anything new on the host. Each is one ordinary Hermes
/// scheduled job whose prompt asks for a JSON list, and Quiet reads the
/// answers from the job's runs. What the person asked for, liked and turned
/// down is kept in the job's prompt, so the next run knows it and every
/// device sees the same. Each is one list for all the agents.
enum QuietDigestKind: String, CaseIterable, Sendable {
    case feed, ideas

    /// How the job is found again. Shown in Hermes' own list of jobs.
    var jobName: String {
        switch self {
        case .feed: "Quiet Feed"
        case .ideas: "Quiet Ideas"
        }
    }

    /// Once a day, in the host's time zone.
    var schedule: String {
        switch self {
        case .feed: "0 7 * * *"
        case .ideas: "0 8 * * *"
        }
    }

    static func of(_ job: CronJob) -> QuietDigestKind? { allCases.first { $0.jobName == job.name } }
}

/// An agent the lists are written for.
struct QuietTeammate: Equatable, Identifiable {
    /// Its Hermes profile.
    let id: String
    let name: String
    let role: String
}

/// What the job's prompt holds of the person's.
struct QuietDigestBrief: Equatable {
    var request = ""
    /// Titles, newest first.
    var liked: [String] = []
    var declined: [String] = []
    var accepted: [String] = []
    /// The agents as the prompt last listed them, kept for when Hermes' own
    /// list isn't there to write a new one from.
    private var team: [String] = []

    static let requestLimit = 1_500
    static let remembered = 30

    static let defaultFeedRequest = "Make me a feed about my interests. Keep the tone clear and direct."

    mutating func like(_ title: String) { Self.note(title, in: &liked) }
    mutating func unlike(_ title: String) { liked.removeAll { $0 == Self.line(title) } }
    mutating func decline(_ title: String) {
        unlike(title)
        Self.note(title, in: &declined)
    }
    mutating func accept(_ title: String) { Self.note(title, in: &accepted) }

    func isLiked(_ title: String) -> Bool { liked.contains(Self.line(title)) }
    func isSettled(_ title: String) -> Bool {
        let line = Self.line(title)
        return declined.contains(line) || accepted.contains(line)
    }

    private static func note(_ title: String, in list: inout [String]) {
        let line = line(title)
        guard !line.isEmpty else { return }
        list.removeAll { $0 == line }
        list.insert(line, at: 0)
        if list.count > remembered { list.removeLast(list.count - remembered) }
    }

    /// One line, so it can't end its section or start another.
    static func line(_ title: String) -> String {
        String(title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
    }

    // MARK: In the prompt

    private static let teamHeader = "## The agents"
    private static func teamWords(for kind: QuietDigestKind) -> String {
        let all = """
        The person has several agents, listed below by id. This is for all of them together, not only for you. \
        Before you write, look at what the person did lately with each of the others: where you have session_search, \
        call it with "profile" set to that agent's id.
        """
        return switch kind {
        case .feed: all
        case .ideas:
            all + """
             Spread the ideas over the agents they suit. Give each idea an "agent", the id of the one that should do it, \
            and write it as that agent would.
            """
        }
    }
    private static let requestOpen = "<<<REQUEST"
    private static let requestClose = "REQUEST>>>"
    private static let likedHeader = "## They liked"
    private static let declinedHeader = "## They were not interested in"
    private static let acceptedHeader = "## They already took up"

    func prompt(for kind: QuietDigestKind, team: [QuietTeammate] = []) -> String {
        var parts = [kind.instructions]
        let listed = team.isEmpty ? self.team : team.map { mate in
            let role = Self.line(mate.role)
            return "\(mate.id): \(Self.line(mate.name))" + (role.isEmpty ? "" : ", \(role)")
        }
        if listed.count > 1 {
            parts.append(([Self.teamWords(for: kind), Self.teamHeader] + listed.map { "- \($0)" }).joined(separator: "\n"))
        }
        let asked = request.trimmingCharacters(in: .whitespacesAndNewlines)
        if !asked.isEmpty {
            parts.append("What they asked for, in their words:\n\(Self.requestOpen)\n\(asked)\n\(Self.requestClose)")
        }
        for (header, titles) in [(Self.likedHeader, liked), (Self.declinedHeader, declined), (Self.acceptedHeader, accepted)]
        where !titles.isEmpty {
            parts.append(([header] + titles.map { "- \($0)" }).joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    init(request: String = "") { self.request = request }

    init(prompt: String) {
        if let open = prompt.range(of: Self.requestOpen + "\n"),
           let close = prompt.range(of: "\n" + Self.requestClose, range: open.upperBound..<prompt.endIndex) {
            request = String(prompt[open.upperBound..<close.lowerBound])
        }
        func titles(_ header: String) -> [String] {
            guard let start = prompt.range(of: "\n" + header + "\n") else { return [] }
            return prompt[start.upperBound...]
                .split(separator: "\n", omittingEmptySubsequences: false)
                .prefix { $0.hasPrefix("- ") }
                .map { String($0.dropFirst(2)) }
        }
        liked = titles(Self.likedHeader)
        declined = titles(Self.declinedHeader)
        accepted = titles(Self.acceptedHeader)
        team = titles(Self.teamHeader)
    }

    /// One brief of several agents' own, the first one's words first. A
    /// request nobody changed adds nothing to one somebody wrote.
    static func merged(_ briefs: [QuietDigestBrief]) -> QuietDigestBrief {
        guard var all = briefs.first else { return QuietDigestBrief() }
        var requests: [String] = []
        for brief in briefs {
            let words = brief.request.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty, !requests.contains(words) { requests.append(words) }
        }
        let own = requests.filter { $0 != defaultFeedRequest }
        all.request = String((own.isEmpty ? requests : own).joined(separator: "\n\n").prefix(requestLimit))
        func titles(_ list: KeyPath<QuietDigestBrief, [String]>) -> [String] {
            var seen = Set<String>()
            return Array(briefs.flatMap { $0[keyPath: list] }.filter { seen.insert($0).inserted }.prefix(remembered))
        }
        all.declined = titles(\.declined)
        all.accepted = titles(\.accepted)
        all.liked = titles(\.liked).filter { !all.declined.contains($0) }
        return all
    }
}

extension QuietDigestKind {
    fileprivate var instructions: String {
        switch self {
        case .feed:
            """
            Write the next items of the person's personal feed. Use what you know about them and look things up; \
            only include what is true, new since your last run and useful to them. Two to five items, best first; \
            none is fine when nothing is worth their time. Write in the language they write to you in.

            Show, don't tell: the person looks at this for a minute. Whenever there are numbers, dates, places, choices or \
            several things, put them in a "card", which the app draws, and not in sentences. Then "body" is one short sentence, \
            or left out, and never says again what the card shows.

            Answer with one fenced json block and nothing else:
            ```json
            {"items": [{"emoji": "🎾", "title": "One short sentence", \
            "body": "One short sentence, 120 characters at most; without a card, two. Markdown links are fine.", \
            "why": "One sentence on why they are seeing this", \
            "link": "https://… the page it is from", \
            "card": {"type": "timeline", "timeline": [{"label": "Sat 13 Feb", "stops": [{"time": "19:30", "text": "Doors open"}]}]}}]}
            ```
            "link" is the address of the page you read, as you saw it, for everything you found on the web: the app takes the \
            item's picture from that page, so without it there is none. Prefer a page with a good picture of its own. \
            Never guess an address. Give "image" too, a picture's own https address, only when you saw a better one; \
            never a logo or an icon.

            A card is one of these. Use the shape that fits, not always the same one:
            - {"type": "timeline", "timeline": [{"label": "day or date", "stops": [{"time": "", "text": "", "place": "name and town"}]}]}: \
            dates and plans
            - {"type": "list", "list": [{"title": "", "detail": "", "value": "short", "url": "https://…"}]}: several things; \
            "ranked": true numbers them
            - {"type": "stats", "stats": [{"label": "", "value": "42 km", "detail": "", "change": "+3 km", "trend": "up", "tone": "good"}]}: \
            one to six numbers; trend is up, down or flat, tone good, bad or neutral
            - {"type": "chart", "chart": {"kind": "line", "labels": ["Mon", "Tue"], "series": [{"name": "", "values": [1, 2]}], "unit": ""}}: \
            how something changed; kind is line, bar, area or pie
            - {"type": "comparison", "options": [{"name": "", "summary": "", "facts": [{"label": "", "value": ""}], "pros": [""], \
            "cons": [""], "recommended": true}]}: two to four things to choose between
            - {"type": "places", "places": [{"name": "", "address": "", "note": ""}]}: where to go
            - {"type": "weather", "weather": {"place": "", "unit": "C", "days": [{"day": "Sat", "low": 8, "high": 15, \
            "condition": "partly_cloudy"}]}, "source": {"name": "", "url": "https://…"}}: a forecast, always with its source; condition is clear, partly_cloudy, cloudy, fog, drizzle, rain, heavy_rain, \
            thunderstorm, snow, sleet or wind
            - {"type": "table", "table": {"columns": [""], "rows": [[""]]}}, \
            {"type": "progress", "progress": [{"label": "", "value": 3, "goal": 5, "unit": ""}]}
            Any card can have a short "title" and a "source": {"name": "", "url": "https://…"}. Put in a card only what you know \
            or looked up, never a number you guessed. An item that is one thought needs no card.
            """
        case .ideas:
            """
            Suggest what you could do for the person next. Use what you know about them, their chats, plans and calendar. \
            Each idea is something you can actually do with the tools you have. Do none of it now: only suggest. \
            Three to six ideas, best first, none you suggested before. Write as yourself, in the language they write to you in.

            Answer with one fenced json block and nothing else:
            ```json
            {"items": [{"emoji": "🎁", "title": "What you can do, in one short sentence", "body": "Two or three sentences on how", \
            "theme": "A short section name such as Home or Travel", "start": "The message they would send you to begin"}]}
            ```
            """
        }
    }
}

/// One thing the agent wrote.
struct QuietDigestItem: Codable, Equatable, Identifiable, Sendable {
    struct Card: Codable, Equatable, Sendable {
        struct Row: Codable, Equatable, Sendable {
            var label: String
            var text: String
        }
        var title: String
        var rows: [Row]
    }

    var id: String
    var emoji: String?
    var title: String
    var body: String
    var why: String?
    var theme: String?
    /// The message that starts an idea.
    var start: String?
    /// Who would do it, by profile, on a list for several agents.
    var agent: String?
    var card: Card?
    /// A card of Hermes' as the chat has them, normalized (`QuietFeedCards`).
    var shown: String?
    /// A picture on the web that goes with it.
    var image: URL?
    /// The page it is from.
    var link: URL?
    var date: Date
}

/// One finished run and what it wrote. An empty list is an answer too.
struct QuietDigestRun: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var date: Date
    var items: [QuietDigestItem]
}

enum QuietDigestReader {
    /// The items in a run's answer; nil when it holds no list to read.
    static func items(in answer: String, run: String, date: Date) -> [QuietDigestItem]? {
        for candidate in candidates(in: answer) {
            guard let data = candidate.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            guard let rows = (json as? [String: Any])?["items"] as? [Any] ?? json as? [Any] else { continue }
            return rows.enumerated().compactMap { index, raw in
                (raw as? [String: Any]).flatMap { item($0, id: "\(run)#\(index)", date: date) }
            }
        }
        return nil
    }

    /// The fenced block, else the outermost braces: models forget the fence.
    private static func candidates(in answer: String) -> [String] {
        var found: [String] = []
        let fences = answer.components(separatedBy: "```")
        for index in stride(from: 1, to: fences.count, by: 2) {
            var block = fences[index]
            if let newline = block.firstIndex(of: "\n"), !block[..<newline].contains(where: { "{[".contains($0) }) {
                block = String(block[block.index(after: newline)...])
            }
            found.append(block)
        }
        if let open = answer.firstIndex(of: "{"), let close = answer.lastIndex(of: "}"), open < close {
            found.append(String(answer[open...close]))
        }
        return found
    }

    private static func item(_ raw: [String: Any], id: String, date: Date) -> QuietDigestItem? {
        func text(_ key: String, in object: [String: Any]) -> String? {
            (object[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let title = text("title", in: raw) else { return nil }
        let link = text("link", in: raw).flatMap(QuietPictures.address)
        var card: QuietDigestItem.Card?
        var shown: String?
        if let object = raw["card"] as? [String: Any] {
            let rows = (object["rows"] as? [[String: Any]] ?? []).compactMap { row in
                text("text", in: row).map { QuietDigestItem.Card.Row(label: text("label", in: row) ?? "", text: $0) }
            }
            if !rows.isEmpty { card = .init(title: text("title", in: object) ?? "", rows: rows) }
            shown = card == nil ? QuietFeedCards.kept(object, under: title, from: link) : nil
        }
        return QuietDigestItem(
            id: id, emoji: text("emoji", in: raw), title: title, body: text("body", in: raw) ?? "",
            why: text("why", in: raw), theme: text("theme", in: raw), start: text("start", in: raw),
            agent: text("agent", in: raw), card: card, shown: shown,
            image: text("image", in: raw).flatMap(QuietPictures.address),
            link: link, date: date
        )
    }
}
