import SwiftUI

/// The calm shell: sidebar, content and rail. It stands where upstream's
/// V2Shell does and takes over what that shell does for AppState.
struct QuietRootView: View {
    private var appState: AppState { .quiet }
    @State private var seen: Facts?
    private var facts: Facts { seen ?? Facts(appState) }

    /// What the shell itself reads of AppState (`quietReads`).
    private struct Facts: Equatable {
        let takesDrops: Bool
        let mainBot: String?
        let gatewayIsUnsupported: Bool
        let isConnected: Bool
        let session: String?
        let isRouted: Bool

        @MainActor init(_ appState: AppState) {
            takesDrops = ComposerBar.takesAttachments(composerIsEnabled: appState.composerIsEnabled,
                                                      composerWaitsForResync: appState.composerWaitsForResync)
                && !appState.chatScreenAwaitsAnotherChat
            mainBot = appState.quietMainBot?.name
            gatewayIsUnsupported = appState.botModePhase == .gatewayUnsupported
            isConnected = appState.isConnected
            session = appState.quietChatOnScreenID
            isRouted = appState.quietRouteIsUnderWay
        }
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = QuietShellModel()
    @ObservedObject private var trail = QuietChatTrail.shared
    @ObservedObject private var requests = QuietPlaceRequests.shared

    @State private var destination = QuietDestination.chat
    /// This shell, to the guard that keeps each one's page (`QuietPlaces`).
    @State private var shell = UUID()
    /// The tab a page without one of its own opens over (regular iPhone).
    @State private var lastTab = QuietTab.chat
    /// Held, not read here: this view would draw everything again for it.
    @State private var drawer = QuietDrawer()
    @State private var sheet: Sheet?
    @State private var chatPendingDeletion: SessionSummary?
    /// The launch has settled on a chat, or the person picked something.
    @State private var hasLanded = false
    @State private var browserIsOpen = false
    /// The app on screen was opened by a link in the chat.
    @State private var returnsToChat = false
    @State private var isFoldable = false
    @State private var leadingBar: CGFloat = 0
    /// Held, not observed: only the pages redraw when these change.
    @State private var feed = QuietFeedModel()
    @State private var ideas = QuietIdeasModel()
    @State private var apps = QuietAppsModel()
    @State private var spaces = QuietSpaces()
    @State private var widgets = QuietWidgetFeeding()
    @State private var showsAllGoals = false
    /// The middle of the sidebar button in the Duo's strip.
    @State private var stripButton: CGPoint?
    /// False while the strip, short of room, has that button in its menu.
    @State private var stripHasButton = false
    /// Where the page's own two buttons start in a strip too short for iOS's
    /// three, over a keyboard. Nil: iOS stands them there.
    @State private var stripPairTop: CGFloat?
    @SceneStorage("quiet.sidebarIsHidden") private var sidebarIsHidden = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Sheet: Identifiable {
        case agent, newAgent, search, settings, feedPrompt, feeds
        case upstreamSettings(ConduitAppLink.SettingsLink)

        var id: String {
            switch self {
            case .agent: "agent"
            case .newAgent: "newAgent"
            case .search: "search"
            case .settings: "settings"
            case .feedPrompt: "feedPrompt"
            case .feeds: "feeds"
            case .upstreamSettings(let link): "upstream-\(link)"
            }
        }
    }

    /// A chat picked in the menu, opening behind the slide.
    @State private var comingChat: Task<Void, Never>?
    /// Nearly the whole slide: any earlier and the opening stalls it midway.
    private static let slideHeadStart: Duration = .milliseconds(200)
    private var motion: Animation { QuietTheme.motion(reduceMotion: reduceMotion) }

    /// Nothing covers the open chat. The drawer only moves it aside: a part
    /// of it stays in sight, and telling the app otherwise draws all of it.
    private var chatIsVisible: Bool { destination == .chat }

    #if DEBUG
    /// The drawer meter's way to have the shell drawn again (QuietDrawerMeter).
    @State private var meterRedraws = 0
    #endif

