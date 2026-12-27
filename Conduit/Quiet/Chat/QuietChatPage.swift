import SwiftUI

/// The open chat as upstream's ChatView draws it, under the agent's floating
/// face. Upstream keeps the transcript, its scrolling and its state; Quiet
/// only changes the rows' and the composer's look.
struct QuietChatPage: View {
    let header: QuietShellModel.Header
    let showAgent: () -> Void
    /// The room above the face. Under a navigation bar it moves up between
    /// the bar's buttons.
    var lift: CGFloat = 4
    /// A Mac's toolbar names the agent instead.
    var showsFace = true

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if appState.activeRoomSurface != nil {
                // A group room has no place in Quiet; one opened from a
                // notification still shows, as upstream draws it.
                GroupChatView().id(appState.activeRoomSurface?.room.roomID)
            } else {
                if showsFace {
                    ChatView()
                        .modifier(QuietTopBar {
                            QuietAvatarHeader(header: header, showAgent: showAgent)
                                .padding(.top, lift)
                                .padding(.bottom, 8)
                                .frame(maxWidth: .infinity)
                        })
                } else {
                    ChatView()
                }
            }
        }
        .environment(\.v2ComposerRests, true)
        .modifier(QuietChatLinks(appState: appState))
        .readableChatColumn()
        .quietPlainButtons()
        .onChange(of: appState.chatRowsOnScreenKey, initial: true) { appState.quietDropStaleNotes() }
        .refreshesBotWork(profile: appState.activeProfile)
    }
}

/// A work's chat goes over this one, with a way back. Apart from the page:
/// AppState publishes many times a second, and a new action each time
/// would tell every row its environment changed.
private struct QuietChatLinks: ViewModifier {
    /// Read at the tap only.
    let appState: AppState

    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { [weak appState] url in
            if case .session = ConduitAppLink(url: url), let appState { QuietChatTrail.shared.willOpen(in: appState) }
            openURL(url)
            return .handled
        })
    }
}

/// A bar the content scrolls under. From iOS 26 the system blurs and fades
/// what passes beneath it.
struct QuietTopBar<Bar: View>: ViewModifier {
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
                .safeAreaBar(edge: .top, spacing: 0, content: bar)
        } else {
            content.safeAreaInset(edge: .top, spacing: 0, content: bar)
        }
    }
}
