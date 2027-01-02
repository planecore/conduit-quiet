import Foundation

/// Quiet's reads and actions over upstream's AppState.
extension AppState {
    /// Upstream's separate chat windows. The Mac's panels hold their chats the
    /// same way, and are none.
    var quietChatWindowCount: Int { windowChatIDs.count { ids in !ids.contains { $0.hasPrefix("quiet/") } } }

    /// The bot behind the main chat: the profile in use's own.
    var quietMainBot: BotProfile? {
        Self.linkedBot(named: activeProfile, in: shownBotRoster)
    }

    /// The chat the page draws: the open one, or a chat picked from the
    /// saved list whose copy stands in for it while Hermes is out of reach.
    /// The shell waited for the open chat's id to change before it showed
    /// a chat that was picked, and a saved copy changes no id: offline, a
    /// tap on a chat showed an empty page for four seconds.
    var quietChatOnScreenID: String? { savedCopyScrollSessionKey?.sessionID ?? activeSessionId }

    /// The open chat is the main chat, not a side chat.
    var quietMainChatIsOpen: Bool {
        activeBotChatProfile.map { Self.profilesMatch($0, activeProfile) } ?? false
    }

    /// The open chat isn't to be seen: the menu slides off the one picked, its
    /// rows don't stand still yet, or the launch has yet to come to the main
    /// chat. One answer for drawing, touches and VoiceOver (ChatView).
    var quietHidesChat: Bool {
        QuietComingChat.shared.isComing || QuietChatSettle.shared.isSettling
            || (QuietComingChat.shared.isLanding && !quietMainChatIsOpen)
    }

    /// Opens the main chat. A Hermes without Bot Mode has none: the chat
    /// that is open, or a new one, stands in for it there.
    func openQuietMainChat() {
        guard !quietMainChatIsOpen else {
            dismissSidebarDrawer()
            return
        }
        if let bot = quietMainBot {
            openBotChatFromHome(bot, zooms: false)
        } else if botModePhase == .gatewayUnsupported, activeSessionId == nil {
            startNewChat()
        } else {
            dismissSidebarDrawer()
        }
    }

    /// Every agent Hermes has, in the order of its own list; none when
    /// there is only one to talk to.
    var quietAgents: [QuietSidebarContent.Agent] {
        let bots = shownBotRoster.filter { !$0.isHiddenByMeta || Self.profilesMatch($0.name, activeProfile) }
        guard bots.count > 1 else { return [] }
        // Another one's questions and news show nowhere else in Quiet.
        let calling = needsYou.items.filter { $0.roomID == nil }.map(\.profile) + QuietNews.shared.unseen.agents
        return bots.map { bot in
            .init(id: bot.name, title: bot.displayLabel, isCurrent: Self.profilesMatch(bot.name, activeProfile),
                  isUnread: isBotChatUnread(bot) || calling.contains { Self.profilesMatch($0, bot.name) })
        }
    }

    /// Whether this Hermes keeps more than one agent.
    var quietTakesNewAgents: Bool { isConnected && botModePhase == .available }

    /// Moves all of Quiet to another agent, on its main chat. As upstream's
    /// own switches do, it waits for a call to end.
    func quietSwitchAgent(to name: String, greets: Bool = false, after delay: Duration = .zero) {
        Task {
            if let refusal = await quietMove(to: name, greets: greets, after: delay), isCallEndingProfileSwitch {
                showSessionMutationNotice(refusal)
            }
        }
    }

    /// Why it couldn't, or nil once the agent is in use. The bot's main chat
    /// opens under the page the person went to meanwhile (`QuietUncoverRule`).
    func quietMove(to name: String, greets: Bool = false, after delay: Duration = .zero) async -> String? {
        await quietOpening {
            // The menu slides away first: the other bot's chat is laid out
            // in one pass, a third of a second in which the menu stood still.
            if delay > .zero { try? await Task.sleep(for: delay) }
            return await quietMoveNow(to: name, greets: greets)
        }
    }

    private func quietMoveNow(to name: String, greets: Bool) async -> String? {
        guard !Self.profilesMatch(name, activeProfile) else {
            openQuietMainChat()
            return nil
        }
        let refusal = String(localized: "End the call to switch bots.")
        guard !isCallEndingProfileSwitch else { return refusal }
        let seen = chatViewportTransitionGeneration
        errorMessage = nil
        guard await switchProfile(to: name, reusing: nil, refusingCallsWith: refusal, navigationSeenAt: seen) else {
            return errorMessage ?? String(localized: "Couldn't change bots. Try again in a moment.")
        }
        // Just made: its first words are about itself.
        if greets, let bot = quietMainBot {
            await openNewBotChat(for: bot, introduces: true)
        } else {
            openQuietMainChat()
        }
        return nil
    }

