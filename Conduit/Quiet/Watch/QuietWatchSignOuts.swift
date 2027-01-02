import Foundation

/// The sign-outs the Watch hears of. Signing out keeps the dashboard and its
/// id, which is all the Watch was told: it went on keeping the chats of the
/// account signed out of.
///
/// The sign-in screen alone doesn't say it. It is up at every launch until
/// the kept sign-in is used, and again when Hermes refuses that.
@MainActor
enum QuietWatchSignOuts {
    private static func countKey(_ dashboard: UUID) -> String { "quiet.watch.signOuts.\(dashboard.uuidString)" }
    private static func outKey(_ dashboard: UUID) -> String { "quiet.watch.signedOut.\(dashboard.uuidString)" }

    static func signedOut(of dashboard: UUID, in appState: AppState) {
        let defaults = appState.defaults
        defaults.set(defaults.integer(forKey: countKey(dashboard)) + 1, forKey: countKey(dashboard))
        defaults.set(true, forKey: outKey(dashboard))
        QuietWatchChats.shared.forget()
        appState.shareWatchCallVoices()
    }

    /// Nil before the first: the chats an earlier version kept stay known.
    static func count(of dashboard: UUID, in defaults: UserDefaults) -> Int? {
        defaults.object(forKey: countKey(dashboard)) as? Int
    }

    /// Whether the person signed out of the dashboard in use, and hasn't
    /// signed in again. Asked each time the Watch is told anything.
    static func isSignedOut(_ appState: AppState) -> Bool {
        guard let dashboard = appState.activeDashboardID else { return false }
        if !appState.showLogin { appState.defaults.removeObject(forKey: outKey(dashboard)) }
        return appState.defaults.bool(forKey: outKey(dashboard))
    }
}
