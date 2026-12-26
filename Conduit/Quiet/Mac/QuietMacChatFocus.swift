#if targetEnvironment(macCatalyst)
import SwiftUI

/// Every chat on a Mac opens ready to type: no keyboard comes up over it.
/// Upstream's own rule gives way while a bot's chat is on its way, and
/// doesn't ask again once it is there.
struct QuietMacChatFocus: ViewModifier {
    @EnvironmentObject private var appState: AppState
    let showsChat: Bool

    private struct Key: Equatable {
        let chat: String?
        let isReady: Bool
    }

    func body(content: Content) -> some View {
        content.task(id: Key(chat: appState.activeSessionId, isReady: showsChat && appState.composerIsEnabled && appState.botChatComing == nil)) {
            guard showsChat, appState.composerIsEnabled, appState.botChatComing == nil else { return }
            // After the draft's load, which takes the cursor out of the field.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let chat = appState.activeSessionId, ComposerLayout.openMayTakeFocus else { return }
            appState.requestComposerFocus(on: chat)
        }
    }
}
#endif
