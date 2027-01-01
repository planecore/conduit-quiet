import UIKit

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
        /// When its card came back from the Lock Screen.
        var takenBackAt: Date?
        /// Starts its activity as if it had been there from the beginning.
        let start: (Date, State) -> Void
    }

    private var turns: [Turn] = []
    /// Whether the chat on screen is one of these and has nothing running: a
    /// reply that ended while the app was away sent no event to say so.
    var hasEnded: (Set<String>) -> Bool = { _ in false }

    /// A return shorter than this can be over before Hermes has said which
    /// turns still run: a look at the app, Control Center, an alert. The
    /// card that was up goes up again, and Hermes is asked with it up.
    nonisolated static let shortReturn: TimeInterval = 30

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
    ///
    /// True when one went up again that Hermes hasn't spoken of since it came
    /// back: it may have ended, and has to be asked about now.
    @discardableResult
    func leaving(now: Date = Date()) -> Bool {
        turns.removeAll { hasEnded($0.sessionIDs) }
        func wasJustBack(_ turn: Turn) -> Bool {
            !turn.isConfirmed && turn.takenBackAt.map { now.timeIntervalSince($0) < Self.shortReturn } == true
        }
        let shown = turns.filter {
            ($0.isConfirmed || wasJustBack($0)) && Self.isWorthShowing($0.state, age: now.timeIntervalSince($0.startedAt))
        }
        turns.removeAll { turn in shown.contains { $0.sessionIDs == turn.sessionIDs } }
        for turn in shown { turn.start(turn.startedAt, turn.state) }
        return shown.contains { !$0.isConfirmed }
    }

    /// The person is back: the card leaves the Lock Screen, and the turn is
    /// held again in case they go before it ends.
    func takeBack(_ sessionIDs: Set<String>, profile: String?, dashboardID: String?, startedAt: Date, state: State,
                  now: Date = Date(), start: @escaping (Date, State) -> Void) {
        guard !state.turnPhase.isFinished else { return }
        turns.removeAll { !$0.sessionIDs.isDisjoint(with: sessionIDs) }
        turns.append(Turn(sessionIDs: sessionIDs, profile: profile, dashboardID: dashboardID, startedAt: startedAt,
                          state: state, isConfirmed: false, takenBackAt: now, start: start))
    }

    /// The agents whose turns still have to be asked about.
    var unconfirmedProfiles: Set<String> { Set(turns.filter { !$0.isConfirmed }.compactMap(\.profile)) }

    func clear() { turns = [] }

    /// Asks `answer` until it says yes or no; no once it was asked `atMost` times.
    static func waits(every pause: Duration, atMost: Int, until answer: () -> Bool?) async -> Bool {
        for _ in 0..<atMost {
            if let answer = answer() { return answer }
            guard (try? await Task.sleep(for: pause)) != nil else { return false }
        }
        return answer() ?? false
    }
}

extension AppState {
    /// A card went up again that Hermes hadn't spoken of: asked now, twice
    /// for one missing from its list, so one whose turn had ended goes.
    func quietCheckCards() async {
        let endBackground = BackgroundTaskHold.begin("conduit.liveActivity.quietCheck")
        let isReached = await QuietLongTurns.waits(every: .milliseconds(500), atMost: 20) { self.isConnected ? true : nil }
        if isReached {
            await quietAskAboutCards()
            return endBackground()
        }
        // No connection as the app was left: once more when there is one.
        // The time iOS gives is over by then, so this goes on only while
        // the app runs; back on screen, `quietSettleTurns` asks instead.
        endBackground()
        guard await QuietLongTurns.waits(every: .seconds(2), atMost: 300, until: {
            UIApplication.shared.applicationState == .active ? false : self.isConnected ? true : nil
        }) else { return }
        let endSecond = BackgroundTaskHold.begin("conduit.liveActivity.quietCheck")
        await quietAskAboutCards()
        endSecond()
    }

    private func quietAskAboutCards() async {
        for _ in 0..<3 {
            guard isConnected, let client, let activities = LiveTurnActivities.shared else { return }
            var asksAgain = false
            for profile in activities.quietProfiles {
                guard let rows = try? await client.activeSessions(inProfile: profile), client === self.client else { continue }
                if activities.reconcile(liveSessionIDs: Self.liveTurnSessionIDs(rows), profile: profile,
                                        dashboardID: activeDashboardID?.uuidString) { asksAgain = true }
            }
            guard asksAgain else { return }
            try? await Task.sleep(for: .seconds(LiveTurnActivities.registryAbsenceSpan + 1))
            _ = await QuietLongTurns.waits(every: .milliseconds(500), atMost: 20) { self.isConnected ? true : nil }
        }
    }

    /// Asks Hermes which of the turns that were on the Lock Screen still
    /// run, whichever agent they are of.
    func quietSettleTurns() async {
        // As long as the app stays in front: a launch without a connection
        // that got one later left a turn that had ended held.
        guard await QuietLongTurns.waits(every: .milliseconds(500), atMost: 600, until: {
            self.isConnected ? true : UIApplication.shared.applicationState == .background ? false : nil
        }), let client else { return }
        let dashboard = activeDashboardID?.uuidString
        for profile in QuietLongTurns.shared.unconfirmedProfiles {
            guard let rows = try? await client.activeSessions(inProfile: profile), client === self.client else { continue }
            _ = QuietLongTurns.shared.reconcile(
                liveSessionIDs: Self.liveTurnSessionIDs(rows), profile: profile, dashboardID: dashboard
            )
        }
    }
}
