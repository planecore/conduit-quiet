import SwiftUI

/// The open chat as upstream's ChatView draws it, under the agent's floating
/// face. Upstream keeps the transcript, its scrolling and its state; Quiet
/// only changes the rows' and the composer's look.
struct QuietChatPage: View {
    let header: QuietShellModel.Header
    let showActivity: () -> Void
    /// A navigation bar stands above the chat: the face moves up between its
    /// buttons.
    var isUnderNavigationBar = false

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if appState.activeRoomSurface != nil {
                // A group room has no place in Quiet; one opened from a
                // notification still shows, as upstream draws it.
                GroupChatView().id(appState.activeRoomSurface?.room.roomID)
            } else {
                ChatView()
                    .modifier(QuietTopBar {
                        QuietAvatarHeader(header: header, showActivity: showActivity)
                            .padding(.top, isUnderNavigationBar ? QuietAvatarHeader.navigationBarLift : 4)
                            .padding(.bottom, 8)
                            .frame(maxWidth: .infinity)
                    })
            }
        }
        .environment(\.v2ComposerRests, true)
        .readableChatColumn()
        .refreshesBotWork(profile: appState.activeProfile)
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
