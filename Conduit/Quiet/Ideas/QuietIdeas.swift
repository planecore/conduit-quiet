import Foundation

/// Something the agent offers to do.
struct QuietIdea: Identifiable, Equatable {
    enum Origin: Equatable {
        case digest(QuietDigestItem)
        /// A change Pulse would make on the phone, waiting for a yes.
        case proposal(PulseCard, PulseProposal)
    }

    let id: String
    let origin: Origin
    let emoji: String?
    let title: String
    let body: String
    let theme: String
    /// Who would do it, by profile; nil for the agent in use.
    let agent: String?

    init(_ item: QuietDigestItem) {
        id = "digest|\(item.id)"
        origin = .digest(item)
        emoji = item.emoji
        title = item.title
        body = String(QuietFeedItem.words(item.body).characters)
        theme = item.theme ?? String(localized: "For you")
        agent = item.agent
    }

    init?(_ card: PulseCard) {
        guard card.isProposal, let proposal = card.proposal, proposal.isOpen else { return nil }
        id = "pulse|\(card.id)"
        origin = .proposal(card, proposal)
        emoji = nil
        title = proposal.line
        body = card.news.isEmpty ? card.why : String(card.formattedNews.characters)
        theme = String(localized: "Ready to add")
        agent = nil
    }

    struct Section: Identifiable, Equatable {
        let title: String
        var ideas: [QuietIdea]
        var id: String { title }
    }

    static let limit = 14

    /// What still stands: nothing taken up or turned down, each title once
    /// (its newest), under the themes the agent gave, in their order.
    static func sections(runs: [QuietDigestRun], cards: [PulseCard], brief: QuietDigestBrief?) -> [Section] {
        var seen = Set<String>()
        let written = runs.sorted { $0.date > $1.date }.flatMap(\.items)
            .filter { seen.insert(QuietDigestBrief.line($0.title)).inserted && brief?.isSettled($0.title) != true }
            .prefix(limit)
            .map(QuietIdea.init)
        var sections: [Section] = []
        for idea in cards.compactMap(QuietIdea.init) + written {
            if let index = sections.firstIndex(where: { $0.title == idea.theme }) {
                sections[index].ideas.append(idea)
            } else {
                sections.append(Section(title: idea.theme, ideas: [idea]))
            }
        }
        return sections
    }

    /// What starts it, as the person would ask.
    var startMessage: String {
        if case .digest(let item) = origin, let start = item.start { return start }
        return body.isEmpty ? title : "\(title)\n\n\(body)"
    }

    var canLearn: Bool { if case .digest = origin { true } else { false } }
}

@MainActor
final class QuietIdeasModel: ObservableObject {
    let digest = QuietDigestModel(kind: .ideas)
    @Published private(set) var cards: [PulseCard] = []
    @Published private(set) var hasLoaded = false
    @Published var actionFailed = false
    private var scope: String?

    func load(_ appState: AppState) async {
        let scope = appState.quietTeamScope
        if self.scope != scope {
            self.scope = scope
            cards = []
            hasLoaded = false
        }
        digest.follow(appState.quietDigestSource, scope: scope)
        async let written: Void = digest.load()
        async let proposed: Void = loadCards(appState, scope: scope)
        _ = await (written, proposed)
        guard scope == self.scope, !Task.isCancelled else { return }
        hasLoaded = true
        if appState.isConnected { appState.quietSawIdeas() }
    }

    private func loadCards(_ appState: AppState, scope: String) async {
        guard appState.showsPulseScreen, appState.pulseSuggests, appState.isConnected,
              let page = try? await appState.pulseClient.feed(proposals: true, looks: appState.pulseLooks),
              scope == self.scope, scope == appState.quietTeamScope else { return }
        cards = page.cards.filter(\.isProposal)
    }

    func start(_ idea: QuietIdea, in appState: AppState, showChat: () -> Void) async {
        switch idea.origin {
        case .digest(let item):
            guard await appState.quietStartChat(idea.startMessage, sends: true, with: idea.agent, showChat: showChat) else { return }
            digest.change { $0.accept(item.title) }
        case .proposal(let card, let proposal):
            await settle(card, in: appState) { try await $0.addProposal(proposal.id) }
        }
    }

    func moreLike(_ idea: QuietIdea) {
        guard case .digest(let item) = idea.origin else { return }
        digest.change { $0.like(item.title) }
    }

    func decline(_ idea: QuietIdea, in appState: AppState) async {
        switch idea.origin {
        case .digest(let item): digest.change { $0.decline(item.title) }
        case .proposal(let card, let proposal):
            await settle(card, in: appState) { try await $0.dismissProposal(proposal.id) }
        }
    }

    private func settle(_ card: PulseCard, in appState: AppState,
                        _ answer: (PulseClient) async throws -> PulseProposal) async {
        do {
            let answered = try await answer(appState.pulseClient)
            if let index = cards.firstIndex(where: { $0.id == card.id }) { cards[index].proposal = answered }
        } catch {
            actionFailed = true
        }
    }
}
