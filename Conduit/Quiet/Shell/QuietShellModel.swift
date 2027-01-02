import Combine
import SwiftUI

/// What the shell shows of AppState, worked out a few times a second at most
/// and published only when it changes. AppState publishes far more often
/// than that while a reply streams.
///
/// Each part is followed by itself (`@Observable`): the status line changes
/// all through a turn, and only the face that shows it is drawn again, not
/// the shell with every page in it.
@MainActor @Observable
final class QuietShellModel {
    struct Header: Equatable {
        var identity: ConversationAgentIdentity?
        var status: QuietStatusLine = .idle
        /// A side chat's title; nil in the main chat.
        var chatTitle: String?
    }

    private(set) var header = Header()
    private(set) var sidebar = QuietSidebarContent()
    /// The header's, for the views that show the agent's picture alone.
    private(set) var identity: ConversationAgentIdentity?

    @ObservationIgnored private var watch: AnyCancellable?
    @ObservationIgnored private weak var appState: AppState?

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
    @ObservationIgnored private var pick: (chat: QuietChatPick, until: Date)?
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
        if UIApplication.shared.applicationState == .active { QuietNews.shared.visit(appState.activeProfile) }
        appState.quietSeeReportsInChat()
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
        // The sidebar's row for the open chat goes by the chat's id, which
        // changes first: the name upstream keeps for "the chat on screen"
        // was still the last chat's for a moment, over the new one's words.
        if !newSidebar.mainChatIsOpen, let title = newSidebar.sideChats.first(where: \.isOpen)?.title {
            newHeader.chatTitle = title
        }
        // Not the name of a side chat the launch keeps out of sight.
        if appState.quietLaunchHidesChat { newHeader.chatTitle = nil }
        if header != newHeader { header = newHeader }
        if identity != newHeader.identity { identity = newHeader.identity }
        if sidebar != newSidebar { sidebar = newSidebar }
    }
}

extension AppState {
    /// The app's one AppState (the root hands the same one to every view),
    /// for a view that reads it without listening to it.
    ///
    /// AppState announces every change to any of its values: many a second
    /// while the app wakes, syncs or a reply streams. A view that listens
    /// (`@EnvironmentObject`) is evaluated for each, and with it every view
    /// its body makes, whether or not anything it shows changed. The shell's
    /// views read what they show with `quietReads` instead, and draw again
    /// only when that changes.
    @MainActor static var quiet: AppState { AppStateRuntimeRegistry.shared.appState }
}

extension View {
    /// Keeps `facts` to what `read` makes of AppState: read again after each
    /// change AppState announces, and set only when the result differs. Nil
    /// until the first one, when the view reads for itself.
    func quietReads<Facts: Equatable>(_ facts: Binding<Facts?>, _ read: @escaping @MainActor (AppState) -> Facts) -> some View {
        // The announcement comes before the change lands, so the reading
        // waits a turn. The main queue, not the run loop, which would hold
        // it back while a finger scrolls.
        onReceive(AppState.quiet.objectWillChange.receive(on: DispatchQueue.main)) { _ in
            let new = read(.quiet)
            if new != facts.wrappedValue { facts.wrappedValue = new }
        }
    }
}
