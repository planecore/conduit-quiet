#if targetEnvironment(macCatalyst)
import SwiftUI

/// The Mac's source list: places, then side chats, with search at its top.
struct QuietMacSidebar: View {
    enum Row: Hashable {
        case place(QuietDestination)
        case chat(String)
    }

    let content: QuietSidebarContent
    let destination: QuietDestination
    let actions: QuietSidebar.Actions
    @ObservedObject var spaces: QuietSpaces
    let showAgent: () -> Void
    @Binding var query: String
    @Binding var isSearching: Bool

    @EnvironmentObject private var appState: AppState

    var body: some View {
        // The bot stands under the list, not over it: no chat shows behind it,
        // and it needs no color of its own.
        VStack(spacing: 0) {
            if query.isEmpty {
                list
            } else {
                QuietSearchResults(query: query, chats: content.sideChats) { id in
                    actions.openChat(id)
                    query = ""
                    isSearching = false
                }
                .quietMacSourceList()
                .buttonStyle(.plain)
            }
            Divider()
            agent
        }
        .searchable(text: $query, isPresented: $isSearching, placement: .sidebar, prompt: Text("Search"))
        .task { await appState.runChatListPolling() }
    }

    private var selection: Binding<Row?> {
        Binding {
            guard destination == .chat, !content.mainChatIsOpen else { return .place(destination) }
            return content.sideChats.first(where: \.isOpen).map { .chat($0.id) }
        } set: { row in
            switch row {
            case .place(.chat): actions.openMainChat()
            case .place(let place): actions.open(place)
            case .chat(let id): actions.openChat(id)
            case nil: break
            }
        }
    }

    /// One section whose headers are rows: a section's own stand as far apart
    /// as an iPad's.
    private var list: some View {
        List(selection: selection) {
            ForEach(QuietTab.allCases) { tab in
                Label {
                    HStack {
                        Text(tab.title)
                        Spacer(minLength: 0)
                        if content.isUnread(tab) { unreadDot }
                    }
                } icon: {
                    QuietMacIcon(symbol: tab.symbol)
                }
                    .tag(Row.place(QuietDestination(tab)))
            }
            // The apps kept here lead, as on iPhone.
            header("More")
            ForEach(spaces.pinned) { space in
                Label { Text(verbatim: space.name).lineLimit(1) } icon: { QuietMacSpaceIcon(space: space) }
                    .tag(Row.place(.space(space)))
                    .contextMenu { QuietMenuItems { Button("Unpin", systemImage: "pin.slash") { spaces.toggle(space) } } }
            }
            .onMove { spaces.move(from: $0, to: $1) }
            Label { Text("Library") } icon: { QuietMacIcon(symbol: "books.vertical") }.tag(Row.place(.library))
            Label { Text("Connectors") } icon: { QuietMacIcon(symbol: "powerplug.portrait") }.tag(Row.place(.connectors))
            if !content.sideChats.isEmpty {
                header("Side chats")
                ForEach(content.sideChats) { chat in sideChat(chat) }
            }
        }
        .quietMacSourceList()
    }

    private var unreadDot: some View {
        Circle().fill(QuietTheme.accent).frame(width: 7, height: 7).accessibilityLabel(Text("Unread"))
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .bottomLeading)
            .padding(.bottom, 3)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            .selectionDisabled()
            .accessibilityAddTraits(.isHeader)
    }

    /// Its name alone, with a pin on one that is kept, as on iPhone.
    private func sideChat(_ chat: QuietSidebarContent.SideChat) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: chat.title).lineLimit(1).fontWeight(chat.isUnread ? .semibold : nil)
            Spacer(minLength: 0)
            if chat.isPinned {
                Image(systemName: "pin")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Pinned"))
            }
            if chat.isUnread { unreadDot }
        }
        .tag(Row.chat(chat.id))
        .help(Text(verbatim: chat.title))
        .contextMenu {
            QuietMenuItems {
                Button(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin") {
                    actions.togglePin(chat.id)
                }
                Divider()
                Button("Delete…", systemImage: "trash", role: .destructive) { actions.delete(chat.id) }
            }
        }
    }

    /// Who this is, the way to the others, and what belongs to them.
    private var agent: some View {
        Menu {
            QuietMenuItems {
                if !content.agents.isEmpty {
                    QuietMacAgentPicker(agents: content.agents, switchAgent: actions.switchAgent)
                    Divider()
                }
                if content.agents.count > 1 {
                    QuietMacNewChatMenu(agents: content.agents, compose: actions.compose)
                }
                if content.takesNewAgents {
                    Button("New Bot…", systemImage: "plus", action: actions.newAgent)
                    Divider()
                }
                Button("About \(content.agentName)", systemImage: "sidebar.trailing", action: showAgent)
                Button("Settings…", systemImage: "gearshape", action: actions.settings)
            }
        } label: {
            HStack(spacing: 8) {
                QuietAgentFace(identity: appState.quietAgentIdentity, diameter: 26).accessibilityHidden(true)
                Text(verbatim: content.agentName).lineLimit(1)
                Spacer(minLength: 0)
                if content.agents.contains(where: { $0.isUnread && !$0.isCurrent }) {
                    Circle().fill(QuietTheme.accent).frame(width: 7, height: 7)
                        .accessibilityLabel(Text("New messages from another bot"))
                }
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .menuStyle(QuietMacMenuStyle())
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

/// A new chat with any of the bots.
struct QuietMacNewChatMenu: View {
    let agents: [QuietSidebarContent.Agent]
    let compose: (String?) -> Void

    var body: some View {
        Menu("New Chat With", systemImage: "square.and.pencil") { QuietMacNewChatItems(agents: agents, compose: compose) }
    }
}

struct QuietMacNewChatItems: View {
    let agents: [QuietSidebarContent.Agent]
    /// The menu bar names each of its items by its title, and leaves out a
    /// whole menu that repeats one: the Bot menu lists the same bots. An
    /// unseen character keeps these apart.
    var inMenuBar = false
    let compose: (String?) -> Void

    var body: some View {
        ForEach(agents) { agent in
            Button { compose(agent.id) } label: { Text(verbatim: agent.title + (inMenuBar ? "\u{200B}" : "")) }
        }
    }
}

/// The agents, with a tick at the one in use.
struct QuietMacAgentPicker: View {
    let agents: [QuietSidebarContent.Agent]
    let switchAgent: (String) -> Void

    var body: some View {
        Picker("Bot", selection: Binding(
            get: { agents.first(where: \.isCurrent)?.id },
            set: { if let id = $0 { switchAgent(id) } }
        )) {
            ForEach(agents) { agent in
                // Which one the sidebar's dot is about. In the title: a Mac
                // menu leaves the icons of its items out.
                let isMarked = agent.isUnread && !agent.isCurrent
                Text(verbatim: isMarked ? "\(agent.title)  ●" : agent.title)
                    .accessibilityLabel(isMarked ? Text("\(agent.title), unread") : Text(verbatim: agent.title))
                    .tag(Optional(agent.id))
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}
#endif
