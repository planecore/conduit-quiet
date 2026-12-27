import Foundation

/// Reads the newest page of the side chats at the top of the sidebar before
/// one is opened, so a chat that was never opened on this device shows at
/// once rather than after a blank second. It goes where Conduit keeps its own
/// copies, as its read of a bot's work does (AppState+WorkstreamReadAhead).
@MainActor
final class QuietReadAhead {
    static let shared = QuietReadAhead()

    /// Conduit keeps 16 copies in memory.
    nonisolated static let count = 12

    /// What starts another look: other chats, or a connection.
    struct Key: Equatable {
        let chats: [String]
        let isReady: Bool

        init(_ content: QuietSidebarContent, isReady: Bool) {
            chats = content.sideChats.prefix(QuietReadAhead.count).map(\.id)
            self.isReady = isReady
        }
    }

    /// A chat's last activity when it was read.
    private var reads: [String: TimeInterval] = [:]
    private var removals: Int?

    func read(_ chats: [QuietSidebarContent.SideChat], in appState: AppState) async {
        // Hermes' own route can answer with a whole chat; the plugin's gives a page.
        guard let dashboard = appState.activeDashboardID, appState.isConnected,
              appState.notifierPlugin.reports(HistoryPage.capability) else { return }
        let profile = appState.activeProfile
        let bridge = appState.dashboardTicketBridge
        let cache = appState.offlineChatCache
        if removals != cache.removals {
            removals = cache.removals
            reads.removeAll()
        }
        for chat in chats.prefix(Self.count) where !chat.isOpen {
            guard let session = appState.quietListedSession(chat.id), session.combinedDashboardID == nil else { continue }
            let id = session.storedSessionId ?? session.id
            let key = "\(dashboard.uuidString)|\(profile)|\(id)"
            let activity = session.lastActivityAt ?? 0
            guard reads[key] != activity else { continue }
            await appState.waitForChatOnScreenToSettle()
            let conditions = appState.deviceConditions()
            func isCurrent() -> Bool {
                !Task.isCancelled && appState.isConnected && appState.activeDashboardID == dashboard
                    && appState.activeProfile == profile && appState.dashboardTicketBridge === bridge
                    && cache.removals == removals
            }
            guard isCurrent(), appState.isSceneActive, !conditions.lowDataMode, !conditions.lowPowerMode else { return }
            let kept = await withCheckedContinuation { (answer: CheckedContinuation<Date?, Never>) in
                cache.readTranscript(id, dashboardID: dashboard, profile: profile) { answer.resume(returning: $0?.savedAt) }
            }
            guard isCurrent() else { return }
            if let kept, Self.isCurrent(copySavedAt: kept, lastActivity: activity) {
                reads[key] = activity
                continue
            }
            let asked = Date()
            let outcome = await appState.persistedTranscriptOutcome(sessionId: id, profile: profile, using: bridge, readsAhead: true)
            guard isCurrent() else { return }
            guard case .hydrated(let page) = outcome,
                  appState.transcriptMatchesSession(page, requestedSessionId: id, resumedSessionId: id) else { continue }
            // A failed read must remain eligible when the list changes
            // or the connection returns, even if the chat hasn't changed.
            reads[key] = activity
            cache.record(
                dashboardID: dashboard, profile: profile, sessionID: id, identities: Set(session.nestingIDs),
                title: session.title, messages: page.messages, sessions: appState.activeProfileSessions,
                listsEveryChat: appState.savedChatListForActiveScope == nil, becomesLastOpened: false,
                keepingCopySavedSince: asked, keepingLongerCopy: true
            )
        }
    }

    /// The copy's date is this device's and the activity's the server's, whose
    /// clock can trail.
    static func isCurrent(copySavedAt: Date, lastActivity: TimeInterval) -> Bool {
        copySavedAt.timeIntervalSince1970 >= lastActivity + WorkstreamReadAhead.clockSlack
    }
}
