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

    /// For its actions only: nothing drawn here reads it.
    private var appState: AppState { .quiet }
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
                                 isUnread: content.isUnread(tab))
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
        // The keyboard is the chat's: beside it, on an open Duo, it pushed
        // Settings and Search up over the list's rows.
        .ignoresSafeArea(.keyboard, edges: .bottom)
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

    /// Grows with the text beside it.
    @ScaledMetric(relativeTo: .body) private var iconSize = QuietSidebarIcon.usual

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
                .font(.system(size: QuietSidebarIcon.size(scaled: iconSize), weight: .medium))
                .frame(width: QuietSidebarIcon.width(scaled: iconSize))
                .accessibilityHidden(true)
            // One line, a little smaller where large text needs it: a name
            // of one word was cut in two ("Connec-tors").
            title.font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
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
                QuietBotItems(bots: .init(agents: content.agents, switchAgent: actions.switchAgent,
                                          newAgent: content.takesNewAgents ? actions.newAgent : nil))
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
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    Text("Search").lineLimit(1)
                }
                .font(.body)
                .foregroundStyle(QuietTheme.textSecondary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: QuietTheme.controlDiameter, alignment: .leading)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .quietGlass(in: Capsule())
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

/// The same when it shows the same. Its actions are the shell's own, made
/// anew each time the shell is drawn, and do the same thing: comparing them
/// would draw the whole list again with the shell.
extension QuietSidebar: @MainActor Equatable {
    static func == (old: QuietSidebar, new: QuietSidebar) -> Bool {
        old.content == new.content && old.destination == new.destination && old.isShown == new.isShown
            && old.lift == new.lift && old.spaces === new.spaces
    }
}

/// A sidebar icon beside large text: it grows with the words, to a point
/// that leaves them room.
enum QuietSidebarIcon {
    static let usual: CGFloat = 20
    static func size(scaled: CGFloat) -> CGFloat { min(max(scaled, 16), 30) }
    static func width(scaled: CGFloat) -> CGFloat { size(scaled: scaled) * 1.3 }
}
