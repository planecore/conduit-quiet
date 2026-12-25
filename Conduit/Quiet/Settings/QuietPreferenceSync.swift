import SwiftUI

/// Upstream leaves preference sync off until someone turns it on. Quiet turns
/// it on by itself, once per dashboard and only where the host already keeps
/// preferences, and takes the host's side, so nothing here goes over them.
struct QuietPreferenceSync: ViewModifier {
    @EnvironmentObject private var appState: AppState

    static let askedKey = "quiet.preferenceSync.asked"

    func body(content: Content) -> some View {
        content.task(id: scope) {
            guard let scope, !appState.syncedPreferences.isEnabled else { return }
            var asked = Set(UserDefaults.standard.stringArray(forKey: Self.askedKey) ?? [])
            guard !asked.contains(scope), let hostHasValues = await appState.hostHasSyncedPreferences(),
                  !Task.isCancelled else { return }
            asked.insert(scope)
            UserDefaults.standard.set(asked.sorted(), forKey: Self.askedKey)
            if hostHasValues { await appState.setSyncedPreferencesEnabled(true, start: .useHost) }
        }
    }

    /// The dashboard to ask, once it is connected and known to keep them.
    private var scope: String? {
        appState.isConnected && appState.supportsSyncedPreferences ? appState.syncedPreferencesScope : nil
    }
}
