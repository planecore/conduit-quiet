#if targetEnvironment(macCatalyst)
import SwiftUI

/// The calm shell as a Mac window: a source list, the page, and the agent's
/// own page as an inspector, with the system's toolbar over them.
struct QuietMacRootView: View {
    private var appState: AppState { .quiet }
    @State private var seen: Facts?
    private var facts: Facts { seen ?? Facts(appState) }

    /// What the window itself reads of AppState (`quietReads`).
    private struct Facts: Equatable {
        let takesDrops: Bool
        let mainBot: String?
        let gatewayIsUnsupported: Bool
        let isConnected: Bool
        let session: String?
        let isRouted: Bool
        let agent: ConversationAgentIdentity

        @MainActor init(_ appState: AppState) {
            takesDrops = ComposerBar.takesAttachments(composerIsEnabled: appState.composerIsEnabled,
                                                      composerWaitsForResync: appState.composerWaitsForResync)
                && !appState.chatScreenAwaitsAnotherChat
            mainBot = appState.quietMainBot?.name
            gatewayIsUnsupported = appState.botModePhase == .gatewayUnsupported
            isConnected = appState.isConnected
            session = appState.quietChatOnScreenID
            isRouted = appState.quietRouteIsUnderWay
            agent = appState.quietAgentIdentity
        }
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = QuietShellModel()
    @ObservedObject private var trail = QuietChatTrail.shared
    @ObservedObject private var main = QuietMacMain.shared
    @ObservedObject private var browserWindow = QuietMacBrowserWindow.shared
    @ObservedObject private var requests = QuietPlaceRequests.shared

    @State private var destination = QuietDestination.chat
    /// This shell, to the guard that keeps each one's page (`QuietPlaces`).
    @State private var shell = UUID()
    @State private var sheet: Sheet?
    @State private var chatPendingDeletion: SessionSummary?
    /// The launch has settled on a chat, or the person picked something.
    @State private var hasLanded = false
    /// Where Back goes from the app on screen: the chat whose link opened
    /// it, or the Library it was picked in. Nil for one opened at the side.
    @State private var backTo: QuietDestination?
    @State private var query = ""
    @State private var isSearching = false
    /// Held, not observed: only the pages redraw when these change.
    @State private var feed = QuietFeedModel()
    @State private var ideas = QuietIdeasModel()
    @State private var apps = QuietAppsModel()
    @State private var spaces = QuietSpaces()
    @State private var widgets = QuietWidgetFeeding()
    @State private var showsAllGoals = false
    @State private var columns = NavigationSplitViewVisibility.automatic
    @SceneStorage("quiet.mac.showsAgent") private var showsAgent = false

    @Environment(\.openWindow) private var openWindow

    private enum Sheet: Identifiable {
        case feedPrompt, newAgent, feeds
        case upstreamSettings(ConduitAppLink.SettingsLink)

