import SwiftUI

/// Every bot, to move all of Quiet to another. The page stays: the
/// checkmark moves, and the chat under it changes.
struct QuietAgentPicker: View {
    /// Once another one is in use.
    var changed: () -> Void = {}

    @EnvironmentObject private var appState: AppState
    @State private var moving: String?
    @State private var failure: String?
    /// The list can be empty for a moment while Hermes changes over.
    @State private var kept: [QuietSidebarContent.Agent] = []

    private var agents: [QuietSidebarContent.Agent] {
        let agents = appState.quietAgents
        return agents.isEmpty ? kept : agents
    }

    var body: some View {
        Form {
            Section {
                ForEach(agents) { row($0) }
            } footer: {
                if let failure { Text(verbatim: failure).foregroundStyle(QuietTheme.negative) }
            }
        }
        .disabled(moving != nil)
        .quietFormBackground()
        .navigationTitle("Change bot")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: appState.quietAgents, initial: true) { _, agents in
            if !agents.isEmpty { kept = agents }
        }
    }

    private func row(_ agent: QuietSidebarContent.Agent) -> some View {
        Button { move(to: agent) } label: {
            HStack(spacing: 14) {
                QuietAgentFace(identity: appState.quietIdentity(of: agent.id), diameter: 40).accessibilityHidden(true)
                Text(verbatim: agent.title)
                Spacer(minLength: 0)
                if agent.isUnread {
                    Circle().fill(QuietTheme.accent).frame(width: 8, height: 8).accessibilityLabel(Text("Unread"))
                }
                if moving == agent.id {
                    ProgressView()
                } else if agent.isCurrent, moving == nil {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(QuietTheme.accent)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(QuietTheme.textPrimary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(agent.isCurrent ? .isSelected : [])
    }

    private func move(to agent: QuietSidebarContent.Agent) {
        guard moving == nil, !agent.isCurrent else { return }
        Haptics.selection()
        moving = agent.id
        failure = nil
        Task {
            failure = await appState.quietMove(to: agent.id)
            moving = nil
            if failure == nil { changed() }
        }
    }
}
