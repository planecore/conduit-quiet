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
        watch = Publishers.Merge3(
            appState.objectWillChange.map { _ in () },
            appState.needsYou.objectWillChange.map { _ in () },
            appState.botWork.objectWillChange.map { _ in () }
        )
        .throttle(for: .milliseconds(300), scheduler: DispatchQueue.main, latest: true)
        .sink { [weak self] in self?.read() }
        read()
    }

    func read() {
        guard let appState else { return }
        let newHeader = Header(
            identity: appState.conversationAgentIdentity,
            status: appState.quietStatusLine,
            chatTitle: appState.quietMainChatIsOpen ? nil : appState.chatOnScreenSessionSummary?.title
        )
        if header != newHeader { header = newHeader }
        let newSidebar = appState.quietSidebarContent
        if sidebar != newSidebar { sidebar = newSidebar }
    }
}
