#if DEBUG
import UIKit

/// `-QUIET_UI_TEST_FOCUS 1`: opens each kind of chat and logs what has the
/// cursor in it.
@MainActor
enum QuietFocusMeter {
    static func run(_ appState: AppState) async {
        guard UserDefaults.standard.bool(forKey: "QUIET_UI_TEST_FOCUS") else { return }
        func report(_ chat: String) async {
            try? await Task.sleep(for: .seconds(2))
            NSLog("QUIET-FOCUS %@: %@", chat, holder.map { String(describing: type(of: $0)) } ?? "nothing")
        }
        func open(_ id: String) {
            if let chat = appState.sessions.first(where: { $0.id == id }) { appState.openListedSession(chat) }
        }
        try? await Task.sleep(for: .seconds(4))
        await report("main chat")
        open("quiet-side-2")
        await report("side chat")
        QuietChatTrail.shared.willOpen(in: appState)
        open("quiet-side-1")
        await report("chat opened from a chat")
        appState.startNewChat()
        await report("new chat")
        appState.openQuietMainChat()
        await report("main chat again")
    }

    private static var holder: UIView? {
        func look(_ view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            for child in view.subviews { if let found = look(child) { return found } }
            return nil
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap(look).first
    }
}
#endif
