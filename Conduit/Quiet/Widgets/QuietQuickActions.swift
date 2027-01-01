import Foundation

/// What a Lock Screen widget, a control or a link asks of a bot (`QuietWidgetLink`'s
/// `bot`, `call` and `voice`): its chat, a call to it, and its chat with a
/// voice message recording. They can arrive before Hermes is connected, on a
/// launch from the Lock Screen, so each waits for the bots to be known.
extension AppState {
    /// The bot asked for while Hermes still has it, else the main one: the
    /// bot picked for Watch and Siri calls, or the one in use.
    func quietBot(_ asked: String?) -> String {
        Self.quietBot(asked, among: shownBotRoster.map(\.name), main: handsFreeProfile)
    }

    nonisolated static func quietBot(_ asked: String?, among bots: [String], main: String) -> String {
        guard let asked = asked?.trimmingCharacters(in: .whitespacesAndNewlines), !asked.isEmpty else { return main }
        return bots.first { profilesMatch($0, asked) } ?? main
    }

    /// Moves Quiet to the bot's main chat. False when Hermes never came, or
    /// a call keeps Quiet where it is.
    @discardableResult
    func quietReach(_ bot: String?) async -> Bool {
        // One open on its way from the link on: a page the person chooses
        // while it waits for Hermes keeps the screen (`QuietUncoverRule`).
        await quietOpening {
            let patience = ContinuousClock.now + Self.quietLaunchPatience
            while quietMainBot == nil, botModePhase != .gatewayUnsupported {
                guard ContinuousClock.now < patience, (try? await Task.sleep(for: .milliseconds(150))) != nil else { return false }
            }
            if let refusal = await quietMove(to: quietBot(bot)) {
                if isCallEndingProfileSwitch { showSessionMutationNotice(refusal) }
                return false
            }
            return true
        }
    }

    func quietOpenChat(with bot: String?) {
        Task { await quietReach(bot) }
    }

    /// A call as Talk to Conduit starts one. With no bot named, upstream's
    /// own rule picks the main one.
    func quietCall(_ bot: String?) {
        PendingVoiceIntentStore.shared.enqueue(PendingVoiceLaunchPolicy.makeSiriPendingIntent(profile: bot))
    }

    /// The bot's chat, recording a voice message as a tap on the composer's
    /// mic does: nothing goes until the person sends it.
    func quietRecord(for bot: String?) {
        // The shell showed the chat for this link just now.
        let moves = QuietPlaceGuard.shared.moves
        Task {
            guard await quietReach(bot) else { return }
            let reached = activeProfile
            let patience = ContinuousClock.now + Self.quietChatPatience
            while !quietChatTakesARecording {
                guard ContinuousClock.now < patience, (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
            }
            // Another bot picked, or another page gone to, while it waited:
            // the microphone doesn't open where nobody asked for it.
            guard Self.profilesMatch(activeProfile, reached), QuietPlaceGuard.shared.moves == moves else { return }
            await startVoiceMessage()
        }
    }

    /// The bot's main chat is the one open, with a chat for the recording
    /// to belong to.
    private var quietChatTakesARecording: Bool {
        activeSessionId != nil && (quietMainChatIsOpen || botModePhase == .gatewayUnsupported)
    }

    /// As long as a launch may take to connect.
    nonisolated static let quietLaunchPatience: Duration = .seconds(20)
    nonisolated static let quietChatPatience: Duration = .seconds(8)
}
