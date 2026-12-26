import SwiftUI

/// Puts the Artifacts plugin on Hermes, then hands the agent the rest: its
/// site needs a service and an address only the host can give it.
struct QuietArtifactsSetup: View {
    /// Shows the chat, once a message waits there to be sent.
    let showChat: () -> Void

    @EnvironmentObject private var appState: AppState
    @State private var state: QuietHostPlugin.State?
    @State private var isWorking = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 8) {
            switch state {
            case nil: EmptyView()
            case .missing: install("Install the Artifacts plugin")
            case .off: install("Turn on the Artifacts plugin")
            case .on:
                Button {
                    showChat()
                    appState.prefillComposer(Self.request)
                } label: {
                    Text("Ask \(appState.quietAgentName) to set it up").foregroundStyle(.white)
                }
            }
            if let failure {
                Text(verbatim: failure).font(.footnote).foregroundStyle(QuietTheme.negative)
            }
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(QuietTheme.accent)
        .task(id: appState.isConnected) { await look() }
    }

    static let request = String(localized: """
        The Artifacts plugin (planecore/hermes-plugin-artifacts) is installed. Set up its site: follow the plugin's \
        README, ask me which address and which way to sign in to use, run it as a service and check it with \
        `artifacts status`. Then give me the site's address, so I can add it in the app.
        """)

    private func install(_ title: LocalizedStringKey) -> some View {
        Button {
            guard let manage else { return }
            isWorking = true
            failure = nil
            Task {
                do {
                    try await QuietHostPlugin.artifacts.install(manage)
                    Haptics.success()
                    // An older Hermes lists it as off until it starts again.
                    state = .on
                } catch {
                    failure = UserFacingError.message(for: error)
                }
                isWorking = false
            }
        } label: {
            HStack(spacing: 8) {
                Text(title).foregroundStyle(.white)
                if isWorking { ProgressView().controlSize(.small) }
            }
        }
        .disabled(isWorking)
    }

    private var manage: QuietHostPlugin.Manage? { appState.quietPluginManager(profile: appState.activeProfile) }

    private func look() async {
        #if DEBUG
        if QuietUITestFixture.isEnabled { return state = .missing }
        #endif
        guard !isWorking, let manage else { return }
        state = try? await QuietHostPlugin.artifacts.state(manage)
    }
}
