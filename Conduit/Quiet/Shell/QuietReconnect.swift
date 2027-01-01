import UIKit

/// How long to wait before asking after Hermes again. Kept for as long as
/// Hermes stays out of reach, whoever asks: the wait started over at five
/// seconds each time the asking did, and a proxy that answers for a Hermes
/// that is down had the app connect and fail every five seconds for as long
/// as it was open.
struct QuietReconnectPace: Equatable {
    static let first: TimeInterval = 5
    /// Looking at the address is one small request.
    static let slowestLook: TimeInterval = 30
    /// Connecting is the whole sign-in again.
    static let slowestTry: TimeInterval = 300

    private(set) var pause = first

    /// Nothing answered at the address.
    mutating func foundNothing() {
        if pause < Self.slowestLook { pause = min(pause * 1.5, Self.slowestLook) }
    }

    /// Something answered there, and Hermes still couldn't be reached through it.
    mutating func tryFailed() {
        pause = min(max(pause, Self.slowestLook) * 2, Self.slowestTry)
    }

    mutating func connected() { pause = Self.first }

    /// An answer from Hermes, or from what stands in front of it while it
    /// is up: a page, a redirect, a refusal. A gateway's "nothing behind
    /// me" (502, 503, 504, Cloudflare's 52x and 530) is not one.
    static func isAnswer(status: Int) -> Bool { (100..<500).contains(status) }
}

@MainActor
final class QuietReconnect {
    static let shared = QuietReconnect()

    var pace = QuietReconnectPace()
    /// Quiet is connecting by itself, behind the words that say Hermes
    /// can't be reached: they change once it has, not for each try.
    fileprivate(set) var isTrying = false
}

/// A launch that can't reach Hermes shows the saved copy, and upstream then
/// waits for a tap on Retry or for the app to come forward again. Left
/// open, the app stayed read-only for as long as it was on screen, though
/// Hermes had been back for a minute. Quiet asks the host's address now and
/// then, and retries once something answers there.
extension AppState {
    /// The saved copy is up and nothing but Quiet's own try is connecting.
    var quietWaitsForHermes: Bool {
        offlineChatPresentation != nil && connection == nil && !showLogin && (!isConnecting || QuietReconnect.shared.isTrying)
    }

    /// Hermes can't be reached, and nothing is on its way to reach it: the
    /// words for it say so, not that something is synchronizing.
    var quietCantReachHermes: Bool {
        quietWaitsForHermes || (offlineChatPresentation != nil && !isConnected && !showsRecoveringConnection)
    }

    /// Connecting, as far as the person is told: not Quiet's own tries.
    var quietIsSeenConnecting: Bool { isConnecting && !QuietReconnect.shared.isTrying }

    /// Whether this Hermes has a sign-in kept on the device: unreachable, it
    /// needs a way back to it, not another sign-in.
    var quietHasSavedSignIn: Bool { quietSavedAddress != nil }

    /// Nothing is wrong but the way to Hermes: Retry is what helps. Refused
    /// by what stands in front of it, or answered by something that isn't
    /// Hermes, the person may have to sign in again or give another address.
    var quietIsOnlyOutOfReach: Bool { Self.quietIsOnlyOutOfReach(lastConnectionFailure) }

    nonisolated static func quietIsOnlyOutOfReach(_ failure: ConnectionFailure?) -> Bool {
        switch failure {
        case .hostNotFound, .unreachable, .connectionRefused, .timedOut, .offline, .localNetworkDenied: true
        default: false
        }
    }

    private var quietSavedAddress: URL? {
        let registry = savedDashboardRegistry
        return registry.dashboards.first { $0.id == registry.activeDashboardID }.flatMap { URL(string: $0.normalizedURL) }
    }

    func quietRetryWhenReachable() async {
        let reconnect = QuietReconnect.shared
        while !Task.isCancelled, quietWaitsForHermes {
            guard (try? await Task.sleep(for: .seconds(reconnect.pace.pause))) != nil else { return }
            guard quietWaitsForHermes, !isConnecting, networkPathUsable, UIApplication.shared.applicationState == .active,
                  let address = quietSavedAddress else { continue }
            guard await Self.quietAnswers(at: address) else {
                reconnect.pace.foundNothing()
                continue
            }
            guard !Task.isCancelled, quietWaitsForHermes, !isConnecting else { continue }
            reconnect.isTrying = true
            retryFromOfflineChat()
            await quietTryEnds()
            reconnect.isTrying = false
            // Connected, it is no longer this one's to wait for.
            if Task.isCancelled || isConnected || connection != nil { return }
            reconnect.pace.tryFailed()
            // The words go back to what they said, in case the try changed them.
            objectWillChange.send()
        }
    }

    /// Until the try that was just started is over, one way or the other.
    private func quietTryEnds() async {
        for _ in 0..<300 where isConnecting && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Something that may be Hermes answered at the address.
    nonisolated static func quietAnswers(at address: URL) async -> Bool {
        #if DEBUG
        // Stands in for a proxy that answers while Hermes is down.
        if ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_PROXY_ANSWERS") { return true }
        #endif
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 4)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let status = ((try? await session.data(for: request))?.1 as? HTTPURLResponse)?.statusCode else { return false }
        return QuietReconnectPace.isAnswer(status: status)
    }
}
