import Combine
import SwiftUI

/// What the shell shows of AppState, worked out a few times a second at most
/// and published only when it changes. AppState publishes far more often
/// than that while a reply streams.
@MainActor
final class QuietShellModel: ObservableObject {
    struct Header: Equatable {
        var identity: ConversationAgentIdentity?
        var status: QuietStatusLine = .idle
        /// A side chat's title; nil in the main chat.
        var chatTitle: String?
    }

    @Published private(set) var header = Header()
    @Published private(set) var sidebar = QuietSidebarContent()

    private var watch: AnyCancellable?
    private weak var appState: AppState?

    func follow(_ appState: AppState) {
        guard self.appState !== appState else { return }
        self.appState = appState
        // `objectWillChange` fires before a change lands; the throttle's
        // trailing edge reads the state after it.
        watch = Publishers.Merge4(
            appState.objectWillChange.map { _ in () },
            appState.needsYou.objectWillChange.map { _ in () },
            appState.botWork.objectWillChange.map { _ in () },
            QuietNews.shared.objectWillChange.map { _ in () }
        )
        .throttle(for: .milliseconds(300), scheduler: DispatchQueue.main, latest: true)
        .sink { [weak self] in self?.read() }
        read()
    }

    /// The chat just chosen, shown as open at once: Conduit's own state gets
    /// there a few steps later, and by way of the chat before it.
    private var pick: (chat: QuietChatPick, until: Date)?
    private static let pickHolds: TimeInterval = 4

    func show(_ chat: QuietChatPick) {
        let until = Date.now.addingTimeInterval(Self.pickHolds)
        pick = (chat, until)
        // Highlight the row from the list already on screen. The next
        // AppState publication reconciles it with the full catalog.
        let selected = sidebar.opened(chat)
        if selected != sidebar, selected.openChat == chat {
            let title = selected.sideChats.first(where: \.isOpen)?.title
            if header.chatTitle != title { header.chatTitle = title }
            sidebar = selected
        } else {
            read()
        }
        // One that never opened gives way to what did.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.pickHolds + 0.1))
            guard self?.pick?.until == until else { return }
            self?.read()
        }
    }

    func read() {
        guard let appState else { return }
        var newHeader = Header(
            identity: appState.conversationAgentIdentity,
            status: appState.quietStatusLine,
            chatTitle: appState.quietMainChatIsOpen ? nil : appState.chatOnScreenSessionSummary?.title
        )
        var newSidebar = appState.quietSidebarContent
        if let pick {
            if newSidebar.openChat == pick.chat || pick.until <= .now {
                self.pick = nil
            } else {
                newSidebar = newSidebar.opened(pick.chat)
                newHeader.chatTitle = newSidebar.sideChats.first(where: \.isOpen)?.title
            }
        }
        // A side chat is open before its row is known as the one on screen:
        // the sidebar's own name for it stands in, not the bot's.
        if newHeader.chatTitle == nil, !newSidebar.mainChatIsOpen {
            newHeader.chatTitle = newSidebar.sideChats.first(where: \.isOpen)?.title
        }
        if header != newHeader { header = newHeader }
        if sidebar != newSidebar { sidebar = newSidebar }
    }
}
