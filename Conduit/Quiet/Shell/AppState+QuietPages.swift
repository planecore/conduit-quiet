import Foundation

/// What Quiet's own pages read and do through upstream's AppState.
extension AppState {
    /// Whose lists the pages show.
    var quietScope: String { "\(activeDashboardID?.uuidString ?? "none")|\(activeProfile)" }

    /// Changes when a page has reason to read again.
    var quietPageKey: String { "\(quietScope)|\(isConnected)|\(dashboardTicketBridge != nil)" }

    var quietDigestSource: QuietDigestSource {
        #if DEBUG
        if let sample = QuietUITestFixture.digestSource { return sample }
        #endif
        return QuietJobDigestSource(appState: self)
    }

    /// A new side chat with `text` sent, or waiting in the composer.
    /// `showChat` comes as soon as one can start, so the wait for Hermes is
    /// the chat's. False when none started, which it says.
    @discardableResult
    func quietStartChat(_ text: String, sends: Bool = false, showChat: () -> Void) async -> Bool {
        if canStartNewChatNow, !isStartingNewChat { showChat() }
        guard await startPulseNewChat() != nil else {
            showSessionMutationNotice(AppLocalization.string("Couldn't start a new chat. Check your connection and try again."))
            return false
        }
        guard sends else {
            prefillComposer(text)
            return true
        }
        if await sendMessage(text) { return true }
        // Nothing the person asked for is lost.
        prefillComposer(text)
        return true
    }
}
