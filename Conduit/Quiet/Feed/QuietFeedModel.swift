import SwiftUI

/// One item of the Feed, whoever wrote it.
struct QuietFeedItem: Identifiable, Equatable {
    enum Origin: Equatable {
        case digest(QuietDigestItem)
        case pulse(PulseCard)
        case report(FeedReportRow)
    }

    let id: String
    let origin: Origin
    let emoji: String?
    /// Stands where the emoji would for one that has none.
    let symbol: String
    let title: String
    let body: AttributedString
    let why: String?
    let source: String
    let date: Date
    /// A picture its writer gave it, and the page to take one from otherwise.
    var image: URL?
    var page: URL?
    /// The page it says it is from, to open.
    var link: URL?
    /// What it shows rather than says.
    var card: RichCard?

    /// The morning brief in Pulse's own parts, where it gives them.
    private var brief: QuietFeedWords?

    var plainBody: String { String(body.characters) }
    var words: QuietFeedWords { brief ?? QuietFeedWords(body) }

    // MARK: Adapters

    init(_ item: QuietDigestItem) {
        id = "digest|\(item.id)"
        origin = .digest(item)
        emoji = item.emoji
        symbol = "sparkles"
        title = item.title
        body = Self.words(item.body)
        why = item.why
        source = String(localized: "Written for your feed")
        date = item.date
        image = item.image
        link = item.link
        page = item.link ?? Self.page(in: body)
        card = item.shown.flatMap(QuietFeedCards.card)
    }

    /// Nil for a card that is done, waits for the brief, or asks for an
    /// answer (Ideas has those).
    init?(_ card: PulseCard) {
        guard !card.isCleared, !card.isHeld, !card.isProposal else { return nil }
        let said = Self.withoutNotice(card.title.isEmpty ? card.heading : card.title, card.formattedNews)
        let (emoji, title) = QuietEmoji.leading(of: said.title)
        id = "pulse|\(card.id)"
        origin = .pulse(card)
        self.emoji = emoji ?? (card.isMorningBrief ? "☀️" : nil)
        symbol = card.isNoticed ? "eye" : "bell"
        self.title = title
        // Pulse sends a short item's words as its heading too: once is enough.
        body = Self.repeats(title: title, body: String(said.body.characters)) ? AttributedString() : said.body
        why = card.why.isEmpty ? nil : card.why
        source = card.chatTitle.isEmpty ? String(localized: "Noticed for you") : card.chatTitle
        date = card.updatedAt ?? card.createdAt ?? .distantPast
        page = Self.page(in: body)
        if case let .brief(summary, today, open, _)? = card.look?.body {
            brief = QuietFeedWords(summary: summary, today: today, open: open)
        }
    }

    init(_ row: FeedReportRow) {
        let said = Self.withoutNotice(row.report.title, Self.words(row.report.body))
        let (emoji, title) = QuietEmoji.leading(of: said.title)
        id = "report|\(row.id)"
        origin = .report(row)
        self.emoji = emoji
        symbol = row.report.severity == .info ? "tray" : "exclamationmark.triangle"
        self.title = title
        var words = said.body
        for link in row.report.links {
            if !words.characters.isEmpty { words += AttributedString("\n") }
            var text = AttributedString(link.title)
            text.link = link.url
            words += text
        }
        body = words
        why = nil
        source = row.report.feedName
        date = row.report.at
    }

    /// The words under a heading say the heading again, whole or cut short.
    nonisolated static func repeats(title: String, body: String) -> Bool {
        func plain(_ text: String) -> String {
            var words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            for end in ["…", "..."] where words.hasSuffix(end) { words.removeLast(end.count) }
            return words.trimmingCharacters(in: .whitespaces).lowercased()
        }
        let (title, body) = (plain(title), plain(body))
        guard !title.isEmpty, !body.isEmpty else { return false }
        return title == body || (body.count >= 24 && title.hasPrefix(body)) || (title.count >= 24 && body.hasPrefix(title) && body.count - title.count < 8)
    }

