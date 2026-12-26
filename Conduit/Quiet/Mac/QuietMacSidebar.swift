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
        Group {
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
        }
        .searchable(text: $query, isPresented: $isSearching, placement: .sidebar, prompt: Text("Search"))
        .safeAreaInset(edge: .bottom, spacing: 0) { agent }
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

    private var list: some View {
        List(selection: selection) {
            Section {
                ForEach(QuietTab.allCases) { tab in
                    Label { Text(tab.title) } icon: { QuietMacIcon(symbol: tab.symbol) }
                        .badge(tab == .chat && content.mainChatIsUnread ? Text(verbatim: "●") : nil)
                        .tag(Row.place(QuietDestination(tab)))
                }
            }
            Section {
                Label { Text("Library") } icon: { QuietMacIcon(symbol: "books.vertical") }.tag(Row.place(.library))
                Label { Text("Connectors") } icon: { QuietMacIcon(symbol: "powerplug.portrait") }.tag(Row.place(.connectors))
            }
            if !spaces.pinned.isEmpty {
                Section("Spaces") {
                    ForEach(spaces.pinned) { space in
                        Label { Text(verbatim: space.name) } icon: { QuietSpaceIcon(space: space) }
                            .tag(Row.place(.space(space)))
                            .contextMenu { QuietMenuItems { Button("Unpin", systemImage: "pin.slash") { spaces.toggle(space) } } }
                    }
                    .onMove { spaces.move(from: $0, to: $1) }
                }
            }
            if !content.sideChats.isEmpty {
                Section("Side chats") {
                    ForEach(content.sideChats) { chat in sideChat(chat) }
                }
            }
        }
        .quietMacSourceList()
    }

    private func sideChat(_ chat: QuietSidebarContent.SideChat) -> some View {
        Label {
            Text(verbatim: chat.title).lineLimit(1).fontWeight(chat.isUnread ? .semibold : nil)
        } icon: {
            QuietMacIcon(symbol: chat.isPinned ? "pin" : "bubble.left")
        }
        .badge(chat.isUnread ? Text(verbatim: "●") : nil)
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
        .padding(.bottom, 8)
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
            ForEach(agents) { agent in Text(verbatim: agent.title).tag(Optional(agent.id)) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}
#endif
