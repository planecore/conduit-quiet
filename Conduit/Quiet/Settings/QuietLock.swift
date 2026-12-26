import SwiftUI

/// Whether opening the app asks for Face ID or Touch ID: off unless turned
/// on. It is upstream's own lock on the saved password, which also hides the
/// chat in the app switcher.
struct QuietLockSection: View {
    @EnvironmentObject private var appState: AppState
    @State private var isOn = false
    @State private var isChanging = false
    private let biometrics = BiometricAuth.status

    var body: some View {
        // A session signed in without a saved password has nothing to lock.
        if appState.quietHasSavedPassword, biometrics.isAvailable || isOn {
            Section {
                Toggle(isOn: Binding(
                    get: { isOn },
                    set: { next in
                        isChanging = true
                        Task {
                            _ = await appState.quietSetLock(next)
                            isOn = appState.activeDashboardRequiresBiometricLock
                            isChanging = false
                        }
                    }
                )) {
                    let isTouch = biometrics.kind == .touchID
                    QuietSettingLabel(title: isTouch ? "Require Touch ID" : "Require Face ID", symbol: isTouch ? "touchid" : "faceid")
                }
                .disabled(isChanging)
            } footer: {
                Text("To open the app. It also hides your chats in the app switcher.")
            }
            .onAppear { isOn = appState.activeDashboardRequiresBiometricLock }
        }
    }
}

extension AppState {
    var quietHasSavedPassword: Bool {
        activeDashboardID.flatMap { KeychainHelper.loadCredentials(dashboardID: $0) } != nil
    }

    /// Turns the lock on or off once the person proves it's them.
    func quietSetLock(_ on: Bool) async -> Bool {
        guard let id = activeDashboardID, let saved = KeychainHelper.loadCredentials(dashboardID: id),
              await BiometricAuth.authenticate(
                  reason: on ? String(localized: "Lock the app") : String(localized: "Stop asking when the app opens")
              ),
              // The same sign-in still, after the wait.
              activeDashboardID == id, KeychainHelper.loadCredentials(dashboardID: id) == saved else { return false }
        let next = DashboardCredentials(
            baseURL: saved.baseURL, username: saved.username, password: saved.password, requiresFaceID: on
        )
        guard KeychainHelper.saveCredentials(next, dashboardID: id) else { return false }
        // Unlocked just now, so nothing asks again until the next launch.
        faceIDUnlockedDashboards[id] = nil
        faceIDRelockedDashboards.remove(id)
        faceIDUnlockedThisLaunch = true
        return true
    }
}
