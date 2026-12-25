import Foundation

/// A list the agent writes on a schedule: the Feed's own items, and Ideas.
///
/// Neither needs anything new on the host. Each is one ordinary Hermes
/// scheduled job whose prompt asks for a JSON list, and Quiet reads the
/// answers from the job's runs. What the person asked for, liked and turned
/// down is kept in the job's prompt, so the next run knows it and every
/// device sees the same.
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

    /// One list for all the agents, in place of one for each.
    var isShared: Bool { self == .ideas }

    static func of(_ job: CronJob) -> QuietDigestKind? { allCases.first { $0.jobName == job.name } }
}

/// An agent the shared list is written for.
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
    private static let teamWords = """
    The person has several agents, listed below by id. These ideas are for all of them together, not only for you: \
    where your tools let you read the others' memories and recent chats, do. Give each idea an "agent", the id of the \
    one that should do it, and write it as that agent would.
    """
    private static let requestOpen = "<<<REQUEST"
    private static let requestClose = "REQUEST>>>"
    private static let likedHeader = "## They liked"
    private static let declinedHeader = "## They were not interested in"
    private static let acceptedHeader = "## They already took up"

    func prompt(for kind: QuietDigestKind, team: [QuietTeammate] = []) -> String {
        var parts = [kind.instructions]
        if kind.isShared, team.count > 1 {
            parts.append(([Self.teamWords, Self.teamHeader] + team.map { mate in
                let role = Self.line(mate.role)
                return "- \(mate.id): \(Self.line(mate.name))" + (role.isEmpty ? "" : ", \(role)")
            }).joined(separator: "\n"))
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

            Answer with one fenced json block and nothing else:
            ```json
            {"items": [{"emoji": "🎾", "title": "One short sentence", "body": "Two or three sentences. Markdown links are fine.", \
            "why": "One sentence on why they are seeing this", \
            "card": {"title": "Optional: a short timeline or list", "rows": [{"label": "Jan 13", "text": "What happens"}]}}]}
            ```
            Leave "card" out unless a few dates or facts read better as a list.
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
        var card: QuietDigestItem.Card?
        if let object = raw["card"] as? [String: Any] {
            let rows = (object["rows"] as? [[String: Any]] ?? []).compactMap { row in
                text("text", in: row).map { QuietDigestItem.Card.Row(label: text("label", in: row) ?? "", text: $0) }
            }
            if !rows.isEmpty { card = .init(title: text("title", in: object) ?? "", rows: rows) }
        }
        return QuietDigestItem(
            id: id, emoji: text("emoji", in: raw), title: title, body: text("body", in: raw) ?? "",
            why: text("why", in: raw), theme: text("theme", in: raw), start: text("start", in: raw),
            agent: text("agent", in: raw), card: card, date: date
        )
    }
}
