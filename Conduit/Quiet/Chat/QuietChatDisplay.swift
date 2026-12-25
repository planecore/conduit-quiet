import Foundation

/// How Quiet's chat draws, whatever the full UI is set to. Applied where the
/// chat reads its settings and never saved, here or on Hermes.
enum QuietChatDisplay {
    /// A turn's steps, thoughts and progress notes fold behind one row.
    static func applied(to saved: ProfileDisplayPreferences) -> ProfileDisplayPreferences {
        var shown = saved
        shown.foldsProgressNotes = true
        shown.openRunningSteps = false
        shown.expandToolsByDefault = false
        shown.openThinking = .never
        return shown
    }

}