    var body: some View {
        #if DEBUG
        let _ = meterRedraws
        #endif
        GeometryReader { proxy in
            let layout = QuietLayout(
                size: proxy.size,
                insets: proxy.safeAreaInsets,
                isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                isFoldable: isFoldable,
                leadingBar: leadingBar
            )
            Group {
                if layout.usesTabBar {
                    drawerStack(layout, window: proxy) { tabs(layout, window: proxy) }
                } else {
                    NavigationStack {
                        drawerStack(layout, window: proxy) { columns(layout, window: proxy) }
                            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { leadingBar = $0 }
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbarBackground(.hidden, for: .navigationBar)
                            .toolbar(layout.isDuo ? .visible : .hidden, for: .navigationBar)
                            .toolbar { stripButtons(layout) }
                            .modifier(QuietChatPush(depth: 0, isEnabled: layout.isDuo && !layout.isOpen && destination == .chat) { depth in
                                pushedChat(layout, window: proxy, depth: depth)
                            })
                    }
                }
            }
            .tint(QuietTheme.textPrimary)
            .overlay { stripDot(layout) }
            .overlay { stripPair(layout) }
            .modifier(QuietWatchesStrip(
                buttonY: layout.isInStrip ? stripButton?.y : nil, hasButton: stripHasButton, pairTop: $stripPairTop
            ))
            .overlay(alignment: .topTrailing) {
                if !layout.isDuo, !layout.usesTabBar {
                    railButtons(layout)
                        .padding(.top, 12)
                        .padding(.trailing, layout.railTrailing)
                }
            }
            // Against the screen itself, down in the home indicator's margin.
            .overlay {
                if !layout.isDuo, !layout.usesTabBar {
                    Color.clear
                        .overlay(alignment: .bottomTrailing) { tabRail(layout, proxy: proxy) }
                        .ignoresSafeArea()
                }
            }
            .onChange(of: layout.strip != nil, initial: true) { _, hasStrip in
                if hasStrip { isFoldable = true }
            }
            .onChange(of: layout.isOpen) { _, isOpen in
                if isOpen { drawer.close() }
            }
            // Out of the strip there is no button for the dot to stand on.
            // Cleared here, not as the button goes: the button that takes
            // its place can report first, and the old one wiped its place.
            .onChange(of: layout.isInStrip) { _, isInStrip in
                if !isInStrip { stripButton = nil }
            }
        }
        .onChange(of: destination) { _, next in
            if let tab = next.tab { lastTab = tab }
        }
        .background(QuietTheme.background.ignoresSafeArea())
        .tint(QuietTheme.accent)
        .modifier(QuietShellDuties(
            shell: shell,
            chatIsVisible: chatIsVisible,
            botsHaveNews: model.sidebar.agents.contains { $0.isUnread && !$0.isCurrent },
            showChat: showChat,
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
        .task(id: QuietReadAhead.Key(model.sidebar, isReady: facts.isConnected && scenePhase == .active)) {
            await QuietReadAhead.shared.read(model.sidebar.sideChats, in: appState)
        }
        .modifier(QuietKeepsChatList(chats: model.sidebar.sideChats.map(\.id), isConnected: facts.isConnected))
        .onAppear {
            QuietKeyboard.shared.listen()
            // A new shell is on its own page, whatever the last one was on.
            QuietPlaceGuard.shared.appeared(shell, at: destination)
            QuietComingChat.shared.launched()
            model.follow(appState)
            widgets.follow(appState, feed: feed, spaces: spaces)
            #if DEBUG
            QuietSampleActivity.show()
            #endif
        }
        .onChange(of: requests.link, initial: true) { _, link in
            guard let link else { return }
            requests.link = nil
            // Conduit as it was left.
            guard link != .open else { return }
            sheet = nil
            browserIsOpen = false
            follow(link)
        }
        .onChange(of: requests.answer, initial: true) { _, answer in
            // The bot's page takes it from there.
            guard answer != nil else { return }
            browserIsOpen = false
            if drawer.isOut { setDrawer(open: false) }
            sheet = .agent
        }
        .onChange(of: requests.space) { _, space in
            guard let space else { return }
            requests.space = nil
            sheet = nil
            browserIsOpen = false
            let wasInChat = destination == .chat
            open(.space(space))
            returnsToChat = wasInChat
        }
        #if DEBUG
        .task {
            // The other tabs' pages stay behind the chat once seen.
            if QuietDrawerMeter.tours {
                for place in [QuietDestination.feed, .ideas, .goals, .chat] {
                    try? await Task.sleep(for: .seconds(1))
                    open(place)
                }
            }
            await QuietDrawerMeter.shared.run(publish: { appState.objectWillChange.send() }, redraw: { meterRedraws += 1 }) {
                setDrawer(open: !drawer.isOpen)
            }
        }
        .task { await QuietJumpMeter.shared.run(appState) }
        .task {
            guard QuietUITestFixture.opensWork, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            trail.stepIntoSample()
        }
        .task { await QuietStreamSample.shared.run(appState) }
        #endif
        .onChange(of: facts.session) { _, id in
            trail.chatChanged(to: id)
            QuietComingChat.shared.arrived()
            // The name over the page, without waiting for the next reading.
            model.read()
            // A chat opened from outside, such as a notification.
            if drawer.isOpen { setDrawer(open: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await appState.quietRefreshEveryone() }
        }
        // Beside the chat's own target, which wins over it: a file let go
        // on any other page goes to the chat's composer too.
        .attachmentDropTarget(isEnabled: facts.takesDrops) { files in
            showChat()
            appState.dropIntoComposer(files)
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .agent: QuietAgentPage()
            case .newAgent: QuietNewAgent { switchAgent(to: $0, greets: $1) }
            case .search: QuietSearchSheet(chats: model.sidebar.sideChats, open: openChat)
            case .settings:
                QuietSettingsSheet(channels: model.sidebar.channels) { chat in
                    open(.chat)
                    appState.openListedSession(chat)
                } meetAgent: {
                    switchAgent(to: $0, greets: $1)
                } changedAgent: {
                    trail.clear()
                    open(.chat)
                }
            case .feedPrompt: QuietFeedPromptEditor(model: feed.digest)
            case .feeds: QuietFeedsSheet { self.sheet = nil }
            case .upstreamSettings(let link): QuietUpstreamSettings(link: link)
            }
        }
        .environment(\.quietBrowserIsOpen, $browserIsOpen)
        .environment(\.quietBots, .init(
            agents: model.sidebar.agents, switchAgent: { switchAgent(to: $0) },
            newAgent: model.sidebar.takesNewAgents ? { sheet = .newAgent } : nil
        ))
        .fullScreenCover(isPresented: $browserIsOpen) {
            if let base = QuietBrowserAddress.base() {
                let sizer = QuietSampleSizer.sizer(base) ?? appState.quietBrowserSizer
                QuietBrowserPage(base: base, agentName: model.sidebar.agentName, sizer: sizer)
            }
        }
        .confirmationDialog(
            "Delete this chat?",
            isPresented: Binding(get: { chatPendingDeletion != nil }, set: { if !$0 { chatPendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: chatPendingDeletion
        ) { chat in
            Button("Delete", role: .destructive) {
                Task { _ = await appState.deleteSession(chat) }
            }
        } message: { chat in
            Text(verbatim: chat.title)
        }
    }

    // MARK: Columns

    /// The sidebar in its drawer, and `content` on the card that slides off it.
    private func drawerStack(
        _ layout: QuietLayout,
        window: GeometryProxy,
        @ViewBuilder content: () -> some View
    ) -> some View {
        let foot = layout.usesTabBar || layout.isUpright
            ? QuietComposerMetrics.tabBarMargin
            : QuietComposerMetrics.composerFoot(safeArea: window.safeAreaInsets.bottom)
        return QuietDrawerStack(
            drawer: drawer, width: layout.drawerWidth, isOff: layout.isOpen, pagesSlide: layout.pagesSlide,
            leadingStrip: layout.leadingStrip, motion: motion,
            sidebar: { isShown in
                // Up beside the clock: the bar's buttons are the page's.
                sidebar(isShown: isShown, lift: layout.isUpright ? QuietAvatarHeader.navigationBarLift : 0)
            },
            content: content().overlay(alignment: .topLeading) {
                // Its toolbar can't slide: this one leaves with the page.
                if layout.isUpright, drawer.isOut {
                    sidebarButton(layout)
                        .padding(.leading, 20)
                        .offset(y: QuietAvatarHeader.uprightLift - 2)
                }
            }
        )
        .environment(\.quietComposerFoot, foot)
        .modifier(QuietDrawerSwipe(
            drawer: drawer, width: layout.drawerWidth,
            // A page pushed on a tab leaves by the same swipe.
            isEnabled: !layout.isOpen && !(layout.usesTabBar && destination.tab == nil),
            motion: motion
        ))
        .animation(motion, value: sidebarIsHidden)
    }

    private func columns(_ layout: QuietLayout, window: GeometryProxy) -> some View {
        let showsSidebar = layout.isOpen && !sidebarIsHidden
        let sidebarWidth = showsSidebar ? layout.sidebarWidth : 0
        return ZStack(alignment: .leading) {
            // The same view in every pose, so folding keeps the chat,
            // its draft and its scroll position.
            Group {
                if layout.isDuo {
                    duoTabs(layout, leading: sidebarWidth)
                } else {
                    page.padding(.leading, sidebarWidth)
                }
            }
            .safeAreaPadding(.trailing, layout.railInset)
            .modifier(shellContext(layout, window: window, leadingInset: showsSidebar ? 0 : window.safeAreaInsets.leading))
            if showsSidebar {
                sidebar(isShown: true)
                    .frame(width: layout.sidebarWidth)
                    .background(QuietTheme.background.ignoresSafeArea())
                    .overlay(alignment: .trailing) {
                        QuietTheme.separator.frame(width: 1).ignoresSafeArea()
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
    }

    private func shellContext(_ layout: QuietLayout, window: GeometryProxy, leadingInset: CGFloat) -> QuietShellContext {
        QuietShellContext(
            insets: WindowSideInsets(
                leading: leadingInset,
                trailing: window.safeAreaInsets.trailing + layout.railInset
            ),
            shell: V2ShellContext(values: .init(
                isTabActive: chatIsVisible,
                hasStatusStrip: layout.strip != nil,
                statusStripIsTrailing: layout.strip?.edge == .trailing
            ))
        )
    }

    // MARK: Duo

    /// The pages under the system's tab bar, which iOS stands in the strip.
    /// A tab view keeps the chat mounted, so folding and changing tabs keep
    /// its draft and its scroll position. It always spans the window, with the
    /// pages making room for the sidebar: iOS drops the tab bar from the strip
    /// when the tab view changes width.
    private func duoTabs(_ layout: QuietLayout, leading: CGFloat) -> some View {
        let (isUpright, isOpen) = (layout.isUpright, layout.isOpen)
        return TabView(selection: tabSelection) {
            ForEach(QuietTab.allCases) { tab in
                Tab(value: tab) {
                    let covers = destination.tab == nil && tab == lastTab
                    ZStack {
                        Group {
                            if tab == .chat {
                                QuietChatStep(depth: 0, slides: isOpen) {
                                    QuietChatPage(model: model, showAgent: { sheet = .agent },
                                                  lift: isUpright ? QuietAvatarHeader.uprightLift : 4)
                                }
                            } else {
                                underHeader(QuietDestination(tab), lift: isUpright ? QuietAvatarHeader.uprightLift : 4)
                            }
                        }
                        .opacity(covers ? 0 : 1)
                        .allowsHitTesting(!covers)
                        .accessibilityHidden(covers)
                        // A place with no tab of its own stands over the tab
                        // it was opened from, without the tab bar.
                        if covers { otherPage(destination) }
                    }
                    .padding(.leading, leading)
                    .modifier(QuietPageSlide(drawer: drawer, width: layout.pagesSlide ? layout.drawerWidth : nil, motion: motion))
                    .background(QuietTheme.background.ignoresSafeArea())
                    .toolbarVisibility(covers ? .hidden : .automatic, for: .tabBar)
                } label: {
                    tabLabel(tab)
                }
            }
        }
    }

    private var tabSelection: Binding<QuietTab> {
        Binding(get: { destination.tab ?? lastTab }, set: select)
    }

    private func tabLabel(_ tab: QuietTab) -> some View {
        Label { Text(verbatim: "") } icon: {
            Image(systemName: tab.symbol).fontWeight(.medium).environment(\.symbolVariants, .none)
        }
        .accessibilityLabel(Text(tab.title))
    }

    // MARK: Regular iPhone

    /// The system's tab bar and navigation bars, nothing drawn by hand.
    private func tabs(_ layout: QuietLayout, window: GeometryProxy) -> some View {
        TabView(selection: tabSelection) {
            ForEach(QuietTab.allCases) { tab in
                Tab(value: tab) {
                    NavigationStack {
                        tabRoot(tab)
                            // Opened as the left of two apps on a Duo. A
                            // sensor's margin beside it is narrower.
                            .onGeometryChange(for: Bool.self) { QuietLayout.isStrip($0.safeAreaInsets.leading) } action: {
                                if $0 { isFoldable = true }
                            }
                            .background(QuietTheme.background.ignoresSafeArea())
                            .toolbar { tabButtons(tab, layout: layout) }
                            .modifier(QuietChatPush(depth: 0, isEnabled: tab == .chat) { depth in
                                pushedChat(layout, window: window, depth: depth)
                            })
                            .navigationDestination(item: pushed(on: tab)) { place in
                                otherPage(place)
                                    .background(QuietTheme.background.ignoresSafeArea())
                                    .environment(\.quietUsesNavigationTitles, true)
                                    .navigationBarTitleDisplayMode(place.isSpace ? .inline : .automatic)
                                    // As on a Duo: a place with no tab of its own stands without
                                    // the tab bar. With it, the Library showed Feed lit.
                                    .toolbarVisibility(.hidden, for: .tabBar)
                                    .toolbar { spaceToolbar(place) }
                            }
                    }
                } label: {
                    tabLabel(tab)
                }
            }
        }
        .modifier(shellContext(layout, window: window, leadingInset: window.safeAreaInsets.leading))
    }

    @ViewBuilder
    private func tabRoot(_ tab: QuietTab) -> some View {
        if tab == .chat {
            QuietChatStep(depth: 0, slides: false) {
                QuietChatPage(model: model, showAgent: { sheet = .agent },
                              lift: QuietAvatarHeader.navigationBarLift)
            }
            .navigationBarTitleDisplayMode(.inline)
        } else {
            otherPage(QuietDestination(tab))
                .navigationBarTitleDisplayMode(.inline)
                .modifier(QuietTopBar {
                    QuietAvatarHeader(model: model, showAgent: { sheet = .agent }, isOverChat: false)
                        .padding(.top, QuietAvatarHeader.navigationBarLift)
                        // The page's title starts beside the name.
                        .padding(.bottom, typeSize.isAccessibilitySize ? 8 : -44)
                        .frame(maxWidth: .infinity)
                })
        }
    }

    @ToolbarContentBuilder
    private func tabButtons(_ tab: QuietTab, layout: QuietLayout) -> some ToolbarContent {
        sidebarItem(layout, placement: .topBarLeading)
        faceTarget
        if tab == .chat {
            ToolbarItem(placement: .topBarTrailing) { V2VoiceButton(context: .conversation, style: .toolbar) }
            ToolbarItem(placement: .topBarTrailing) { newChatButton }
        } else if tab == .feed || tab == .goals {
            ToolbarItem(placement: .topBarTrailing) { contextButton(QuietDestination(tab)) }
        }
    }

    /// The bot's face stands in the navigation bar's row, and the bar takes
    /// the touches there: a tap on the face went to the bar, which scrolled
    /// the chat to its top. This is the face's button for the part of it
    /// inside the bar, with nothing of its own to see.
    @ToolbarContentBuilder
    private var faceTarget: some ToolbarContent {
        let target = QuietBotButton(action: { sheet = .agent }) {
            Color.clear.frame(width: 72, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
        if #available(iOS 26, *) {
            ToolbarItem(placement: .principal) { target }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) { target }
        }
    }

    @ToolbarContentBuilder
    private func spaceToolbar(_ place: QuietDestination) -> some ToolbarContent {
        if place.isSpace {
            ToolbarItemGroup(placement: .topBarTrailing) {
                contextButton(place)
                agentButton(diameter: 30)
            }
        }
    }

    /// The one control a page has of its own.
    @ViewBuilder
    private func contextButton(_ place: QuietDestination) -> some View {
        switch place {
        case .feed:
            Menu("Feed", systemImage: "slider.horizontal.3") {
                QuietMenuItems {
                    Button("Feed prompt", systemImage: "text.cursor") { sheet = .feedPrompt }
                    Button("Feeds", systemImage: "tray.full") { sheet = .feeds }
                }
            }
        case .goals:
            Menu("More", systemImage: "ellipsis") {
                QuietMenuItems {
                    Menu("Create a goal", systemImage: "plus") {
                        ForEach(QuietGoalTopic.allCases) { topic in
                            Button("\(topic.emoji) \(topic.title)") { begin(topic.starter) }
                        }
                    }
                    Toggle("Show paused and done", systemImage: "eye", isOn: $showsAllGoals)
                }
            }
        case .space(let space):
            QuietSpaceMenu(space: space, spaces: spaces) { begin(space.askPrompt) }
        default: EmptyView()
        }
    }

    /// The way back to the agent from a page that has no face at its top.
    private func agentButton(diameter: CGFloat) -> some View {
        QuietBotButton(action: openMainChat) {
            QuietAgentPicture(identity: model.identity, diameter: diameter).background {
                QuietBarMenuEntry(title: String(localized: "Main chat"), symbol: "message", action: openMainChat)
            }
        }
        .accessibilityLabel(Text("Main chat"))
    }

    /// Back to the chat whose link led here, else to the agent.
    @ViewBuilder
    private func wayBack(diameter: CGFloat) -> some View {
        if returnsToChat {
            Button("Back", systemImage: "chevron.backward", action: showChat).labelStyle(.iconOnly)
        } else {
            agentButton(diameter: diameter)
        }
    }

    /// The chat's tab comes back to the chat that was open. Tapped again
    /// there, it goes to the main one.
    private func select(_ tab: QuietTab) {
        if tab != .chat { open(QuietDestination(tab)) } else if destination == .chat { openMainChat() } else { showChat() }
    }

    /// A place with no tab of its own, pushed over the tab it was opened from.
    private func pushed(on tab: QuietTab) -> Binding<QuietDestination?> {
        Binding(
            get: { destination.tab == nil && lastTab == tab ? destination : nil },
            set: {
                guard $0 == nil, destination.tab == nil else { return }
                QuietPlaceGuard.shared.went(to: QuietDestination(tab), in: appState, shell: shell)
                destination = QuietDestination(tab)
            }
        )
    }

    @ViewBuilder
    private var page: some View {
        ZStack {
            // Kept mounted under every other page: its transcript is the
            // most expensive thing here to build again.
            QuietChatStep(depth: 0, slides: true) {
                QuietChatPage(model: model, showAgent: { sheet = .agent })
            }
                .opacity(destination == .chat ? 1 : 0)
                .allowsHitTesting(destination == .chat)
                .accessibilityHidden(destination != .chat)
            if destination.tab == nil { otherPage(destination) } else { underHeader(destination) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A tab's page with the agent's face over it, as over the chat.
    @ViewBuilder
    private func underHeader(_ place: QuietDestination, lift: CGFloat = 4) -> some View {
        if place != .chat {
            otherPage(place)
                .modifier(QuietTopBar {
                    QuietAvatarHeader(model: model, showAgent: { sheet = .agent }, isOverChat: false)
                        .padding(.top, lift)
                        .padding(.bottom, 4)
                        .frame(maxWidth: .infinity)
                })
        }
    }

    /// Every page but the chat.
    @ViewBuilder
    private func otherPage(_ place: QuietDestination) -> some View {
        switch place {
        case .chat: EmptyView()
        // Each a tab's page, kept behind the others once seen, and the same
        // whenever the shell is drawn again (their `==`): only what they
        // follow themselves draws them.
        case .feed: QuietFeedPage(model: feed, editPrompt: { sheet = .feedPrompt }, showChat: showChat).equatable()
        case .ideas: QuietIdeasPage(model: ideas, showChat: showChat).equatable()
        case .goals:
            QuietGoalsPage(showsAll: $showsAllGoals, start: { begin($0.starter) }, showChat: showChat).equatable()
        case .library:
            QuietLibraryPage(apps: apps, spaces: spaces, open: { open(.space($0)) }, showChat: showChat,
                             addSite: { open(.connectors) })
        case .connectors: QuietConnectorsPage()
        case .space(let space): QuietSpacePage(space: space, spaces: spaces, apps: apps)
        }
    }

    /// A work's chat over the chat it was opened from, with the system's
    /// own Back and swipe.
    private func pushedChat(_ layout: QuietLayout, window: GeometryProxy, depth: Int) -> some View {
        QuietChatStep(depth: depth, slides: false) {
            QuietChatPage(model: model, showAgent: { sheet = .agent },
                          lift: layout.usesTabBar ? QuietAvatarHeader.navigationBarLift
                              : layout.isUpright ? QuietAvatarHeader.uprightLift : 4)
        }
        .environment(\.quietComposerFoot, QuietComposerMetrics.composerFoot(safeArea: window.safeAreaInsets.bottom))
        .modifier(shellContext(layout, window: window, leadingInset: window.safeAreaInsets.leading))
        .background(QuietTheme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { V2VoiceButton(context: .conversation, style: .toolbar) }
        }
    }

    /// Back, where the chat's own column slides.
    private var backButton: some View {
        Button("Back", systemImage: "chevron.backward") { trail.goBack(to: trail.stops.count - 1, in: appState) }
            .labelStyle(.iconOnly)
    }

    // MARK: Rail

    /// On a Duo iOS stands toolbar items in the strip beside the clock by
    /// itself, in both poses, each in its own glass. The cover's strip is
    /// short: over a keyboard, with a Live Activity in it, there is room for
    /// two. iOS folds them all into one menu then, and did so with two
    /// buttons as well: so there the page stands its own (`stripPair`).
    @ToolbarContentBuilder
    private func stripButtons(_ layout: QuietLayout) -> some ToolbarContent {
        if layout.isDuo, !(layout.isUpright && drawer.isOut), !hasStripPair(layout) {
            sidebarItem(layout, placement: layout.isUpright ? .topBarLeading : .topBarTrailing)
            // Held upright the face stands in the bar's row, as on a phone.
            if layout.isUpright { faceTarget }
            if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
            if destination == .chat {
                if layout.isOpen, !trail.stops.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        backButton
                    }
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    V2VoiceButton(context: .conversation, style: .toolbar).modifier(QuietDimsBesideDrawer(drawer: drawer))
                }
                if trail.stops.isEmpty {
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                    ToolbarItem(placement: .topBarTrailing) { newChatButton.modifier(QuietDimsBesideDrawer(drawer: drawer)) }
                }
            } else if destination.hasContextButton {
                ToolbarItem(placement: .topBarTrailing) {
                    contextButton(destination).modifier(QuietDimsBesideDrawer(drawer: drawer))
                }
                if destination.isSpace {
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                    ToolbarItem(placement: .topBarTrailing) {
                        wayBack(diameter: 32).modifier(QuietDimsBesideDrawer(drawer: drawer))
                    }
                }
            }
        }
    }

    private func railButtons(_ layout: QuietLayout) -> some View {
        VStack(spacing: QuietTheme.controlGap) {
            sidebarButton(layout)
            if destination == .chat {
                if layout.isOpen, !trail.stops.isEmpty { QuietRailCircle { backButton } }
                QuietRailCircle { V2VoiceButton(context: .conversation, style: .capsule) }
                if trail.stops.isEmpty { QuietRailCircle { newChatButton } }
            } else if destination.hasContextButton {
                QuietRailCircle { contextButton(destination) }
                if destination.isSpace { QuietRailCircle { wayBack(diameter: 34) } }
            }
        }
        .buttonStyle(.plain)
    }

    private func hasStripPair(_ layout: QuietLayout) -> Bool {
        layout.isInStrip && destination == .chat && trail.stops.isEmpty && stripPairTop != nil && stripButton != nil
    }

    /// The sidebar's button and one for the rest, where iOS's own stand.
    @ViewBuilder
    private func stripPair(_ layout: QuietLayout) -> some View {
        if hasStripPair(layout), let stripPairTop, let stripButton {
            GeometryReader { page in
                let origin = page.frame(in: .global).origin
                VStack(spacing: QuietTheme.controlGap) {
                    sidebarButton(layout)
                    QuietRailCircle { moreButton }.modifier(QuietDimsBesideDrawer(drawer: drawer))
                }
                .buttonStyle(.plain)
                .position(x: stripButton.x - origin.x, y: stripPairTop + QuietWatchesStrip.pairHeight / 2 - origin.y)
            }
            .ignoresSafeArea()
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    /// The short strip's second button, for what has no room beside it.
    private var moreButton: some View {
        Menu("More", systemImage: "ellipsis") {
            QuietMenuItems {
                V2VoiceButton(context: .conversation, style: .toolbar)
                newChatButton
            }
        }
        .menuOrder(.fixed)
    }

    /// Not over a work's chat, which belongs to the one under it.
    private var newChatButton: some View {
        QuietNewChatButton(agents: model.sidebar.agents, compose: compose).labelStyle(.iconOnly)
    }

    /// The Duo's strip only takes buttons with the system's glass, so the dot
    /// is laid over that one (`stripDot`). Elsewhere the button has its own.
    @ToolbarContentBuilder
    private func sidebarItem(_ layout: QuietLayout, placement: ToolbarItemPlacement) -> some ToolbarContent {
        let diameter = layout.isDuo ? QuietTheme.controlDiameter : 44
        if layout.isInStrip {
            ToolbarItem(placement: placement) {
                sidebarButton(layout, diameter: nil)
                    .onGeometryChange(for: CGPoint.self) {
                        let frame = $0.frame(in: .global)
                        return CGPoint(x: frame.midX, y: frame.midY)
                    } action: { if layout.strip?.holds($0, in: layout.width) ?? true { stripButton = $0 } }
            }
            // The way to everything else: the last to leave a short strip.
            .quietStaysInBar()
        } else if #available(iOS 26, *) {
            ToolbarItem(placement: placement) { sidebarButton(layout, diameter: diameter) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { sidebarButton(layout, diameter: diameter) }
        }
    }

    @ViewBuilder
    private func stripDot(_ layout: QuietLayout) -> some View {
        let isUnderPushedChat = destination == .chat && !layout.isOpen && !trail.stops.isEmpty
        if layout.isInStrip, model.sidebar.hasUnread, !isUnderPushedChat, stripHasButton, !hasStripPair(layout), let stripButton {
            GeometryReader { page in
                let origin = page.frame(in: .global).origin
                let rim = QuietUnreadDot.offset(diameter: QuietTheme.controlDiameter)
                QuietUnreadDot()
                    .position(x: stripButton.x - origin.x + rim.width, y: stripButton.y - origin.y + rim.height)
            }
            .ignoresSafeArea()
            .environment(\.layoutDirection, .leftToRight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func sidebarButton(_ layout: QuietLayout, diameter: CGFloat? = QuietTheme.controlDiameter) -> some View {
        QuietSidebarButton(
            isUnread: model.sidebar.hasUnread,
            diameter: diameter,
            isShown: { layout.isOpen ? !sidebarIsHidden : drawer.isOpen },
            isInBar: { if stripHasButton != $0 { stripHasButton = $0 } }
        ) {
            if layout.isOpen {
                sidebarIsHidden.toggle()
            } else {
                setDrawer(open: !drawer.isOpen)
            }
        }
    }

    private func tabRail(_ layout: QuietLayout, proxy: GeometryProxy) -> some View {
        QuietTabRail(selected: destination.tab, select: select)
        // Down to the composer's foot, past the home indicator's margin.
        .padding(.bottom, QuietComposerMetrics.railFoot(safeArea: proxy.safeAreaInsets.bottom))
        .padding(.trailing, layout.railTrailing)
        .modifier(QuietDimsBesideDrawer(drawer: drawer))
    }

    // MARK: Drawer

    private func setDrawer(open: Bool) {
        // The field lets go of the keyboard for good: kept, it came back up
        // as the menu closed on another chat, and went down again.
        if open {
            QuietComingChat.shared.dropKeyboardAsk()
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        drawer.set(open: open, motion)
    }

    // MARK: Going places

    private func open(_ next: QuietDestination) {
        hasLanded = true
        QuietComingChat.shared.landed()
        returnsToChat = false
        // A chat picked in the menu a moment ago isn't opened over this.
        comingChat?.cancel()
        QuietPlaceGuard.shared.went(to: next, in: appState, shell: shell)
        withAnimation(motion) { destination = next }
        if drawer.isOut { setDrawer(open: false) }
    }

    private func showChat() { open(.chat) }

    /// A new side chat with these words waiting in the composer.
    private func begin(_ words: String) {
        trail.clear()
        Task { await appState.quietStartChat(words, showChat: showChat) }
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

    /// Closes the menu, then opens the chat: the opening keeps the main
    /// thread busy, and the menu would stand still under the finger until
    /// it was through.
    private func leaveMenu(to chat: QuietChatPick, then opening: @escaping @MainActor () -> Void) {
        QuietComingChat.shared.dropKeyboardAsk()
        comingChat?.cancel()
        trail.clear()
        let slides = drawer.isOut
        open(.chat)
        guard slides else { return opening() }
        // The one left isn't uncovered as the menu goes, and the name over
        // the page is the new one's from the start.
        if model.sidebar.openChat != chat {
            QuietComingChat.shared.begin()
            model.show(chat)
        }
        comingChat = Task {
            try? await Task.sleep(for: Self.slideHeadStart)
            if !Task.isCancelled { opening() }
        }
    }

    private func openMainChat() {
        leaveMenu(to: .main) {
            model.show(.main)
            appState.openQuietMainChat()
        }
    }

    private func openChat(_ id: String) {
        leaveMenu(to: .side(id)) {
            model.show(.side(id))
            if let session = appState.quietListedSession(id) {
                appState.openListedSession(session)
            } else {
                appState.requestOpenSession(id)
            }
        }
    }

    private func compose(_ agent: String?) {
        comingChat?.cancel()
        // The chat left goes at the tap, not when Hermes has the new one.
        QuietComingChat.shared.askKeyboard(over: appState.activeSessionId) { [appState] in
            (appState.quietNewChatIsUnderWay, appState.activeSessionId)
        }
        // A new chat already has nothing to take away, and stays in sight.
        if appState.activeSessionId != nil, !appState.messages.isEmpty {
            QuietComingChat.shared.begin(new: true)
        } else {
            QuietComingChat.shared.arrived()
        }
        trail.clear()
        open(.chat)
        if let agent { appState.startNewChat(inProfile: agent) } else { appState.startNewChat() }
        // Upstream started nothing, and says so nowhere.
        if !appState.quietNewChatIsUnderWay { QuietComingChat.shared.startEnded(chat: appState.activeSessionId) }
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
        #endif
    }

    private func sidebar(isShown: Bool, lift: CGFloat = 0) -> some View {
        QuietSidebar(
            content: model.sidebar,
            destination: destination,
            isShown: isShown,
            lift: lift,
            actions: .init(
                open: open,
                openMainChat: openMainChat,
                openChat: openChat,
                togglePin: { id in appState.quietListedSession(id).map(appState.toggleSessionPinned) },
                delete: { id in chatPendingDeletion = appState.quietListedSession(id) },
                settings: { sheet = .settings },
                search: { sheet = .search },
                compose: compose,
                switchAgent: { switchAgent(to: $0) },
                newAgent: { sheet = .newAgent }
            ),
            spaces: spaces
        )
        .equatable()
    }

    private func switchAgent(to agent: String, greets: Bool = false) {
        trail.clear()
        let slides = drawer.isOut
        open(.chat)
        appState.quietSwitchAgent(to: agent, greets: greets, after: slides ? Self.slideTime : .zero)
    }

    /// As long as the menu takes to slide away.
    private static let slideTime: Duration = .milliseconds(320)
}

/// What upstream's chat reads about the shell around it.
private struct QuietShellContext: ViewModifier {
    let insets: WindowSideInsets
    let shell: V2ShellContext

    func body(content: Content) -> some View {
        content
            .environment(\.windowSideInsets, insets)
            .environment(\.v2Shell, shell)
    }
}
