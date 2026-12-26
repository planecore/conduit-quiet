import SwiftUI

/// The sidebar, the same in the drawer and beside the content.
struct QuietSidebar: View {
    let content: QuietSidebarContent
    let destination: QuietDestination
    /// The sidebar is on screen: its list keeps itself current only then.
    let isShown: Bool
    /// Moves the name up into an empty navigation bar.
    var lift: CGFloat = 0
    let actions: Actions
    @ObservedObject var spaces: QuietSpaces

    struct Actions {
        var open: (QuietDestination) -> Void
        var openMainChat: () -> Void
        var openChat: (String) -> Void
        var togglePin: (String) -> Void
        var delete: (String) -> Void
        var settings: () -> Void
        var search: () -> Void
        /// With this agent, or the current one.
        var compose: (String?) -> Void
        var switchAgent: (String) -> Void
        var newAgent: () -> Void
    }

    @EnvironmentObject private var appState: AppState
    /// The bottom bar stands on the composer's line.
    @Environment(\.quietComposerFoot) private var foot

    var body: some View {
        List {
            Group {
                header("Tabs")
                ForEach(QuietTab.allCases) { tab in
                    row(isSelected: isSelected(tab)) {
                        tab == .chat ? actions.openMainChat() : actions.open(QuietDestination(tab))
                    } label: {
                        rowLabel(Text(tab.title), symbol: tab.symbol,
                                 isUnread: tab == .chat && content.mainChatIsUnread)
                    }
                }
                divider
                header("More")
                ForEach(spaces.pinned) { space in
                    row(isSelected: destination == .space(space)) { actions.open(.space(space)) } label: {
                        spaceLabel(space)
                    }
                    .contextMenu {
                        QuietMenuItems {
                            Button("Unpin", systemImage: "pin.slash") { spaces.toggle(space) }
                        }
                    }
                }
                .onMove { spaces.move(from: $0, to: $1) }
                row(isSelected: destination == .library) { actions.open(.library) } label: {
                    rowLabel(Text("Library"), symbol: "books.vertical")
                }
                row(isSelected: destination == .connectors) { actions.open(.connectors) } label: {
                    rowLabel(Text("Connectors"), symbol: "powerplug.portrait")
                }
                if !content.sideChats.isEmpty {
                    divider
                    header("Side chats")
                    ForEach(content.sideChats) { chat in sideChat(chat) }
                }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .refreshable { await appState.loadSessions(forceRefresh: true) }
        .safeAreaInset(edge: .top, spacing: 0) { title }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .background(QuietTheme.background)
        .task(id: isShown) {
            // Not while it is still sliding in.
            guard isShown, (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
            await appState.runChatListPolling()
        }
    }

    // MARK: Rows

    private func isSelected(_ tab: QuietTab) -> Bool {
        guard destination == QuietDestination(tab) else { return false }
        return tab != .chat || content.mainChatIsOpen
    }

    private func sideChat(_ chat: QuietSidebarContent.SideChat) -> some View {
        row(isSelected: destination == .chat && chat.isOpen) {
            actions.openChat(chat.id)
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: chat.title)
                    .font(.body)
                    .foregroundStyle(QuietTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if chat.isPinned {
                    Image(systemName: "pin")
                        .font(.footnote)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .accessibilityLabel(Text("Pinned"))
                }
                if chat.isUnread { unreadDot }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            deleteButton(chat)
            pinButton(chat).tint(QuietTheme.accent)
        }
        .contextMenu {
            QuietMenuItems {
                pinButton(chat)
                deleteButton(chat)
            }
        }
    }

    private func pinButton(_ chat: QuietSidebarContent.SideChat) -> some View {
        Button { actions.togglePin(chat.id) } label: {
            Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
        }
    }

    private func deleteButton(_ chat: QuietSidebarContent.SideChat) -> some View {
        Button(role: .destructive) { actions.delete(chat.id) } label: {
            Label("Delete", systemImage: "trash")
        }
        // The sidebar's own tint would take the place of the system's red.
        .tint(.red)
    }

    private func row(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> some View
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            label()
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background {
                    if isSelected { Capsule().fill(QuietTheme.selection) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func rowLabel(_ title: Text, symbol: String, isUnread: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .symbolVariant(.none)
                .font(.system(size: 20, weight: .medium))
                .frame(width: 26)
                .accessibilityHidden(true)
            title.font(.body.weight(.medium))
            Spacer(minLength: 0)
            if isUnread { unreadDot }
        }
        .foregroundStyle(QuietTheme.textPrimary)
    }

    private func spaceLabel(_ space: QuietSpace) -> some View {
        HStack(spacing: 14) {
            QuietSpaceIcon(space: space)
            Text(verbatim: space.name).font(.body.weight(.medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(QuietTheme.textPrimary)
    }

    private var unreadDot: some View {
        Circle()
            .fill(QuietTheme.accent)
            .frame(width: 8, height: 8)
            .accessibilityLabel(Text("Unread"))
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .textCase(.uppercase)
            .font(.footnote.weight(.semibold))
            .tracking(0.5)
            .foregroundStyle(QuietTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private var divider: some View {
        Rectangle()
            .fill(QuietTheme.separator)
            .frame(height: 1)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .accessibilityHidden(true)
    }

    // MARK: Bars the list scrolls under

    /// The agent's name, the way to the others and to a new one.
    @ViewBuilder
    private var name: some View {
        let name = Text(verbatim: content.agentName).font(.title2.bold()).lineLimit(1)
        if content.agents.isEmpty, !content.takesNewAgents {
            name.accessibilityAddTraits(.isHeader)
        } else {
            Menu {
                QuietMenuItems {
                    if !content.agents.isEmpty {
                        Picker("Bot", selection: Binding(
                            get: { content.agents.first(where: \.isCurrent)?.id },
                            set: { if let id = $0 { actions.switchAgent(id) } }
                        )) {
                            ForEach(content.agents) { agent in
                                Label {
                                    Text(verbatim: agent.title)
                                } icon: {
                                    if agent.isUnread { Image(systemName: "circle.fill").accessibilityLabel(Text("Unread")) }
                                }
                                .tag(Optional(agent.id))
                            }
                        }
                    }
                    if content.takesNewAgents {
                        Button("New bot", systemImage: "plus", action: actions.newAgent)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    name
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(QuietTheme.textSecondary)
                        .accessibilityHidden(true)
                    if content.agents.contains(where: { $0.isUnread && !$0.isCurrent }) { unreadDot }
                }
                .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .accessibilityHint(Text("Switches bots or makes a new one"))
        }
    }

    private var title: some View {
        name
            .foregroundStyle(QuietTheme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            // An iPad's clock stands right above the name.
            .padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 16 : 4 + lift)
            .padding(.bottom, 18)
            .background { QuietScrollFade(edge: .top) }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            barButton("Settings", symbol: "gearshape", action: actions.settings)
            Button(action: actions.search) {
                Text("Search")
                    .lineLimit(1)
                    .font(.body)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: QuietTheme.controlDiameter, alignment: .leading)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .quietGlass(in: Capsule())
            compose
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, foot)
        .background { QuietScrollFade(edge: .bottom) }
    }

    /// A new chat with the agent in use; held, with any of them.
    @ViewBuilder
    private var compose: some View {
        if content.agents.isEmpty {
            barButton("New side chat", symbol: "square.and.pencil") { actions.compose(nil) }
        } else {
            Menu {
                QuietMenuItems {
                    Section("New chat with") {
                        ForEach(content.agents) { agent in
                            Button { actions.compose(agent.id) } label: { Text(verbatim: agent.title) }
                        }
                    }
                }
            } label: {
                QuietRailCircle { Image(systemName: "square.and.pencil") }
            } primaryAction: {
                actions.compose(nil)
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
            .accessibilityLabel(Text("New side chat"))
        }
    }

    private func barButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            QuietRailCircle { Image(systemName: symbol) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

/// Fades rows out into the flat background under a floating bar.
struct QuietScrollFade: View {
    let edge: VerticalEdge

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: QuietTheme.background, location: 0),
                .init(color: QuietTheme.background, location: 0.7),
                .init(color: QuietTheme.background.opacity(0), location: 1)
            ],
            startPoint: edge == .top ? .top : .bottom,
            endPoint: edge == .top ? .bottom : .top
        )
        .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
