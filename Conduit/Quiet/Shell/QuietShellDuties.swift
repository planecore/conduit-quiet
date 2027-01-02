import SwiftUI

/// What upstream expects of whichever shell is up: telling AppState when the
/// chat is covered, showing the chat when something opens one, and taking
/// the requests its services send to the interface.
struct QuietShellDuties: ViewModifier {
    /// Which shell this is, for the page that is its own (`QuietPlaces`).
    let shell: UUID
    let chatIsVisible: Bool
    /// Another bot has a dot (`QuietPreferenceSync`).
    var botsHaveNews = false
    let showChat: () -> Void
    let openSettings: (ConduitAppLink.SettingsLink) -> Void
    let openHome: (QuietDestination) -> Void
    let comeToChat: () -> Void

    private var appState: AppState { .quiet }
    @State private var seen: Facts?

    /// Upstream's "the chat is covered", with whether an open is on its
    /// way: read together, since an open ends in the turn that uncovers.
    private struct Cover: Equatable {
        let isOn: Bool
        let openIsUnderWay: Bool
    }

    /// What the duties wait on in AppState (`quietReads`).
    private struct Facts: Equatable {
        let pulse: String
        let cover: Cover
        let waitsForHermes: Bool
        let isConnected: Bool
        let botsListNotice: String?
        let sheetIsUp: Bool
        let room: String?
        let settingsDismissRequest: UInt64
        let settingsLinkRequest: ConduitAppLink.SettingsLink?
        let pulseOpenRequest: PulseOpenRequest?
        let kanbanTaskOpenRequest: KanbanTaskOpenRequest?

        @MainActor init(_ appState: AppState) {
            pulse = "\(appState.quietPageKey)|\(appState.showsPulseScreen)"
            cover = Cover(isOn: appState.showSidebar, openIsUnderWay: appState.quietOpenIsUnderWay)
            waitsForHermes = appState.quietWaitsForHermes
            isConnected = appState.isConnected
            botsListNotice = appState.botsListNotice
            sheetIsUp = appState.isModalSheetPresented
            room = appState.activeRoomSurface?.room.roomID
            settingsDismissRequest = appState.settingsDismissRequest
            settingsLinkRequest = appState.settingsLinkRequest
            pulseOpenRequest = appState.pulseOpenRequest
            kanbanTaskOpenRequest = appState.kanbanTaskOpenRequest
        }
    }

    func body(content: Content) -> some View {
        let facts = seen ?? Facts(appState)
        content
            .quietReads($seen, Facts.init)
            .background { HermesInboxReader() }
            .modifier(QuietPreferenceSync(botsHaveNews: botsHaveNews))
            .modifier(QuietMailTelling(chatIsVisible: chatIsVisible))
            .task(id: facts.pulse) { await appState.quietReadPulse() }
            .task { QuietWatchTaken().tidy() }
            .task(id: facts.waitsForHermes) { await appState.quietRetryWhenReachable() }
            .onChange(of: facts.waitsForHermes, initial: true) { _, waits in
                // A launch that can't reach Hermes, with no main chat on
                // its way, has its chat: the saved copy. It was kept out of
                // sight until the launch's clock ran out, as the side chat
                // a main chat is about to replace.
                if waits, !appState.quietOpenIsUnderWay { QuietComingChat.shared.landed() }
            }
            .onChange(of: facts.isConnected) { _, isConnected in
                if isConnected { QuietReconnect.shared.pace.connected() }
            }
            #if DEBUG
            .task { await QuietTouchedText.run() }
            .task { await QuietFocusMeter.run(appState) }
            #endif
            .onAppear(perform: watchTurns)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await appState.quietSettleTurns() }
                Task { await appState.quietReadPulse() }
            }
            // `showSidebar` is upstream's word for "the chat is covered":
            // live rows stop redrawing and nothing in it counts as read.
            .onChange(of: chatIsVisible, initial: true) { _, visible in
                if !visible, appState.mainWindowOpensChat {
                    appState.mainWindowOpensChat = false
                    showChat()
                    return
                }
                if appState.showSidebar == visible { appState.showSidebar = !visible }
            }
            .onChange(of: facts.cover) { old, new in
                defer { QuietPlaceGuard.shared.settle(in: appState, shell: shell) }
                guard old.isOn != new.isOn else { return }
                // Where the person is now, not where they were when this
                // was drawn: two moves can come in one turn.
                let chatIsVisible = QuietPlaceGuard.shared.chatShows(in: shell)
                if !new.isOn, !chatIsVisible {
                    // A call's own screen covers the chat already. And what
                    // was on its way when the person chose this page opens
                    // under it (`QuietUncoverRule`).
                    if appState.isVoiceCallScreenPresented || !QuietPlaceGuard.shared.uncovered(in: appState, shell: shell) {
                        appState.showSidebar = true
                    } else {
                        showChat()
                    }
                } else if new.isOn, chatIsVisible {
                    // An open that failed asks for the list. The chat that
                    // was open is still the one to show.
                    appState.showSidebar = false
                }
            }
            .onChange(of: facts.botsListNotice) { _, notice in
                // Upstream says this on a list Quiet doesn't have.
                guard let notice, !notice.isEmpty else { return }
                appState.botsListNotice = nil
                appState.showNotice(notice, systemImage: "exclamationmark.circle")
            }
            .onChange(of: facts.sheetIsUp) { _, presented in
                if !presented { appState.clearShownChatNotifications() }
            }
            .onChange(of: facts.room) { _, room in
                if room != nil, !appState.isVoiceCallScreenPresented { showChat() }
            }
            // A shortcut, a widget or a call takes the screen.
            .onChange(of: facts.settingsDismissRequest) { _, _ in comeToChat() }
            .onChange(of: facts.settingsLinkRequest) { _, link in
                guard let link else { return }
                appState.settingsLinkRequest = nil
                if !appState.isModalSheetPresented { openSettings(link) }
            }
            .onChange(of: facts.pulseOpenRequest, initial: true) { _, request in
                guard request != nil else { return }
                appState.pulseOpenRequest = nil
                if !appState.isModalSheetPresented { openHome(.feed) }
            }
            .onChange(of: facts.kanbanTaskOpenRequest) { _, request in
                // Quiet has no board to open it on.
                if request != nil { appState.kanbanTaskOpenRequest = nil }
            }
            .onReceive(KeyboardCommands.tabRequests) { tab in
                switch tab {
                case .settings: openSettings(.appearance)
                case .pulse, .inbox: openHome(.feed)
                case .tasks: openHome(.goals)
                default: showChat()
                }
            }
            .onDisappear {
                QuietPlaceGuard.shared.left(shell)
                appState.showSidebar = false
                appState.chatShownBesideList = false
            }
    }

    private func watchTurns() {
        QuietLongTurns.shared.hasEnded = { [weak appState] ids in
            guard let appState else { return false }
            return !appState.turnState.isRunning && ids.contains(where: appState.eventBelongsToActiveSession)
        }
    }
}
