import Foundation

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
        let isOpen: Bool
    }

    var agentName = ""
    var mainChatIsOpen = false
    var mainChatIsUnread = false
    var channels: [Channel] = []
    var sideChats: [SideChat] = []
    /// The chat list hasn't arrived yet, so an empty list says nothing.
    var isLoading = false

    var hasUnread: Bool {
        mainChatIsUnread || channels.contains(where: \.isUnread) || sideChats.contains(where: \.isUnread)
    }

    /// Hermes' chat platforms, which the sidebar calls channels.
    static let channelSources: [SessionSource] = [.discord, .telegram] + SessionSource.gatewayPlatforms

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

    private static func oneLine(_ title: String) -> String {
        title.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
