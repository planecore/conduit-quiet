import SwiftUI

/// The sidebar, the same in the drawer and beside the content.
struct QuietSidebar: View {
    let content: QuietSidebarContent
    let destination: QuietDestination
    /// The sidebar is on screen: its list keeps itself current only then.
    let isShown: Bool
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
        var compose: () -> Void
        var createSpace: () -> Void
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
                        Button("Unpin", systemImage: "pin.slash") { spaces.toggle(space) }
                    }
                }
                .onMove { spaces.move(from: $0, to: $1) }
                row(isSelected: destination == .library) { actions.open(.library) } label: {
                    rowLabel(Text("Library"), symbol: "books.vertical")
                }
                row(isSelected: destination == .connectors) { actions.open(.connectors) } label: {
                    rowLabel(Text("Connectors"), symbol: "powerplug.portrait")
                }
                row(isSelected: false, action: actions.createSpace) {
                    rowLabel(Text("Create a space"), symbol: "plus.square", isQuiet: true)
                }
                if !content.channels.isEmpty {
                    divider
                    header("Channels")
                    ForEach(content.channels) { channel in
                        row(isSelected: destination == .channel(channel.source)) {
                            actions.open(.channel(channel.source))
                        } label: {
                            rowLabel(Text(verbatim: channel.source.label), symbol: channel.source.iconName,
                                     isUnread: channel.isUnread)
                        }
                    }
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
            guard isShown else { return }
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
            pinButton(chat)
            deleteButton(chat)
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

    private func rowLabel(_ title: Text, symbol: String, isUnread: Bool = false, isQuiet: Bool = false) -> some View {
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
        .foregroundStyle(isQuiet ? QuietTheme.textSecondary : QuietTheme.textPrimary)
    }

    private func spaceLabel(_ space: QuietSpace) -> some View {
        HStack(spacing: 14) {
            Group {
                if let emoji = space.emoji {
                    Text(verbatim: emoji).font(.system(size: 20))
                } else {
                    Image(systemName: space.symbol).font(.system(size: 20, weight: .medium))
                }
            }
            .frame(width: 26)
            .accessibilityHidden(true)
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

    private var title: some View {
        Text(verbatim: content.agentName)
            .font(.title2.bold())
            .foregroundStyle(QuietTheme.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            // An iPad's clock stands right above the name.
            .padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 16 : 4)
            .padding(.bottom, 18)
            .background { QuietScrollFade(edge: .top) }
            .accessibilityAddTraits(.isHeader)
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
            barButton("New side chat", symbol: "square.and.pencil", action: actions.compose)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, foot)
        .background { QuietScrollFade(edge: .bottom) }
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
