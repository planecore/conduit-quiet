import Combine
import SwiftUI

/// Upstream leaves preference sync off until someone turns it on. Quiet turns
/// it on by itself, once per dashboard and only where another device already
/// shares its settings, and takes the host's side, so nothing here goes over
/// them. While it's on, Quiet's own settings go along.
struct QuietPreferenceSync: ViewModifier {
    /// A bot has a dot here that another device may have read away.
    var botsHaveNews = false

    @EnvironmentObject private var appState: AppState

    /// The dashboards where the switch was set, by Quiet or by the person.
    private static let settledKey = "quiet.preferenceSync.settled"
    /// An answer from upstream's reads (`BotsReadSync`) this fresh is enough.
    private static let readsAge: TimeInterval = 30
    private static let changes = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
        .debounce(for: .seconds(2), scheduler: DispatchQueue.main)

    static func settle(_ dashboard: UUID) {
        var settled = Set(UserDefaults.standard.stringArray(forKey: settledKey) ?? [])
        guard settled.insert(dashboard.uuidString).inserted else { return }
        UserDefaults.standard.set(settled.sorted(), forKey: settledKey)
    }

    func body(content: Content) -> some View {
        content
            .task(id: dashboard) {
                guard let dashboard else { return }
                if !appState.syncedPreferences.isEnabled {
                    let settled = UserDefaults.standard.stringArray(forKey: Self.settledKey) ?? []
                    guard !settled.contains(dashboard.uuidString), await appState.quietHostSharesSettings() == true,
                          !Task.isCancelled else { return }
                    await appState.setSyncedPreferencesEnabled(true, start: .useHost)
                }
                Self.settle(dashboard)
                await appState.quietSyncSettings()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task {
                    await appState.quietSyncSettings()
                    // Upstream's own telling of reads, where the plugin has
                    // it: it asks only while Bots Home shows.
                    await appState.syncBotsReadEverywhere(maxAge: Self.readsAge)
                }
            }
            // How far each bot was read waits for the bots.
            .onChange(of: appState.shownBotRoster.isEmpty) { _, isEmpty in
                if !isEmpty { Task { await appState.quietSyncSettings() } }
            }
            .onReceive(Self.changes) { _ in Task { await appState.quietSyncSettings(onlyIfChanged: true) } }
            // How far a chat was read is told by its newest message's time,
            // so hearing of a newer one is something to tell.
            .onChange(of: appState.quietBotActivity) { _, _ in
                Task { await appState.quietSyncSettings(onlyIfChanged: true) }
            }
            // Nothing says when another device read a chat: while a bot has
            // a dot, this one asks.
            .task(id: botsHaveNews && dashboard != nil) {
                guard botsHaveNews, dashboard != nil else { return }
                while (try? await Task.sleep(for: QuietBotReads.asksEvery)) != nil {
                    guard appState.isSceneActive else { continue }
                    await appState.quietSyncSettings()
                    await appState.syncBotsReadEverywhere(maxAge: Self.readsAge)
                }
            }
    }

    /// The dashboard to ask, once it is connected and known to keep them.
    private var dashboard: UUID? {
        appState.isConnected && appState.supportsSyncedPreferences ? appState.activeDashboardID : nil
    }
}