        var id: String {
            switch self {
            case .feedPrompt: "feedPrompt"
            case .feeds: "feeds"
            case .newAgent: "newAgent"
            case .upstreamSettings(let link): "upstream-\(link)"
            }
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            QuietMacSidebar(content: model.sidebar, destination: destination, actions: sidebarActions, spaces: spaces,
                            showAgent: { showsAgent = true },
                            query: $query, isSearching: $isSearching)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            NavigationStack {
                beside
                    .navigationBarTitleDisplayMode(.inline)
                    .quietMacControls()
                    .toolbar { toolbar }
                    .background { QuietMacBack(action: canGoBack ? goBack : nil).accessibilityHidden(true) }
                    // Words scroll under it, and would show between its own.
                    .toolbarBackground(QuietTheme.background, for: .navigationBar)
                    .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            }
        }
        // The page makes room for the sidebar, never goes under it.
        .navigationSplitViewStyle(.balanced)
        .background { QuietMacWindowSize(minimum: QuietMacWindow.mainMinimum, isMain: true) }
        .background { QuietMacKeyCatcher().accessibilityHidden(true) }
        .tint(QuietTheme.accent)
        .environment(\.quietUsesNavigationTitles, true)
        .environment(\.quietComposerFoot, 16)
        .environment(\.quietBrowserIsOpen, Binding(
            get: { browserWindow.isOpen }, set: { if $0 { QuietMacWindow.browser.open(with: openWindow) } }
        ))
        .focusedSceneValue(\.quietMac, menuActions)
        .modifier(QuietKeepsChatList(chats: model.sidebar.sideChats.map(\.id), isConnected: facts.isConnected))
        .modifier(QuietShellDuties(
            shell: shell,
            chatIsVisible: destination == .chat,
            botsHaveNews: model.sidebar.agents.contains { $0.isUnread && !$0.isCurrent },
            showChat: { open(.chat) },
            openSettings: { sheet = .upstreamSettings($0) },
            openHome: { open($0) },
            comeToChat: {
                sheet = nil
                open(.chat)
            }
        ))
        .quietReads($seen, Facts.init)
        .task(id: LaunchKey(bot: facts.mainBot, phase: facts.gatewayIsUnsupported)) {
            landOnMainChat()
        }
        // A link's or a notification's chat is where this launch goes: the
        // bots can come after it, and the main chat would take its place.
        .onChange(of: facts.isRouted, initial: true) { _, isRouted in
            guard isRouted else { return }
            hasLanded = true
            QuietComingChat.shared.landed()
        }
        #if DEBUG
        .task {
            guard QuietUITestFixture.opensWork, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            trail.stepIntoSample()
            try? await Task.sleep(for: .seconds(6))
            goBack()
        }
        .task {
            guard QuietUITestFixture.movesPanels else { return }
            let sidebar = { withAnimation { columns = columns == .detailOnly ? .all : .detailOnly } }
            showsAgent = true
            for step in [sidebar, { showsAgent = false }, sidebar, { showsAgent = true }] {
                try? await Task.sleep(for: .seconds(4))
                step()
            }
        }
        #endif
        .task(id: QuietReadAhead.Key(model.sidebar, isReady: facts.isConnected && scenePhase == .active)) {
            await QuietReadAhead.shared.read(model.sidebar.sideChats, in: appState)
        }
        .onAppear {
            // A new shell is on its own page, whatever the last one was on.
            QuietPlaceGuard.shared.appeared(shell, at: destination)
            QuietComingChat.shared.launched()
            model.follow(appState)
            widgets.follow(appState, feed: feed, spaces: spaces)
        }
        .onChange(of: requests.link, initial: true) { _, link in
            guard let link else { return }
            requests.link = nil
            // Conduit as it was left.
            guard link != .open else { return }
            sheet = nil
            follow(link)
        }
        .onChange(of: requests.answer, initial: true) { _, answer in
            // The bot's page takes it from there.
            guard answer != nil else { return }
            sheet = nil
            showsAgent = true
        }
        .onChange(of: requests.space) { _, space in
            guard let space else { return }
            requests.space = nil
            sheet = nil
            let wasInChat = destination == .chat
            open(.space(space))
            backTo = wasInChat ? .chat : nil
        }
        .onReceive(main.$pending) { act in
            guard let act else { return }
            // Once what it opened with has drawn, and not while it publishes.
            Task {
                guard main.pending != nil else { return }
                main.pending = nil
                act(menuActions)
            }
        }
        .onChange(of: facts.session) { _, id in
            trail.chatChanged(to: id)
            QuietComingChat.shared.arrived()
            // The name over the page, without waiting for the next reading.
            model.read()
        }
        .modifier(QuietMacChatFocus(showsChat: destination == .chat))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await appState.quietRefreshEveryone() }
        }
        .modifier(QuietMacDropTarget(isEnabled: facts.takesDrops) { files in
            open(.chat)
            appState.dropIntoComposer(files)
        })
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .feedPrompt: QuietFeedPromptEditor(model: feed.digest)
                case .feeds: QuietFeedsSheet { self.sheet = nil }
                case .newAgent: QuietNewAgent { switchAgent($0, greets: $1) }
                case .upstreamSettings(let link): QuietUpstreamSettings(link: link)
                }
            }
            // Handed over here: a sheet over a Mac's main window came up
            // without AppState in its environment, and Bot > New Bot…
            // closed the app as it opened.
            .environmentObject(appState)
        }
        .alert(
            "Delete this chat?",
            isPresented: Binding(get: { chatPendingDeletion != nil }, set: { if !$0 { chatPendingDeletion = nil } }),
            presenting: chatPendingDeletion
        ) { chat in
            Button("Delete", role: .destructive) { Task { _ = await appState.deleteSession(chat) } }
            Button("Cancel", role: .cancel) {}
        } message: { chat in
            Text(verbatim: chat.title)
        }
    }

    // MARK: Pages

    /// The page, and the bot's own at its side. The page takes its new width
    /// at once: laid out again on every frame, a chat falls behind the panel.
    private var beside: some View {
        ZStack(alignment: .trailing) {
            page
                .padding(.trailing, showsAgent ? QuietMacAgentPanel.width : 0)
                .animation(nil, value: showsAgent)
            if showsAgent {
                QuietMacAgentPanel()
                    .frame(width: QuietMacAgentPanel.width)
                    .overlay(alignment: .leading) { QuietTheme.separator.frame(width: 1).ignoresSafeArea() }
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showsAgent)
        .background(QuietTheme.background.ignoresSafeArea())
    }

    private var page: some View {
        ZStack {
            // Kept mounted under every other page: its transcript is the
            // most expensive thing here to build again.
            QuietChatStep(depth: 0, slides: true) {
                QuietChatPage(model: model, showAgent: { showsAgent = true }, showsFace: false)
            }
            .opacity(destination == .chat ? 1 : 0)
            .allowsHitTesting(destination == .chat)
            .accessibilityHidden(destination != .chat)
            if destination == .chat {
                Color.clear
                    .allowsHitTesting(false)
                    .navigationTitle(Text(verbatim: title))
            } else {
                other.background(QuietTheme.background.ignoresSafeArea())
            }
        }
        .background(QuietTheme.background.ignoresSafeArea())
    }

    /// The chat, and what is going on.
    private var title: String {
        [model.header.chatTitle ?? model.sidebar.agentName, model.header.status.text]
            .compactMap { $0 }.joined(separator: " — ")
    }

    @ViewBuilder
    private var other: some View {
        switch destination {
        case .chat: EmptyView()
        case .feed: QuietFeedPage(model: feed, editPrompt: { sheet = .feedPrompt }, showChat: { open(.chat) })
        case .ideas: QuietIdeasPage(model: ideas, showChat: { open(.chat) })
        case .goals:
            QuietGoalsPage(showsAll: $showsAllGoals, start: { begin($0.starter) }, showChat: { open(.chat) })
        case .library:
            QuietLibraryPage(apps: apps, spaces: spaces, open: { open(.space($0)); backTo = .library }, showChat: { open(.chat) },
                             addSite: { open(.connectors) })
        case .connectors: QuietConnectorsPage()
        case .space(let space): QuietSpacePage(space: space, spaces: spaces, apps: apps)
            .navigationTitle(Text(verbatim: space.name))
        }
    }

    // MARK: Toolbar

    /// Untinted: a Mac fills a tinted toolbar button with its color.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Group {
                switch destination {
                case .feed:
                    Button("Feed prompt", systemImage: "slider.horizontal.3") { sheet = .feedPrompt }.help("Feed prompt")
                    Button("Feeds", systemImage: "tray.full") { sheet = .feeds }.help("Feeds")
                case .goals:
                    Menu("Create a goal", systemImage: "plus") {
                        ForEach(QuietGoalTopic.allCases) { topic in
                            Button("\(topic.emoji) \(topic.title)") { begin(topic.starter) }
                        }
                    }
                    .help("Create a goal")
                    Button(showsAllGoals ? "Hide paused and done" : "Show paused and done",
                           systemImage: showsAllGoals ? "eye.fill" : "eye") { showsAllGoals.toggle() }
                        .help(showsAllGoals ? "Hide paused and done" : "Show paused and done")
                case .space(let space):
                    QuietSpaceMenu(space: space, spaces: spaces) { begin(space.askPrompt) }
                default: EmptyView()
                }
            }
            .tint(nil)
        }
        if destination == .chat {
            // One item, never disabled (QuietMacToolbar): a Mac's toolbar
            // leaves a button that came up dimmed that way, and taking it
            // out and in again blinks at every message. It draws its own
            // circle: the toolbar's is as wide as the glyph makes it.
            if #available(iOS 26, *) {
                ToolbarItem(placement: .topBarTrailing) { roundCall }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) { call }
            }
        }
        // A work's chat belongs to the one under it.
        if !isInWork {
            ToolbarItem(placement: .topBarTrailing) { newChatButton.help("New Chat").tint(nil) }
        }
        // The face is a button's shape already.
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarTrailing) { faceButton }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { faceButton }
        }
    }

    /// With this bot, or with another from its arrow.
    @ViewBuilder
    private var newChatButton: some View {
        if model.sidebar.agents.count > 1 {
            Menu("New Chat", systemImage: "square.and.pencil") {
                QuietMenuItems {
                    Section("New chat with") { QuietMacNewChatItems(agents: model.sidebar.agents, compose: compose) }
                }
            } primaryAction: {
                compose(nil)
            }
        } else {
            Button("New Chat", systemImage: "square.and.pencil") { compose(nil) }
        }
    }

    /// Whose page it opens, rather than a panel's outline.
    private var faceButton: some View {
        Button { showsAgent.toggle() } label: {
            QuietAgentPicture(identity: facts.agent, diameter: 34)
        }
        .buttonStyle(.plain)
        .help(showsAgent ? "Hide \(model.sidebar.agentName)" : "Show \(model.sidebar.agentName)")
        .accessibilityLabel(Text(verbatim: model.sidebar.agentName))
    }

    private var call: some View { V2VoiceButton(context: .conversation, style: .toolbar).tint(nil) }

    @available(iOS 26, *)
    private var roundCall: some View { call.buttonStyle(QuietMacRoundButtonStyle()) }

    // MARK: Going places

    private var sidebarActions: QuietSidebar.Actions {
        .init(
            open: open,
            openMainChat: openMainChat,
            openChat: openChat,
            togglePin: { id in appState.quietListedSession(id).map(appState.toggleSessionPinned) },
            delete: { id in chatPendingDeletion = appState.quietListedSession(id) },
            settings: { QuietMacWindow.settings.open(with: openWindow) },
            search: { isSearching = true },
            compose: compose,
            switchAgent: { switchAgent($0) },
            newAgent: { sheet = .newAgent }
        )
    }

    private var menuActions: QuietMacActions {
        .init(
            place: destination, agents: model.sidebar.agents, showsAgent: showsAgent,
            canGoBack: canGoBack,
            open: { $0 == .chat ? openMainChat() : open($0) }, compose: compose, switchAgent: { switchAgent($0) },
            takesNewAgents: model.sidebar.takesNewAgents, newAgent: { sheet = .newAgent },
            toggleAgent: { showsAgent.toggle() }, search: { isSearching = true }, goBack: goBack
        )
    }

    private func open(_ next: QuietDestination) {
        hasLanded = true
        QuietComingChat.shared.landed()
        backTo = nil
        QuietPlaceGuard.shared.went(to: next, in: appState, shell: shell)
        destination = next
    }

    private var isInWork: Bool { destination == .chat && !trail.stops.isEmpty }
    private var canGoBack: Bool { isInWork || (destination != .chat && backTo != nil) }

    private func goBack() {
        if destination == .chat { trail.goBack(to: trail.stops.count - 1, in: appState) } else { open(backTo ?? .chat) }
    }

    private func compose(_ agent: String?) {
        trail.clear()
        open(.chat)
        if let agent { appState.startNewChat(inProfile: agent) } else { appState.startNewChat() }
    }

    private func switchAgent(_ agent: String, greets: Bool = false) {
        trail.clear()
        open(.chat)
        appState.quietSwitchAgent(to: agent, greets: greets)
    }

    /// A new side chat with these words waiting in the composer.
    private func begin(_ words: String) {
        trail.clear()
        Task { await appState.quietStartChat(words, showChat: { open(.chat) }) }
    }

    private func openMainChat() {
        trail.clear()
        open(.chat)
        model.show(.main)
        appState.openQuietMainChat()
    }

    private func openChat(_ id: String) {
        trail.clear()
        open(.chat)
        model.show(.side(id))
        if let session = appState.quietListedSession(id) {
            appState.openListedSession(session)
        } else {
            appState.requestOpenSession(id)
        }
    }

    private func follow(_ link: QuietWidgetLink) {
        switch link {
        case .chat: openMainChat()
        case .feed: open(.feed)
        case .ideas: open(.ideas)
        case .goals: open(.goals)
        case .library: open(.library)
        case .space(let id): open(spaces.pinned.first { $0.id == id }.map(QuietDestination.space) ?? .library)
        case .bot(let bot):
            trail.clear()
            open(.chat)
            appState.quietOpenChat(with: bot)
        case .call(let bot): appState.quietCall(bot)
        case .voice(let bot):
            trail.clear()
            open(.chat)
            appState.quietRecord(for: bot)
        case .open: break
        }
    }

    private struct LaunchKey: Equatable {
        let bot: String?
        let phase: Bool
    }

    /// A launch opens on the main chat, unless a notification, a link or a
    /// call already has somewhere to go.
    private func landOnMainChat() {
        guard !hasLanded, appState.quietMainBot != nil || appState.botModePhase == .gatewayUnsupported else { return }
        hasLanded = true
        // Hermes is back after the launch: the chat on screen stays.
        if QuietComingChat.shared.endedBeforeTheBotsCame() { return }
        // A shortcut's or a widget's chat can be open by now.
        guard !appState.hasPendingExplicitNavigation, !appState.isOpeningNotificationSession, appState.settingsDismissRequest == 0,
              !appState.isVoiceCallScreenPresented else { return QuietComingChat.shared.landed() }
        // The side chat upstream brought back stays out of sight until the
        // main chat is in its place (`QuietComingChat.isLanding`).
        if appState.quietMainChatIsOpen || appState.quietMainBot == nil {
            QuietComingChat.shared.landed()
        } else {
            QuietComingChat.shared.landsSoon { [appState] in appState.quietOpenIsUnderWay }
        }
        appState.openQuietMainChat()
        #if DEBUG
        if let place = QuietUITestFixture.place {
            QuietPlaceGuard.shared.went(to: place, in: appState, shell: shell)
            destination = place
        }
        if QuietUITestFixture.walksAgentPages { showsAgent = true }
        if QuietUITestFixture.picksSideChat {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if let chat = model.sidebar.sideChats.last { openChat(chat.id) }
            }
        }
        if QuietUITestFixture.scrollsUp { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { QuietMacTestViews.scrollChatUp() } }
        if QuietUITestFixture.settingsPage != nil { QuietMacWindow.settings.open(with: openWindow) }
        #endif
    }
}
#endif
