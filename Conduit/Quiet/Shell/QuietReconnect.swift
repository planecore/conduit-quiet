import UIKit

/// A launch that can't reach Hermes shows the saved copy, and upstream then
/// waits for a tap on Retry or for the app to come forward again. Left
/// open, the app stayed read-only for as long as it was on screen, though
/// Hermes had been back for a minute. Quiet asks the host's address now and
/// then, and retries once something answers there.
extension AppState {
    /// The saved copy is up and nothing is trying to connect.
    var quietWaitsForHermes: Bool {
        offlineChatPresentation != nil && connection == nil && !isConnecting && !showLogin
    }

    /// Hermes can't be reached, and nothing is on its way to reach it: the
    /// words for it say so, not that something is synchronizing.
    var quietCantReachHermes: Bool {
        quietWaitsForHermes || (offlineChatPresentation != nil && !isConnected && !showsRecoveringConnection)
    }

    /// Whether this Hermes has a sign-in kept on the device: unreachable, it
    /// needs a way back to it, not another sign-in.
    var quietHasSavedSignIn: Bool { quietSavedAddress != nil }

    private var quietSavedAddress: URL? {
        let registry = savedDashboardRegistry
        return registry.dashboards.first { $0.id == registry.activeDashboardID }.flatMap { URL(string: $0.normalizedURL) }
    }

    func quietRetryWhenReachable() async {
        var pause = 5.0
        while !Task.isCancelled, quietWaitsForHermes {
            guard (try? await Task.sleep(for: .seconds(pause))) != nil else { return }
            pause = min(pause * 1.5, 30)
            guard quietWaitsForHermes, networkPathUsable, UIApplication.shared.applicationState == .active,
                  let address = quietSavedAddress else { continue }
            if await Self.quietAnswers(at: address), quietWaitsForHermes {
                retryFromOfflineChat()
                return
            }
        }
    }

    /// Anything at all came back from the address: a page, a refusal, a redirect.
    nonisolated static func quietAnswers(at address: URL) async -> Bool {
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 4)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        return (try? await session.data(for: request)) != nil
    }
}
