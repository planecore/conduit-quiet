import SwiftUI

/// The calm shell: sidebar, content and rail. It stands where upstream's
/// V2Shell does and takes over what that shell does for AppState.
struct QuietRootView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var model = QuietShellModel()
    @ObservedObject private var trail = QuietChatTrail.shared

    @State private var destination = QuietDestination.chat
    /// The tab a page without one of its own opens over (regular iPhone).
    @State private var lastTab = QuietTab.chat
    @State private var drawerIsOpen = false
    /// How far the drawer is out while a finger moves it.
    @State private var drawerDrag: CGFloat?
    @State private var sheet: Sheet?
    @State private var chatPendingDeletion: SessionSummary?
    /// The launch has settled on a chat, or the person picked something.
    @State private var hasLanded = false
    @State private var browserIsOpen = false
    @State private var isFoldable = false
    /// Held, not observed: only the pages redraw when these change.
    @State private var feed = QuietFeedModel()
    @State private var ideas = QuietIdeasModel()
    @State private var apps = QuietAppsModel()
    @State private var spaces = QuietSpaces()
    @State private var showsAllGoals = false
    @SceneStorage("quiet.sidebarIsHidden") private var sidebarIsHidden = false

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Sheet: Identifiable {
        case activity, search, settings, feedPrompt
        case upstreamSettings(ConduitAppLink.SettingsLink)

        var id: String {
            switch self {
            case .activity: "activity"
            case .search: "search"
            case .settings: "settings"
            case .feedPrompt: "feedPrompt"
            case .upstreamSettings(let link): "upstream-\(link)"
            }
        }
    }

    private var motion: Animation { QuietTheme.motion(reduceMotion: reduceMotion) }

    /// Nothing covers the open chat.
    private var chatIsVisible: Bool { destination == .chat && !drawerIsOpen }

    var body: some View {
        GeometryReader { proxy in
            let layout = QuietLayout(
                size: proxy.size,
                insets: proxy.safeAreaInsets,
                isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                isFoldable: isFoldable
            )
            Group {
                if layout.usesTabBar {
                    drawerStack(layout, window: proxy) { tabs(layout, window: proxy) }
                } else {
                    NavigationStack {
                        drawerStack(layout, window: proxy) { columns(layout, window: proxy) }
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbarBackground(.hidden, for: .navigationBar)
                            .toolbar(layout.isDuo ? .visible : .hidden, for: .navigationBar)
                            .toolbar { stripButtons(layout) }
                            .modifier(QuietChatPush(depth: 0, isEnabled: layout.isDuo && !layout.isOpen) { depth in
                                pushedChat(layout, window: proxy, depth: depth)
                            })
                    }
                }
            }
            .tint(QuietTheme.textPrimary)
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
                if isOpen { closeDrawer() }
            }
        }
        .onChange(of: destination) { _, next in
            if let tab = next.tab { lastTab = tab }
        }
        .background(QuietTheme.background.ignoresSafeArea())
        .tint(QuietTheme.accent)
        .modifier(QuietShellDuties(
            chatIsVisible: chatIsVisible,
            showChat: showChat,
            openSettings: { sheet = .upstreamSettings($0) },
            openHome: { open($0) }
        ))
        .task(id: LaunchKey(bot: appState.quietMainBot?.name, phase: appState.botModePhase == .gatewayUnsupported)) {
            landOnMainChat()
        }
        .onAppear { model.follow(appState) }
        .onChange(of: appState.activeSessionId) { _, id in trail.chatChanged(to: id) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await appState.quietRefreshEveryone() }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .activity: QuietActivitySheet()
            case .search: QuietSearchSheet(chats: model.sidebar.sideChats, open: openChat)
            case .settings:
                QuietSettingsSheet(channels: model.sidebar.channels) { chat in
                    open(.chat)
                    appState.openListedSession(chat)
                }
            case .feedPrompt: QuietFeedPromptEditor(model: feed.digest)
            case .upstreamSettings(let link): QuietUpstreamSettings(link: link)
            }
        }
        .environment(\.quietBrowserIsOpen, $browserIsOpen)
        .fullScreenCover(isPresented: $browserIsOpen) {
            if let base = QuietBrowserAddress.base() {
                QuietBrowserPage(base: base, agentName: model.sidebar.agentName)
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
        let offset = layout.isOpen ? 0 : drawerDrag ?? (drawerIsOpen ? layout.drawerWidth : 0)
        let progress = layout.isOpen ? 0 : offset / layout.drawerWidth
        let radius = QuietTheme.cardRadius * min(1, progress * 4)
        let foot = layout.usesTabBar || layout.isUpright
            ? QuietComposerMetrics.tabBarMargin
            : QuietComposerMetrics.composerFoot(safeArea: window.safeAreaInsets.bottom)
        return ZStack(alignment: .leading) {
            if !layout.isOpen {
                // Up beside the clock: the bar's buttons are the page's.
                sidebar(isShown: drawerIsOut, lift: layout.isUpright ? QuietAvatarHeader.navigationBarLift : 0)
                    .frame(width: layout.drawerWidth)
                    .allowsHitTesting(drawerIsOpen)
                    .accessibilityHidden(!drawerIsOpen)
            }
            content()
            .overlay(alignment: .topLeading) {
                // Its toolbar can't slide: this one leaves with the page.
                if layout.isUpright, drawerIsOut {
                    QuietRailCircle { sidebarButton(layout) }
                        .buttonStyle(.plain)
                        .padding(.leading, 20)
                        .offset(y: QuietAvatarHeader.uprightLift - 2)
                }
            }
            // Every page paints its own background, corners included.
            .clipShape(QuietCardShape(radius: radius, insets: window.safeAreaInsets))
            .background { cardBackground(radius: radius, progress: progress) }
            .overlay { dim(radius: radius, progress: progress) }
            // The slide moves only the drawing: touches would still land
            // where the page was, over the drawer's list.
            .allowsHitTesting(!drawerIsOpen)
            .accessibilityHidden(drawerIsOpen)
            .modifier(QuietSlide(x: offset * (layoutDirection == .rightToLeft ? -1 : 1)).ignoredByLayout())
            if drawerIsOpen, !layout.isOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { setDrawer(open: false) }
                    .gesture(closeDrag(width: layout.drawerWidth))
                    .padding(.leading, layout.drawerWidth)
                    .ignoresSafeArea(edges: [.vertical, .trailing])
                    .accessibilityHidden(true)
            }
        }
        .environment(\.quietComposerFoot, foot)
        .gesture(QuietEdgePan(
            isRightToLeft: layoutDirection == .rightToLeft,
            // A page pushed on a tab leaves by the same swipe.
            isEnabled: !layout.isOpen && !drawerIsOpen && !(layout.usesTabBar && destination.tab == nil),
            onChange: { edgePan($0, width: layout.drawerWidth) }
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
                    duoTabs(leading: sidebarWidth, isUpright: layout.isUpright, isOpen: layout.isOpen)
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
    private func duoTabs(leading: CGFloat, isUpright: Bool, isOpen: Bool) -> some View {
        TabView(selection: tabSelection) {
            ForEach(QuietTab.allCases) { tab in
                Tab(value: tab) {
                    let covers = destination.tab == nil && tab == lastTab
                    ZStack {
                        Group {
                            if tab == .chat {
                                QuietChatStep(depth: 0, slides: isOpen) {
                                    QuietChatPage(header: model.header, showActivity: { sheet = .activity },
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
                    .background(QuietTheme.background.ignoresSafeArea())
                    // The drawer lists the same tabs.
                    .toolbarVisibility(covers || (drawerIsOpen && !isUpright) ? .hidden : .automatic, for: .tabBar)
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
                                    .toolbarVisibility(place.isSpace ? .hidden : .automatic, for: .tabBar)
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
                QuietChatPage(header: model.header, showActivity: { sheet = .activity },
                              lift: QuietAvatarHeader.navigationBarLift)
            }
            .navigationBarTitleDisplayMode(.inline)
        } else {
            otherPage(QuietDestination(tab))
                .navigationBarTitleDisplayMode(.inline)
                .modifier(QuietTopBar {
                    QuietAvatarHeader(header: model.header, showActivity: { sheet = .activity })
                        .padding(.top, QuietAvatarHeader.navigationBarLift)
                        // The page's title starts beside the name.
                        .padding(.bottom, typeSize.isAccessibilitySize ? 8 : -44)
                        .frame(maxWidth: .infinity)
                })
        }
    }

    @ToolbarContentBuilder
    private func tabButtons(_ tab: QuietTab, layout: QuietLayout) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { sidebarButton(layout) }
        if tab == .chat {
            ToolbarItemGroup(placement: .topBarTrailing) {
                QuietActivityButton { sheet = .activity }
                V2VoiceButton(context: .conversation, style: .toolbar)
            }
        } else if tab == .feed || tab == .goals {
            ToolbarItem(placement: .topBarTrailing) { contextButton(QuietDestination(tab)) }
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
            Button("Feed prompt", systemImage: "slider.horizontal.3") { sheet = .feedPrompt }
        case .goals:
            Menu("More", systemImage: "ellipsis") {
                Menu("Create a goal", systemImage: "plus") {
                    ForEach(QuietGoalTopic.allCases) { topic in
                        Button("\(topic.emoji) \(topic.title)") { begin(topic.starter) }
                    }
                }
                Toggle("Show paused and done", systemImage: "eye", isOn: $showsAllGoals)
            }
        case .space(let space):
            QuietSpaceMenu(space: space, spaces: spaces) { begin(space.askPrompt) }
        default: EmptyView()
        }
    }

    /// The way back to the agent from a page that has no face at its top.
    private func agentButton(diameter: CGFloat) -> some View {
        Button(action: openMainChat) {
            QuietAgentPicture(identity: model.header.identity, diameter: diameter)
        }
        .accessibilityLabel(Text("Main chat"))
    }

    private func select(_ tab: QuietTab) {
        if tab == .chat { openMainChat() } else { open(QuietDestination(tab)) }
    }

    /// A place with no tab of its own, pushed over the tab it was opened from.
    private func pushed(on tab: QuietTab) -> Binding<QuietDestination?> {
        Binding(
            get: { destination.tab == nil && lastTab == tab ? destination : nil },
            set: { if $0 == nil, destination.tab == nil { destination = QuietDestination(tab) } }
        )
    }

    /// The moved content reads as a sheet lying over the drawer: opaque,
    /// rounded and with the shell's only shadow.
    private func cardBackground(radius: CGFloat, progress: CGFloat) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .continuous)
            .fill(QuietTheme.background)
            .shadow(color: .black.opacity(progress > 0 ? 0.12 : 0), radius: 18, x: -4)
            .ignoresSafeArea()
    }

    @ViewBuilder
    private func dim(radius: CGFloat, progress: CGFloat) -> some View {
        if progress > 0 {
            UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .continuous)
                .fill(QuietTheme.background.opacity(0.5 * min(1, progress)))
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var page: some View {
        ZStack {
            // Kept mounted under every other page: its transcript is the
            // most expensive thing here to build again.
            QuietChatStep(depth: 0, slides: true) {
                QuietChatPage(header: model.header, showActivity: { sheet = .activity })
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
                    QuietAvatarHeader(header: model.header, showActivity: { sheet = .activity })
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
        case .feed: QuietFeedPage(model: feed, editPrompt: { sheet = .feedPrompt }, showChat: showChat)
        case .ideas: QuietIdeasPage(model: ideas, showChat: showChat)
        case .goals:
            QuietGoalsPage(showsAll: $showsAllGoals, start: { begin($0.starter) }, showChat: showChat)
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
            QuietChatPage(header: model.header, showActivity: { sheet = .activity },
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
            ToolbarItem(placement: .topBarTrailing) { QuietActivityButton { sheet = .activity } }
            // Apart in a Duo's strip, as on the chat below.
            if layout.isDuo, #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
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
    /// itself, in both poses.
    @ToolbarContentBuilder
    private func stripButtons(_ layout: QuietLayout) -> some ToolbarContent {
        if layout.isDuo, !(layout.isUpright && drawerIsOut) {
            ToolbarItem(placement: layout.isUpright ? .topBarLeading : .topBarTrailing) { sidebarButton(layout) }
            if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
            if destination == .chat {
                if layout.isOpen, !trail.stops.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { backButton }
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                }
                ToolbarItem(placement: .topBarTrailing) { QuietActivityButton { sheet = .activity } }
                if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                ToolbarItem(placement: .topBarTrailing) {
                    V2VoiceButton(context: .conversation, style: .toolbar)
                }
            } else if destination.hasContextButton {
                ToolbarItem(placement: .topBarTrailing) { contextButton(destination) }
                if destination.isSpace {
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                    ToolbarItem(placement: .topBarTrailing) { agentButton(diameter: 32) }
                }
            }
        }
    }

    private func railButtons(_ layout: QuietLayout) -> some View {
        VStack(spacing: QuietTheme.controlGap) {
            QuietRailCircle { sidebarButton(layout) }
            if destination == .chat {
                if layout.isOpen, !trail.stops.isEmpty { QuietRailCircle { backButton } }
                QuietRailCircle { QuietActivityButton { sheet = .activity } }
                QuietRailCircle { V2VoiceButton(context: .conversation, style: .capsule) }
            } else if destination.hasContextButton {
                QuietRailCircle { contextButton(destination) }
                if destination.isSpace { QuietRailCircle { agentButton(diameter: 34) } }
            }
        }
        .buttonStyle(.plain)
    }

    private func sidebarButton(_ layout: QuietLayout) -> some View {
        QuietSidebarButton(
            isUnread: model.sidebar.hasUnread,
            isShown: layout.isOpen ? !sidebarIsHidden : drawerIsOpen
        ) {
            if layout.isOpen {
                sidebarIsHidden.toggle()
            } else {
                setDrawer(open: !drawerIsOpen)
            }
        }
    }

    private func tabRail(_ layout: QuietLayout, proxy: GeometryProxy) -> some View {
        QuietTabRail(selected: destination.tab, select: select)
        // Down to the composer's foot, past the home indicator's margin.
        .padding(.bottom, QuietComposerMetrics.railFoot(safeArea: proxy.safeAreaInsets.bottom))
        .padding(.trailing, layout.railTrailing)
        // The drawer lists the same tabs.
        .opacity(drawerIsOpen ? 0 : 1)
        .allowsHitTesting(!drawerIsOpen)
        .accessibilityHidden(drawerIsOpen)
    }

    // MARK: Drawer

    private var drawerIsOut: Bool { drawerIsOpen || drawerDrag != nil }

    private func setDrawer(open: Bool) {
        withAnimation(motion) {
            drawerIsOpen = open
            drawerDrag = nil
        }
    }

    private func closeDrawer() {
        drawerIsOpen = false
        drawerDrag = nil
    }

    private func edgePan(_ phase: QuietEdgePan.Phase, width: CGFloat) {
        switch phase {
        case .moved(let distance): drawerDrag = min(width, max(0, distance))
        case .ended(let distance, let velocity):
            setDrawer(open: velocity > 300 || (velocity > -300 && distance > width / 2))
        }
    }

    private func closeDrag(width: CGFloat) -> some Gesture {
        let sign: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        return DragGesture(minimumDistance: 10)
            .onChanged { drawerDrag = min(width, max(0, width + $0.translation.width * sign)) }
            .onEnded { value in
                setDrawer(open: width + value.predictedEndTranslation.width * sign > width / 2)
            }
    }

    // MARK: Going places

    private func open(_ next: QuietDestination) {
        hasLanded = true
        if next != .chat { trail.clear() }
        withAnimation(motion) {
            destination = next
            drawerIsOpen = false
            drawerDrag = nil
        }
    }

    private func showChat() { open(.chat) }

    /// A new side chat with these words waiting in the composer.
    private func begin(_ words: String) {
        trail.clear()
        Task { await appState.quietStartChat(words, showChat: showChat) }
    }

    private func openMainChat() {
        trail.clear()
        open(.chat)
        appState.openQuietMainChat()
    }

    private func openChat(_ id: String) {
        trail.clear()
        open(.chat)
        if let session = appState.quietListedSession(id) {
            appState.openListedSession(session)
        } else {
            appState.requestOpenSession(id)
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
        guard !appState.hasPendingExplicitNavigation, !appState.isOpeningNotificationSession,
              !appState.isVoiceCallScreenPresented else { return }
        appState.openQuietMainChat()
        #if DEBUG
        if let place = QuietUITestFixture.place { destination = place }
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
                compose: { agent in
                    trail.clear()
                    open(.chat)
                    if let agent { appState.startNewChat(inProfile: agent) } else { appState.startNewChat() }
                },
                switchAgent: { agent in
                    trail.clear()
                    open(.chat)
                    appState.quietSwitchAgent(to: agent)
                },
                createSpace: { begin(String(localized: "Build me a page I can open here. It should show ")) }
            ),
            spaces: spaces
        )
    }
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
