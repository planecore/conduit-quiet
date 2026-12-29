import AppIntents
import Foundation

/// The action of Quiet's controls (Control Center, the Lock Screen's two
/// buttons, the Action Button): a call to a bot, a voice message to it, its
/// chat, or only Conduit. Built into the app and the widget extension, as
/// upstream's controls' intents are (TalkControlIntents.swift): an
/// `OpenIntent`, so `perform()` runs in the app, which sets the handler at
/// launch; the extension has none and only opens the app.
///
/// The controls bind to this type's name: never rename it.
struct OpenQuietIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Conduit"
    static let description = IntentDescription("Open Conduit on a call, a voice message or a bot's chat.")
    /// The app's own shortcuts are the ones Shortcuts and Siri list.
    static let isDiscoverable: Bool = false

    @Parameter(title: "Opens")
    var target: QuietControlTarget

    /// The bot's profile; none is the main bot.
    @Parameter(title: "Bot")
    var bot: String?

    init() { target = .open }

    init(_ target: QuietControlTarget, bot: String? = nil) {
        self.target = target
        self.bot = bot
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        QuietControlRequests.handler?(target.link(bot: bot))
        return .result()
    }
}

/// What a control opens.
enum QuietControlTarget: String, AppEnum {
    case call, voice, chat, open

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Conduit"
    static let caseDisplayRepresentations: [QuietControlTarget: DisplayRepresentation] = [
        .call: "Call",
        .voice: "Voice Message",
        .chat: "Chat",
        .open: "Conduit",
    ]

    func link(bot: String?) -> QuietWidgetLink {
        switch self {
        case .call: .call(bot)
        case .voice: .voice(bot)
        case .chat: .bot(bot)
        case .open: .open
        }
    }
}

/// Where a control's link goes: the app sets it at launch.
enum QuietControlRequests {
    @MainActor static var handler: (@MainActor (QuietWidgetLink) -> Void)?
}
