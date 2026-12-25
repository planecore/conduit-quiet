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
        /// Starts its activity as if it had been there from the beginning.
        let start: (Date, State) -> Void
    }

    private var turns: [Turn] = []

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
        guard let next = LiveTurnProgress.applying(event, to: turns[index].state) else { return }
        if next.turnPhase.isFinished { turns.remove(at: index) } else { turns[index].state = next }
    }

    /// Hermes' own list of what runs: a turn missing from it has ended.
    func reconcile(liveSessionIDs: Set<String>, profile: String, dashboardID: String?) {
        turns.removeAll {
            $0.profile == profile && $0.dashboardID == dashboardID && $0.sessionIDs.isDisjoint(with: liveSessionIDs)
                && Date().timeIntervalSince($0.startedAt) > LiveTurnActivities.registryGrace
        }
    }

    /// The person is leaving the app. Turns not worth a place stay held, in
    /// case they come back and leave again.
    func leaving() {
        let shown = turns.filter { Self.isWorthShowing($0.state, age: Date().timeIntervalSince($0.startedAt)) }
        turns.removeAll { turn in shown.contains { $0.sessionIDs == turn.sessionIDs } }
        for turn in shown { turn.start(turn.startedAt, turn.state) }
    }

    func clear() { turns = [] }
}
