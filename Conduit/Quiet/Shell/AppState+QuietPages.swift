import Foundation

/// What Quiet's own pages read and do through upstream's AppState.
extension AppState {
    /// Whose lists the pages show.
    var quietScope: String { "\(activeDashboardID?.uuidString ?? "none")|\(activeProfile)" }

    /// The same whichever agent is in use.
    var quietTeamScope: String { "\(activeDashboardID?.uuidString ?? "none")|everyone" }

    /// Every agent, for what is shared between them.
    var quietTeam: [QuietTeammate] {
        shownBotRoster.filter { !$0.isHiddenByMeta }
            .map { QuietTeammate(id: $0.name, name: $0.displayLabel, role: $0.profileDescription) }
    }

    /// Hermes' own first agent, else the one in use.
    var quietFirstAgent: String { shownBotRoster.first(where: \.isDefault)?.name ?? activeProfile }

    /// The list of agents can come a moment after the connection.
    func quietWaitForAgents() async {
        for _ in 0..<20 where shownBotRoster.isEmpty && botModePhase != .gatewayUnsupported {
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
        }
    }

    /// Changes when a page has reason to read again.
    var quietPageKey: String { "\(quietScope)|\(isConnected)|\(dashboardTicketBridge != nil)" }

    var quietDigestSource: QuietDigestSource {
        #if DEBUG
        if let sample = QuietUITestFixture.digestSource { return sample }
        #endif
        return QuietJobDigestSource(appState: self)
    }

    /// A new side chat with `text` sent, or waiting in the composer.
    /// `showChat` comes as soon as one can start, so the wait for Hermes is
    /// the chat's. False when none started, which it says. With `agent`, the
    /// chat is that one's, and all of Quiet moves to it.
    @discardableResult
    func quietStartChat(_ text: String, sends: Bool = false, with agent: String? = nil, showChat: () -> Void) async -> Bool {
        await quietOpening { await quietStartChatNow(text, sends: sends, with: agent, showChat: showChat) }
    }

    private func quietStartChatNow(_ text: String, sends: Bool, with agent: String?, showChat: () -> Void) async -> Bool {
        // Shown once. The person who went elsewhere while the bots changed
        // over stays there, and the chat starts under that page.
        var moves: UInt64?
        func show() {
            guard moves == nil || moves == QuietPlaceGuard.shared.moves else { return }
            showChat()
            moves = QuietPlaceGuard.shared.moves
        }
        if let agent, !Self.profilesMatch(agent, activeProfile),
           let bot = shownBotRoster.first(where: { Self.profilesMatch($0.name, agent) }) {
            let refusal = String(localized: "End the call to switch bots.")
            guard !isCallEndingProfileSwitch else {
                showSessionMutationNotice(refusal)
                return false
            }
            show()
            guard await switchProfile(to: bot.name, reusing: nil, refusingCallsWith: refusal,
                                      navigationSeenAt: chatViewportTransitionGeneration) else { return false }
            for _ in 0..<40 where !canStartNewChatNow { try? await Task.sleep(for: .milliseconds(250)) }
        }
        if canStartNewChatNow, !isStartingNewChat { show() }
        guard await startPulseNewChat() != nil else {
            showSessionMutationNotice(AppLocalization.string("Couldn't start a new chat. Check your connection and try again."))
            return false
        }
        guard sends else {
            prefillComposer(text)
            return true
        }
        if await sendMessage(text) { return true }
        // Nothing the person asked for is lost.
        prefillComposer(text)
        return true
    }
}
