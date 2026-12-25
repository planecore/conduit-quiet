import Foundation

/// Quiet's reads and actions over upstream's AppState.
extension AppState {
    /// The bot behind the main chat: the profile in use's own.
    var quietMainBot: BotProfile? {
        Self.linkedBot(named: activeProfile, in: shownBotRoster)
    }

    /// The open chat is the main chat, not a side chat.
    var quietMainChatIsOpen: Bool {
        activeBotChatProfile.map { Self.profilesMatch($0, activeProfile) } ?? false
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

    var quietSidebarContent: QuietSidebarContent {
        let listed = chatListRows.sessions
        let listedIDs = Set(listed.flatMap(\.nestingIDs))
        let rows = QuietSidebarContent.split(
            listed,
            category: { self.sessionCategory(for: $0) },
            isChild: { self.sessionNestingParentKey(for: $0).map(listedIDs.contains) ?? false },
            isPinned: { self.isSessionPinned($0) },
            isUnread: { self.isSessionUnread($0) },
            isOpen: { session in
                self.activeSessionId.map { session.nestingIDs.contains($0) } ?? false
            }
        )
        return QuietSidebarContent(
            agentName: quietAgentName,
            mainChatIsOpen: quietMainChatIsOpen,
            mainChatIsUnread: quietMainBot.map { self.isBotChatUnread($0) } ?? false,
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
    var quietAgentIdentity: ConversationAgentIdentity {
        guard let bot = quietMainBot else {
            return .workspace(name: quietAgentName, photoURL: profileAvatarURL(for: activeProfile), profile: activeProfile)
        }
        return ConversationAgentIdentity(name: bot.displayLabel, photoURL: nil, botFace: .init(
            name: bot.name, colorString: bot.shownColor, image: botAvatarImage(for: bot), starterFace: bot.starterFace
        ))
    }

    func quietListedSession(_ id: String) -> SessionSummary? {
        chatListRows.sessions.first { $0.id == id }
    }
}
