import Combine
import UIKit

/// Keeps the widgets current while Quiet is open, and reads again each time
/// the app comes back, without the person opening the pages. AppState
/// publishes many times a second while a reply streams: it is looked at
/// every few seconds.
@MainActor
final class QuietWidgetFeeding {
    private weak var appState: AppState?
    private var watches: Set<AnyCancellable> = []
    private var feedWork: Task<Void, Never>?
    private var spacesWork: Task<Void, Never>?
    private var visit: Task<Void, Never>?
    private var pageKey: String?
    private var faces: [String: String] = [:]
    private let publisher = QuietWidgetPublisher.shared

    func follow(_ appState: AppState, feed: QuietFeedModel, spaces: QuietSpaces) {
        guard self.appState !== appState else { return }
        self.appState = appState
        appState.objectWillChange.map { _ in () }
            .merge(with: appState.botWork.objectWillChange.map { _ in () })
            .throttle(for: .seconds(3), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.read(feed) }
            .store(in: &watches)
        Publishers.Merge3(feed.digest.$runs.map { _ in () }, feed.$cards.map { _ in () }, feed.$reports.map { _ in () })
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.showFeed(feed) }
            .store(in: &watches)
        spaces.$pinned.map { _ in () }.merge(with: QuietAppCovers.shared.$revisions.map { _ in () })
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.show(spaces) }
            .store(in: &watches)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.load(feed) }
            .store(in: &watches)
        read(feed)
    }

    private func read(_ feed: QuietFeedModel) {
        guard let appState, let dashboard = appState.activeDashboardID?.uuidString else { return }
        let scope = appState.quietTeamScope
        publisher.show(agent: .init(name: appState.quietAgentName, profile: appState.activeProfile, dashboardID: dashboard), scope: scope)
        showFaces(appState, dashboard: dashboard)
        if appState.quietPageKey != pageKey, appState.isConnected {
            pageKey = appState.quietPageKey
            load(feed)
        }
        let goals = appState.quietGoals
        // None can also mean they weren't read yet.
        if !goals.isEmpty { publisher.show(goals: goals, scope: scope) }
    }

    private func showFaces(_ appState: AppState, dashboard: String) {
        let bots = appState.shownBotRoster.filter { $0.faceLook != nil }
        let next = Dictionary(bots.map { ("\(dashboard)|\($0.name)", "\($0.starterFace ?? 0)|\($0.shownColor ?? "")") }) { first, _ in first }
        guard next != faces else { return }
        faces = next
        publisher.show(
            faces: Dictionary(bots.compactMap { bot in
                bot.faceLook.flatMap { StarterFaces.image($0, color: bot.shownColor) }.map { (bot.name, $0) }
            }) { first, _ in first },
            dashboardID: dashboard
        )
    }

    private func load(_ feed: QuietFeedModel) {
        visit?.cancel()
        visit = Task { [weak appState] in
            // The chat comes first.
            guard (try? await Task.sleep(for: .seconds(4))) != nil, let appState, appState.isConnected else { return }
            await feed.loadWritten(appState)
            guard !Task.isCancelled else { return }
            await appState.quietLoadGoals()
            guard !Task.isCancelled, appState.isConnected, !appState.quietJobsFailed else { return }
            publisher.show(goals: appState.quietGoals, scope: appState.quietTeamScope)
        }
    }

    private func showFeed(_ feed: QuietFeedModel) {
        guard let appState, appState.activeDashboardID != nil else { return }
        let items = Array(feed.items().prefix(QuietWidgetData.feedLimit))
        // The one still gathering is for the list before this one, empty or not.
        feedWork?.cancel()
        guard !items.isEmpty else { return }
        let scope = appState.quietTeamScope
        feedWork = Task { await publisher.show(feed: items, scope: scope) }
    }

    private func show(_ spaces: QuietSpaces) {
        guard let appState, appState.activeDashboardID != nil else { return }
        let scope = appState.quietTeamScope
        spacesWork?.cancel()
        spacesWork = Task { await publisher.show(spaces: spaces.pinned, scope: scope) }
    }
}
