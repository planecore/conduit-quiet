import Foundation

/// A goal someone gave a chat (`/goal`), as Hermes last told it.
struct QuietChatGoal: Codable, Equatable {
    let chat: String
    let title: String
    /// Hermes' word: active, paused or done.
    let status: String
    let turnsUsed: Int
    let maxTurns: Int
    let steps: [String]
    let reason: String?

    var isDone: Bool { status == "done" }
    var isPaused: Bool { status == "paused" }

    init(chat: String, goal: SessionControlSnapshot.Goal) {
        self.chat = chat
        title = goal.title
        status = goal.status
        turnsUsed = goal.turnsUsed
        maxTurns = goal.maxTurns
        steps = goal.subgoals
        reason = goal.isPaused ? goal.pausedReason : goal.lastReason
    }
}

/// The chats' goals, by agent. Hermes tells a chat's goal only while the chat
/// is awake there and has no list of them, so the last word on each is kept.
@MainActor
final class QuietChatGoals {
    static let shared = QuietChatGoals()
    static let limit = 40
    /// How many awake chats are asked at once.
    static let askLimit = 12

    private static let key = "quiet.goals.chats"
    private let defaults: UserDefaults
    private var kept: [String: [QuietChatGoal]]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        kept = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: [QuietChatGoal]].self, from: $0) } ?? [:]
    }

    /// The newest first.
    func goals(in scope: String) -> [QuietChatGoal] { kept[scope] ?? [] }

    /// True when this changed something. No goal takes the chat's away.
    @discardableResult
    func note(_ goal: SessionControlSnapshot.Goal?, chat: String, scope: String) -> Bool {
        var goals = kept[scope] ?? []
        let index = goals.firstIndex { $0.chat == chat }
        switch (goal.map { QuietChatGoal(chat: chat, goal: $0) }, index) {
        case (let next?, let index?):
            guard goals[index] != next else { return false }
            goals[index] = next
        case (let next?, nil): goals.insert(next, at: 0)
        case (nil, let index?): goals.remove(at: index)
        case (nil, nil): return false
        }
        kept[scope] = goals.isEmpty ? nil : Array(goals.prefix(Self.limit))
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: Self.key) }
        return true
    }
}

extension AppState {
    /// Hermes' word on any chat's goal, the open one's or another's.
    func quietNote(_ snapshot: SessionControlSnapshot, for sessionID: String) {
        guard let chat = [sessions, cronSessions].joined()
            .first(where: { $0.id == sessionID || $0.alternateIds.contains(sessionID) })?.id else { return }
        if QuietChatGoals.shared.note(snapshot.goal, chat: chat, scope: quietScope) { objectWillChange.send() }
    }

    /// Asks the chats that are awake. Hermes answers for no other.
    func quietLoadChatGoals() async {
        guard isConnected, let client else { return }
        let (scope, profile) = (quietScope, activeProfile)
        guard let rows = try? await client.activeSessions(inProfile: profile) else { return }
        // Without a scope of its own the list has every agent's chats.
        let own = Set([sessions, cronSessions].joined().flatMap { [$0.id] + $0.alternateIds })
        let asked = rows.filter { !$0.storedSessionId.isEmpty && ($0.isProfileScoped || own.contains($0.storedSessionId)) }
            .sorted { ($0.lastActive ?? 0) > ($1.lastActive ?? 0) }
            .prefix(QuietChatGoals.askLimit)
        var changed = false
        for row in asked {
            guard let snapshot = try? await client.sessionControl(sessionId: row.runtimeSessionId, profile: profile) else { continue }
            guard client === self.client, scope == quietScope else { return }
            if QuietChatGoals.shared.note(snapshot.goal, chat: row.storedSessionId, scope: scope) { changed = true }
        }
        if changed { objectWillChange.send() }
    }

    /// Takes a chat's goal off the list. The chat keeps it.
    func quietForget(_ goal: QuietChatGoal) {
        if QuietChatGoals.shared.note(nil, chat: goal.chat, scope: quietScope) { objectWillChange.send() }
    }
}
