import Foundation

/// A chat chosen in the sidebar.
enum QuietChatPick: Equatable {
    case main
    case side(String)
}

/// What the sidebar lists, as plain values, so the view redraws only when
/// one of them changes.
struct QuietSidebarContent: Equatable {
    struct Channel: Identifiable, Equatable {
        let source: SessionSource
        let isUnread: Bool
        var id: SessionSource { source }
    }

    struct SideChat: Identifiable, Equatable {
        let id: String
        let title: String
        let isUnread: Bool
        let isPinned: Bool
        var isOpen: Bool
    }

    /// An agent to talk to, when Hermes has more than one.
    struct Agent: Identifiable, Equatable {
        /// The name Hermes knows it by.
        let id: String
        let title: String
        let isCurrent: Bool
        let isUnread: Bool
    }

    var agentName = ""
    var agents: [Agent] = []
    var takesNewAgents = false
    var mainChatIsOpen = false
    var mainChatIsUnread = false
    var feedIsUnread = false
    var ideasAreUnread = false
    var channels: [Channel] = []
    var sideChats: [SideChat] = []
    /// The chat list hasn't arrived yet, so an empty list says nothing.
    var isLoading = false

    var hasUnread: Bool {
        mainChatIsUnread || feedIsUnread || ideasAreUnread || sideChats.contains(where: \.isUnread) || agents.contains { $0.isUnread && !$0.isCurrent }
    }

    func isUnread(_ tab: QuietTab) -> Bool {
        switch tab {
        case .chat: mainChatIsUnread
        case .feed: feedIsUnread
        case .ideas: ideasAreUnread
        default: false
        }
    }

    /// Hermes' chat platforms, which Settings lists as channels.
    static let channelSources: [SessionSource] = [.discord, .telegram] + SessionSource.gatewayPlatforms

    /// Settings only needs the source names, in the sidebar's order.
    static func listedChannels(_ sessions: [SessionSummary], category: (SessionSummary) -> SessionSource) -> [SessionSource] {
        var sources = Set<SessionSource>()
        for session in sessions where !session.isArchived {
            sources.insert(category(session))
        }
        return channelSources.filter(sources.contains)
    }

    /// Rows nobody opened as a chat: scheduled runs, background jobs.
    private static let hiddenSources: Set<SessionSource> = [.cron, .voiceJob, .webhook]

    /// The listed chats, in Hermes' recent order, split into channels and
    /// side chats. Pinned side chats come first.
    static func split(
        _ sessions: [SessionSummary],
        category: (SessionSummary) -> SessionSource,
        isChild: (SessionSummary) -> Bool,
        isPinned: (SessionSummary) -> Bool,
        isUnread: (SessionSummary) -> Bool,
        isOpen: (SessionSummary) -> Bool
    ) -> (channels: [Channel], sideChats: [SideChat]) {
        let gateways = Set(channelSources)
        var unreadBySource: [SessionSource: Bool] = [:]
        var pinned: [SideChat] = []
        var recent: [SideChat] = []
        for session in sessions where !session.isArchived {
            let source = category(session)
            if gateways.contains(source) {
                unreadBySource[source] = (unreadBySource[source] ?? false) || isUnread(session)
                continue
            }
            guard !hiddenSources.contains(source), !isChild(session) else { continue }
            let isPinned = isPinned(session)
            let row = SideChat(
                id: session.id,
                title: oneLine(session.title),
                isUnread: isUnread(session),
                isPinned: isPinned,
                isOpen: isOpen(session)
            )
            if isPinned { pinned.append(row) } else { recent.append(row) }
        }
        let channels = channelSources.compactMap { source in
            unreadBySource[source].map { Channel(source: source, isUnread: $0) }
        }
        return (channels, pinned + recent)
    }

    /// With `pick` as the open chat.
    func opened(_ pick: QuietChatPick) -> QuietSidebarContent {
        var content = self
        content.mainChatIsOpen = pick == .main
        for index in sideChats.indices { content.sideChats[index].isOpen = pick == .side(sideChats[index].id) }
        return content
    }

    /// The open chat, when it is one of the listed ones.
    var openChat: QuietChatPick? {
        mainChatIsOpen ? .main : sideChats.first(where: \.isOpen).map { .side($0.id) }
    }

    private static func oneLine(_ title: String) -> String {
        title.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
