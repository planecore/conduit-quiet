import SwiftUI

/// The open chat as upstream's ChatView draws it, under the agent's floating
/// face. Upstream keeps the transcript, its scrolling and its state; Quiet
/// only changes the rows' and the composer's look.
struct QuietChatPage: View {
    let header: QuietShellModel.Header
    let showActivity: () -> Void

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if appState.activeRoomSurface != nil {
                // A group room has no place in Quiet; one opened from a
                // notification still shows, as upstream draws it.
                GroupChatView().id(appState.activeRoomSurface?.room.roomID)
            } else {
                ChatView()
                    .safeAreaInset(edge: .top, spacing: 0) {
                        QuietAvatarHeader(header: header, showActivity: showActivity)
                            .padding(.top, 4)
                            .padding(.bottom, 8)
                            .frame(maxWidth: .infinity)
                    }
            }
        }
        .environment(\.v2ComposerRests, true)
        .readableChatColumn()
        .refreshesBotWork(profile: appState.activeProfile)
    }
}