    /// Newest first; what was written together keeps its order.
    static func merged(_ parts: [[QuietFeedItem]]) -> [QuietFeedItem] {
        parts.joined().enumerated()
            .sorted { $0.element.date == $1.element.date ? $0.offset < $1.offset : $0.element.date > $1.element.date }
            .map(\.element)
    }

    /// Pulse's cards, with one morning brief at most: each says again what
    /// is still open, so a new one stands in for those before it.
    static func items(of cards: [PulseCard]) -> [QuietFeedItem] {
        let latest = cards.filter(\.isMorningBrief).max { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        return cards.filter { !$0.isMorningBrief || $0.id == latest?.id }.compactMap(QuietFeedItem.init)
    }

    /// The first page on the open web it links.
    private static func page(in body: AttributedString) -> URL? {
        body.runs.lazy.compactMap { $0.link.flatMap { QuietPictures.address($0.absoluteString) } }.first
    }

    static func words(_ markdown: String) -> AttributedString {
        (try? AttributedString(
            markdown: markdown.trimmingCharacters(in: .whitespacesAndNewlines),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(markdown)
    }

    /// Hermes says so in the reply's first line when another model answered
    /// for the one that was down, and whoever wrote the item took that line
    /// for its title. The words under it open the item instead.
    static func withoutNotice(_ title: String, _ body: AttributedString) -> (title: String, body: AttributedString) {
        var body = body
        // The same note at the head of the words goes too.
        while let line = firstLine(of: body), isNotice(line.words) { body = line.rest }
        guard isNotice(title), let line = firstLine(of: body) else { return (title, body) }
        return (line.words, line.rest)
    }

    static func isNotice(_ line: String) -> Bool {
        line.drop { !$0.isLetter }.lowercased().hasPrefix("provider fallback:")
    }

    private static func firstLine(of body: AttributedString) -> (words: String, rest: AttributedString)? {
        let characters = body.characters
        guard let start = characters.firstIndex(where: { !$0.isWhitespace }) else { return nil }
        let end = characters[start...].firstIndex(where: \.isNewline) ?? characters.endIndex
        let words = String(characters[start..<end]).trimmingCharacters(in: .whitespaces)
        let rest = end == characters.endIndex ? AttributedString() : AttributedString(body[characters.index(after: end)...])
        return (words, rest)
    }

    /// Its words, or its card's where it has none of its own.
    var summary: String {
        let body = plainBody.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? card.map(QuietFeedCards.words) ?? "" : body
    }

    /// What Discuss puts in the composer.
    var discussPrompt: String {
        let body = plainBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let about = [title, body, card.map(QuietFeedCards.words) ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
        return [String(localized: "About this from my feed:"),
                [String(about.prefix(2_000)), link?.absoluteString].compactMap { $0 }.joined(separator: "\n"), ""]
            .joined(separator: "\n\n")
    }
}

extension PulseCard {
    var isMorningBrief: Bool { kind == "brief" }
}

/// An emoji a title starts with, apart from its words.
enum QuietEmoji {
    static func leading(of title: String) -> (emoji: String?, rest: String) {
        guard let first = title.first, isEmoji(first) else { return (nil, title) }
        let rest = title.dropFirst().trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? (nil, title) : (String(first), rest)
    }

    static func first(in title: String) -> String? { title.first(where: isEmoji).map(String.init) }

    static func isEmoji(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.properties.isEmojiPresentation
            || (scalar.properties.isEmoji && character.unicodeScalars.contains { $0.value == 0xFE0F })
    }
}

/// What Pulse noticed and the Inbox's reports, beside the agent's own items.
@MainActor
final class QuietFeedModel: ObservableObject {
    let digest = QuietDigestModel(kind: .feed)
    @Published private(set) var cards: [PulseCard] = []
    @Published private(set) var reports: [FeedReportRow] = []
    @Published private(set) var hasLoaded = false
    private var scope: String?

    /// Only what the agents wrote: reading the rest marks it as seen.
    func loadWritten(_ appState: AppState) async {
        follow(appState)
        await digest.load()
    }

    private func follow(_ appState: AppState) {
        let scope = appState.quietTeamScope
        if self.scope != scope {
            self.scope = scope
            cards = []
            reports = []
            hasLoaded = false
        }
        digest.follow(appState.quietDigestSource, scope: scope)
    }

    func load(_ appState: AppState) async {
        follow(appState)
        let scope = appState.quietTeamScope
        async let written: Void = digest.load()
        async let noticed: Void = loadCards(appState, scope: scope)
        async let sent: Void = loadReports(appState, scope: scope)
        _ = await (written, noticed, sent)
        guard scope == self.scope, !Task.isCancelled else { return }
        hasLoaded = true
        // Without Pulse nothing told that the Feed was read: its own job's
        // dot stayed for good.
        if appState.isConnected, !appState.showsPulseScreen { appState.quietSawFeed() }
    }

    func items() -> [QuietFeedItem] {
        QuietFeedItem.merged([
            digest.runs.flatMap(\.items).map(QuietFeedItem.init),
            QuietFeedItem.items(of: cards),
            reports.map(QuietFeedItem.init),
        ])
    }

    private func loadCards(_ appState: AppState, scope: String) async {
        #if DEBUG
        if let samples = QuietUITestFixture.pulseCards {
            cards = samples
            return appState.quietSawFeed()
        }
        #endif
        guard appState.showsPulseScreen, appState.isConnected else { return }
        guard let page = try? await appState.pulseClient.feed(
            proposals: appState.pulseSuggests, looks: appState.pulseLooks
        ), scope == self.scope, scope == appState.quietTeamScope else { return }
        appState.applyPulseFeed(page)
        cards = page.cards
        // Seen here is seen there.
        guard (try? await appState.pulseClient.markSeen(nil)) != nil else { return }
        appState.quietSawFeed()
    }

    private func loadReports(_ appState: AppState, scope: String) async {
        guard appState.isConnected else { return }
        var read: [FeedReportRow] = []
        for source in appState.feedSources where source.dashboardID == nil {
            guard let page = try? await appState.feedsClient(for: source).reports(feed: nil) else { continue }
            guard scope == self.scope else { return }
            read += page.reports.map { FeedReportRow(source: source, report: $0, dashboard: appState.activeDashboardID) }
            let unread = page.reports.filter { !$0.read }.map(\.id)
            if !unread.isEmpty { try? await appState.feedsClient(for: source).mark(unread, read: true) }
        }
        guard scope == self.scope else { return }
        reports = read
    }

    /// Liked, not liked, or nil for one nobody can like.
    func isLiked(_ item: QuietFeedItem) -> Bool? {
        switch item.origin {
        case .digest(let written): digest.brief?.isLiked(written.title) ?? false
        case .pulse(let card): card.isRatable ? card.rating == "up" : nil
        case .report: nil
        }
    }

    func toggleLike(_ item: QuietFeedItem, in appState: AppState) {
        switch item.origin {
        case .digest(let written):
            let title = written.title
            if digest.brief?.isLiked(title) == true {
                digest.change { $0.unlike(title) }
            } else {
                digest.change { $0.like(title) }
            }
        case .pulse(let card):
            // Pulse can't take a rating back.
            guard card.rating != "up", let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
            let before = cards[index].rating, client = appState.pulseClient
            cards[index].rating = "up"
            Task {
                do { _ = try await client.rate(card: card.id, up: true) } catch {
                    if let index = cards.firstIndex(where: { $0.id == card.id }) { cards[index].rating = before }
                }
            }
        case .report: break
        }
    }
}
