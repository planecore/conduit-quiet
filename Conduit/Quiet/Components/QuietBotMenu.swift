import SwiftUI

/// The bots to go to and the way to a new one, wherever a bot's face or name
/// has a menu.
struct QuietBotSwitcher {
    var agents: [QuietSidebarContent.Agent]
    var switchAgent: (String) -> Void
    /// Nil while Hermes can't take one.
    var newAgent: (() -> Void)?

    /// There is somewhere else to go.
    var isUseful: Bool { agents.count > 1 || newAgent != nil }
}

/// The same when it offers the same: the shell makes the actions anew each
/// time it is drawn, and they do the same thing. Without this every drawing
/// of the shell is a new environment to all the views under it, the open
/// chat's rows included.
extension QuietBotSwitcher: Equatable {
    static func == (old: QuietBotSwitcher, new: QuietBotSwitcher) -> Bool {
        old.agents == new.agents && (old.newAgent == nil) == (new.newAgent == nil)
    }
}

extension EnvironmentValues {
    /// What holding the bot's picture offers.
    @Entry var quietBots: QuietBotSwitcher?
}

/// The bots, with a tick at the one in use.
struct QuietBotItems: View {
    let bots: QuietBotSwitcher
    /// Over the bots, where nothing else says what picking one does.
    var header: LocalizedStringKey?

    var body: some View {
        QuietMenuItems {
            if bots.agents.isEmpty {
                EmptyView()
            } else if let header {
                Section(header) { rows }
            } else {
                Section { rows }
            }
            if let newAgent = bots.newAgent {
                Button("New bot", systemImage: "plus", action: newAgent)
            }
        }
    }

    /// Not an inline picker: a menu drops the title of the section around it.
    private var rows: some View {
        ForEach(bots.agents) { agent in
            Toggle(isOn: Binding(get: { agent.isCurrent }, set: { _ in
                if !agent.isCurrent { bots.switchAgent(agent.id) }
            })) {
                Label {
                    Text(verbatim: agent.title)
                } icon: {
                    // Small and in the accent, as the dot is everywhere
                    // else: left to the menu it was a large black disc.
                    if agent.isUnread {
                        Image(systemName: "circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(QuietTheme.accent)
                            .imageScale(.small)
                            .font(.system(size: 8))
                            .accessibilityLabel(Text("Unread"))
                    }
                }
            }
        }
    }
}

/// A bot's picture as a button: a tap does its own thing, and holding it
/// offers the other bots.
struct QuietBotButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    @Environment(\.quietBots) private var bots

    var body: some View {
        if let bots, bots.isUseful {
            Menu { QuietBotItems(bots: bots, header: "Chat with") } label: { label } primaryAction: { action() }
                .menuOrder(.fixed)
        } else {
            Button(action: action) { label }
        }
    }
}
