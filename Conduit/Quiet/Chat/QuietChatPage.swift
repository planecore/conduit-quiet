import SwiftUI

/// The open chat as upstream's ChatView draws it, under the agent's floating
/// face. Upstream keeps the transcript, its scrolling and its state; Quiet
/// only changes the rows' and the composer's look.
struct QuietChatPage: View {
    /// Handed on to the face, which reads its header: this page doesn't.
    let model: QuietShellModel
    let showAgent: () -> Void
    /// The room above the face. Under a navigation bar it moves up between
    /// the bar's buttons.
    var lift: CGFloat = 4
    /// A Mac's toolbar names the agent instead.
    var showsFace = true

    private var appState: AppState { .quiet }
    @State private var seen: Facts?

    /// What the page reads of AppState (`quietReads`).
    private struct Facts: Equatable {
        let room: String?
        let rows: ChatRowsOnScreenKey
        let profile: String

        @MainActor init(_ appState: AppState) {
            room = appState.activeRoomSurface?.room.roomID
            rows = appState.chatRowsOnScreenKey
            profile = appState.activeProfile
        }
    }

    var body: some View {
        let facts = seen ?? Facts(appState)
        Group {
            if let room = facts.room {
                // A group room has no place in Quiet; one opened from a
                // notification still shows, as upstream draws it.
                QuietUpstreamRoom().id(room)
            } else {
                if showsFace {
                    QuietUpstreamChat()
                        .modifier(QuietTopBar {
                            QuietAvatarHeader(model: model, showAgent: showAgent)
                                .padding(.top, lift)
                                .padding(.bottom, 8)
                                .frame(maxWidth: .infinity)
                                // What scrolls up goes behind the page's
                                // color, not under the face and the name.
                                .background { QuietHeaderVeil(model: model) }
                        })
                } else {
                    QuietUpstreamChat()
                }
            }
        }
        .environment(\.v2ComposerRests, true)
        .modifier(QuietChatLinks(appState: appState))
        .readableChatColumn()
        .quietPlainButtons()
        .onChange(of: facts.rows, initial: true) { appState.quietDropStaleNotes() }
        .refreshesBotWork(profile: facts.profile)
        .quietReads($seen, Facts.init)
    }
}

/// Upstream's chat, as one thing that never differs. A ChatView made anew is
/// never the same as the last (it starts with a new identifier of its own),
/// so each time the page around it was drawn, SwiftUI went through the whole
/// chat again: its bars, its composer and its transcript.
private struct QuietUpstreamChat: View {
    var body: some View { ChatView() }
}

/// The same for a group room.
private struct QuietUpstreamRoom: View {
    var body: some View { GroupChatView() }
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
