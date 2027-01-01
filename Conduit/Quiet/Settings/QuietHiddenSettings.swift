import Foundation

/// The parts of upstream's Settings that change nothing in Quiet, or that
/// Quiet has a page of its own for. They are only left out of the lists:
/// what they hold stays as it was, for the full Conduit UI.
enum QuietHiddenSettings {
    static let pages: Set<SettingsDestination> = pages(onMac: QuietMac.isMac)

    static func pages(onMac: Bool) -> Set<SettingsDestination> {
        var pages: Set<SettingsDestination> = [
            // Quiet has one look.
            .appearance,
            // On Quiet's own pages: the agent's, and Connections.
            .profile, .health, .location, .phone,
            // Parts of Conduit that Quiet doesn't show.
            .pulse, .people, .botDirectory, .conduitDesktop,
        ]
        // A Mac has no car, no Watch of its own and no Action Button.
        if onMac { pages.formUnion([.carPlayWatch, .screenQuestion]) }
        return pages
    }

    /// Hermes' settings for steps and thinking, which Quiet always folds.
    static let chatFields: Set<String> = [
        ReasoningDisplayMode.settingKey, ThinkingOpenMode.configKey, "display.tool_progress",
        ToolCardsOpenMode.settingKey, ProfileDisplayPreferences.foldNotesConfigKey,
    ]

    /// The Chat page's cards left out, as Settings search names them.
    static let chatCards: Set<SettingsSearch.Words> = [
        .key("When returning to Conduit", .settings), .key("Chat text size"), .key("Chat text style"),
        .key("Step summaries", .settings), .key("Reply speed", .settings), .key("Scheduled job reports", .settings),
    ]

    static func fields(_ fields: [ProfileSettingField], isQuiet: Bool = QuietPreference.isOn) -> [ProfileSettingField] {
        isQuiet ? fields.filter { !chatFields.contains($0.key) } : fields
    }
}