    var quietSidebarContent: QuietSidebarContent {
        let listed = chatListRows.sessions
        let picked = offlineChatPresentation?.picked
        // What a row is (its kind, whether it sits under another) changes
        // when the list does, not three times a second: those lookups were
        // most of this read (136 ms of a measured 22 s with 250 chats).
        let kinds = QuietListKinds.shared.kinds(of: listed) {
            let listedIDs = Set(listed.flatMap(\.nestingIDs))
            return Dictionary(listed.map { session in
                (session.id, QuietListKinds.Kind(
                    source: self.sessionCategory(for: session),
                    isChild: self.sessionNestingParentKey(for: session).map(listedIDs.contains) ?? false
                ))
            }, uniquingKeysWith: { first, _ in first })
        }
        let rows = QuietSidebarContent.split(
            listed,
            category: { kinds[$0.id]?.source ?? self.sessionCategory(for: $0) },
            isChild: { kinds[$0.id]?.isChild ?? false },
            isPinned: { self.isSessionPinned($0) },
            isUnread: { self.isSessionUnread($0) },
            isOpen: { session in
                // A chat picked from the saved list is the one on the page.
                if let picked { return !picked.sessionIDs.isDisjoint(with: session.nestingIDs) }
                return self.activeSessionId.map { session.nestingIDs.contains($0) } ?? false
            }
        )
        return QuietSidebarContent(
            agentName: quietAgentName,
            agents: quietAgents,
            takesNewAgents: quietTakesNewAgents,
            mainChatIsOpen: quietMainChatIsOpen && picked == nil,
            mainChatIsUnread: quietMainBot.map { self.isBotChatUnread($0) } ?? false,
            feedIsUnread: pulseUnseen > 0 || QuietNews.shared.unseen.feed,
            ideasAreUnread: QuietNews.shared.unseen.ideas,
            channels: rows.channels,
            sideChats: rows.sideChats,
            isLoading: listed.isEmpty && isRefreshingSessionCatalog
        )
    }

    /// The agent's name, whichever chat is open.
    var quietAgentName: String {
        quietMainBot?.displayLabel ?? profileDisplayName(activeProfile)
    }

    /// The agent's face, whichever chat is open.
    var quietAgentIdentity: ConversationAgentIdentity { quietIdentity(of: activeProfile) }

    func quietIdentity(of profile: String) -> ConversationAgentIdentity {
        guard let bot = Self.linkedBot(named: profile, in: shownBotRoster) else {
            return .workspace(name: profileDisplayName(profile), photoURL: profileAvatarURL(for: profile), profile: profile)
        }
        return ConversationAgentIdentity(name: bot.displayLabel, photoURL: nil, botFace: .init(
            name: bot.name, colorString: bot.shownColor, image: botAvatarImage(for: bot), starterFace: bot.starterFace
        ))
    }

    func quietListedSession(_ id: String) -> SessionSummary? {
        chatListRows.sessions.first { $0.id == id }
    }
}

/// What each listed chat is, kept while the list stays the same.
@MainActor
final class QuietListKinds {
    static let shared = QuietListKinds()

    struct Kind {
        let source: SessionSource
        let isChild: Bool
    }

    private var shape = 0
    private var kept: [String: Kind] = [:]
    private var readAt = Date.distantPast
    /// A row's kind can change with nothing in the list to show it (a
    /// voice tag): read again this often at the latest.
    static let longestKept: TimeInterval = 5

    func kinds(of rows: [SessionSummary], now: Date = .now, read: () -> [String: Kind]) -> [String: Kind] {
        let shape = Self.shape(of: rows)
        if shape != self.shape || now.timeIntervalSince(readAt) > Self.longestKept || now < readAt {
            kept = read()
            self.shape = shape
            readAt = now
        }
        return kept
    }

    /// The rows by id and title, in order.
    nonisolated static func shape(of rows: [SessionSummary]) -> Int {
        var hasher = Hasher()
        hasher.combine(rows.count)
        for row in rows {
            hasher.combine(row.id)
            hasher.combine(row.title)
        }
        return hasher.finalize()
    }
}
