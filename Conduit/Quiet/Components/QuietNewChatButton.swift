import SwiftUI

/// A new chat with the bot in use; held, with any of them.
struct QuietNewChatButton: View {
    let agents: [QuietSidebarContent.Agent]
    let compose: (String?) -> Void

    var body: some View {
        if agents.count > 1 {
            Menu("New chat", systemImage: "square.and.pencil") {
                QuietMenuItems {
                    Section("New chat with") {
                        ForEach(agents) { agent in
                            Button { compose(agent.id) } label: { Text(verbatim: agent.title) }
                        }
                    }
                }
            } primaryAction: {
                compose(nil)
            }
            .menuOrder(.fixed)
        } else {
            Button("New chat", systemImage: "square.and.pencil") { compose(nil) }
        }
    }
}
