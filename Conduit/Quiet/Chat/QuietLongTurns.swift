import Foundation

/// Keeps the Lock Screen for work worth following. A turn is held here
/// instead of getting a Live Activity as it is sent; it gets one when the
/// person leaves the app while it is still going and it has shown itself to
/// be long, or it is waiting for them. A quick answer never does.
///
/// Leaving is also the last moment: iOS lets an app start one only while it
/// is on screen, and none shows over the app itself.
@MainActor
final class QuietLongTurns {
    static let shared = QuietLongTurns()

    typealias State = HermesTurnAttributes.ContentState

    private struct Turn {
        let sessionIDs: Set<String>
        let profile: String?
        let dashboardID: String?
        let startedAt: Date
        var state: State
        /// Known to be going on. One whose card came back from the Lock Screen
        /// may have ended meanwhile, until Hermes says otherwise.
        var isConfirmed = true
        /// Starts its activity as if it had been there from the beginning.
        let start: (Date, State) -> Void
    }

    private var turns: [Turn] = []
    /// Whether the chat on screen is one of these and has nothing running: a
    /// reply that ended while the app was away sent no event to say so.
    var hasEnded: (Set<String>) -> Bool = { _ in false }

    nonisolated static func isWorthShowing(_ state: State, age: TimeInterval) -> Bool {
        guard !state.turnPhase.isFinished else { return false }
        return state.turnPhase.waitsOnUser || state.tools >= 3 || age >= 20
    }

    func hold(_ sessionIDs: Set<String>, profile: String?, dashboardID: String?, events: [StreamEvent], start: @escaping (Date, State) -> Void) {
        turns.removeAll { !$0.sessionIDs.isDisjoint(with: sessionIDs) }
        turns.append(Turn(sessionIDs: sessionIDs, profile: profile, dashboardID: dashboardID, startedAt: Date(),
                          state: State(phase: .thinking), start: start))
        if let id = sessionIDs.first { events.forEach { observe($0, sessionID: id) } }
    }

    func observe(_ event: StreamEvent, sessionID: String) {
        guard let index = turns.firstIndex(where: { $0.sessionIDs.contains(sessionID) }) else { return }
        // An idle snapshot read just as the prompt went out can predate it.
        if LiveTurnActivities.isIdleSignal(event),
           Date().timeIntervalSince(turns[index].startedAt) < LiveTurnActivities.idleSignalGrace { return }
        turns[index].isConfirmed = true
        guard let next = LiveTurnProgress.applying(event, to: turns[index].state) else { return }
        if next.turnPhase.isFinished { turns.remove(at: index) } else { turns[index].state = next }
    }

    /// Hermes' own list of what runs: a turn missing from it has ended.
    /// True when one is missing that is too new to tell, so the list has to
    /// be read again.
    func reconcile(liveSessionIDs: Set<String>, profile: String, dashboardID: String?) -> Bool {
        func isMissing(_ turn: Turn) -> Bool {
            turn.profile == profile && turn.dashboardID == dashboardID && turn.sessionIDs.isDisjoint(with: liveSessionIDs)
        }
        for index in turns.indices where turns[index].profile == profile && turns[index].dashboardID == dashboardID
            && !turns[index].sessionIDs.isDisjoint(with: liveSessionIDs) { turns[index].isConfirmed = true }
        turns.removeAll { isMissing($0) && Date().timeIntervalSince($0.startedAt) > LiveTurnActivities.registryGrace }
        return turns.contains(where: isMissing)
    }

    /// The person is leaving the app. Turns not worth a place stay held, in
    /// case they come back and leave again.
    func leaving() {
        turns.removeAll { hasEnded($0.sessionIDs) }
        let shown = turns.filter { $0.isConfirmed && Self.isWorthShowing($0.state, age: Date().timeIntervalSince($0.startedAt)) }
        turns.removeAll { turn in shown.contains { $0.sessionIDs == turn.sessionIDs } }
        for turn in shown { turn.start(turn.startedAt, turn.state) }
    }

    /// The person is back: the card leaves the Lock Screen, and the turn is
    /// held again in case they go before it ends.
    func takeBack(_ sessionIDs: Set<String>, profile: String?, dashboardID: String?, startedAt: Date, state: State,
                  start: @escaping (Date, State) -> Void) {
        guard !state.turnPhase.isFinished else { return }
        turns.removeAll { !$0.sessionIDs.isDisjoint(with: sessionIDs) }
        turns.append(Turn(sessionIDs: sessionIDs, profile: profile, dashboardID: dashboardID, startedAt: startedAt,
                          state: state, isConfirmed: false, start: start))
    }

    /// The agents whose turns still have to be asked about.
    var unconfirmedProfiles: Set<String> { Set(turns.filter { !$0.isConfirmed }.compactMap(\.profile)) }

    func clear() { turns = [] }
}

extension AppState {
    /// Asks Hermes which of the turns that were on the Lock Screen still
    /// run, whichever agent they are of.
    func quietSettleTurns() async {
        for _ in 0..<20 where !isConnected { try? await Task.sleep(for: .milliseconds(500)) }
        guard isConnected, let client else { return }
        let dashboard = activeDashboardID?.uuidString
        for profile in QuietLongTurns.shared.unconfirmedProfiles {
            guard let rows = try? await client.activeSessions(inProfile: profile), client === self.client else { continue }
            _ = QuietLongTurns.shared.reconcile(
                liveSessionIDs: Self.liveTurnSessionIDs(rows), profile: profile, dashboardID: dashboard
            )
        }
    }
}
