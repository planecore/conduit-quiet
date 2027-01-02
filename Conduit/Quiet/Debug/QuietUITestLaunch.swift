#if DEBUG
import Foundation

/// How the sample app is launched: `-QUIET_UI_TEST_LAUNCH side` (upstream
/// brings a side chat back, and Hermes takes three seconds), or with Hermes
/// out of reach for fifteen: `saved` and `unsaved` (the main chat's copy is
/// here, or isn't) and `nobots` (the bots were never saved either).
@MainActor
enum QuietUITestLaunch {
    private static let how = QuietUITestFixture.isEnabled ? UserDefaults.standard.string(forKey: "QUIET_UI_TEST_LAUNCH") : nil
    private static var isAway = how != nil

    static func slow(_ operations: inout ChatResumeLifecycleOperations) {
        guard how != nil else { return }
        let connect = operations.connectClient, bots = operations.botRoster
        operations.connectClient = { client in
            if isAway { throw HermesError.connectionClosed }
            try await connect?(client)
        }
        operations.botRoster = { client in
            if isAway { throw HermesError.connectionClosed }
            guard let bots else { throw CancellationError() }
            return try await bots(client)
        }
    }

    /// The app as that launch finds it.
    static func begin(_ app: AppState, mainChat: String, rows: [ChatMessage], roster: AnyCodable) {
        guard let how, let bot = BotRosterDecoder.decode(roster)?.bots.first(where: \.isDefault) else { return }
        let side = QuietUITestFixture.longChat, dashboard = QuietUITestFixture.dashboardID
        func copy(_ id: String, _ title: String, _ rows: [ChatMessage]) -> OfflineCachedTranscript {
            OfflineCachedTranscript(sessionID: id, title: title, savedAt: Date().addingTimeInterval(-3_600), messages: rows.compactMap(OfflineCachedMessage.init))
        }
        // What an earlier run of the sample app left on the disk.
        app.wipeOfflineChatCache(dashboardID: dashboard)
        app.keptBotChatCopies = [:]
        app.activeSessionId = side
        app.isConnected = false
        app.isConnecting = how == "side"
        app.offlineChatPresentation = how == "side" ? nil : OfflineChatPresentation(
            dashboardID: dashboard, profile: bot.name, snapshot: OfflineChatSnapshot(sessions: [], transcripts: []),
            displayedTranscript: copy(side, "Orkney in May, by ferry", [
                ChatMessage(id: "side-1", role: .user, content: "Which ferry has room for a van?", timestamp: "0"),
                ChatMessage(id: "side-2", role: .assistant, content: "The morning one, from Scrabster.", timestamp: "0"),
            ]), picked: nil
        )
        if how == "saved" {
            app.keptBotChatCopies[AppState.keptBotChatCopyKey(dashboardID: dashboard, bot: bot.name)] = .init(
                sessionIDs: [mainChat], transcript: copy(mainChat, bot.displayLabel, rows)
            )
        }
        if how != "nobots" {
            app.botRoster = [bot]
            app.botModePhase = .available
        }
        Task {
            try? await Task.sleep(for: .seconds(how == "side" ? 3 : 15))
            isAway = false
            app.isConnecting = false
            app.isConnected = true
            app.errorMessage = nil
            guard let client = app.client else { return }
            // As a reconnect goes on once its socket is open.
            _ = await app.synchronizeTransportContinuation(
                purpose: app.foregroundRecoveryPurpose, automaticWorkToken: nil, automaticReconnectOperationID: nil,
                client: client, profile: bot.name, botEvidence: ConnectionBotsRead { await app.refreshBotRoster() }
            )
        }
    }
}
#endif
