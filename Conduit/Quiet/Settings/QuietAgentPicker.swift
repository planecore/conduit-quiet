import SwiftUI

/// Every bot, to move all of Quiet to another.
struct QuietAgentPicker: View {
    let pick: (String) -> Void

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            ForEach(appState.quietAgents) { agent in
                Button { pick(agent.id) } label: {
                    HStack(spacing: 14) {
                        QuietAgentFace(identity: appState.quietIdentity(of: agent.id), diameter: 40).accessibilityHidden(true)
                        Text(verbatim: agent.title)
                        Spacer(minLength: 0)
                        if agent.isUnread {
                            Circle().fill(QuietTheme.accent).frame(width: 8, height: 8).accessibilityLabel(Text("Unread"))
                        }
                        if agent.isCurrent {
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
        }
        .quietFormBackground()
        .navigationTitle("Change bot")
        .navigationBarTitleDisplayMode(.inline)
    }
}
