import AppIntents
import SwiftUI
import WidgetKit

/// Quiet on the Lock Screen and in Control Center, as its complications are
/// on the Watch: a call to a bot, a voice message to it, its chat, and
/// Conduit itself. The first three take a bot in their settings; with none
/// picked they go to the main bot, whichever that is when they are pressed.
/// A widget only carries a link (`QuietWidgetLink`) and a control an intent
/// with the same link (`OpenQuietIntent`); the app does the rest.
enum QuietQuickAction {
    case call, voice, chat, open

    var symbol: String {
        switch self {
        case .call: "phone.fill"
        case .voice: "mic.fill"
        case .chat: "message.fill"
        case .open: "bubble.left.and.text.bubble.right.fill"
        }
    }

    var title: String {
        switch self {
        case .call: String(localized: "Call")
        case .voice: String(localized: "Voice Message")
        case .chat: String(localized: "Chat")
        case .open: String(localized: "Open Conduit")
        }
    }

    /// With the bot it goes to, where one was picked.
    func title(for bot: String?) -> String {
        guard let bot, self != .open else { return title }
        switch self {
        case .call: return String(localized: "Call \(bot)")
        case .voice: return String(localized: "Voice message \(bot)")
        default: return bot
        }
    }

    var target: QuietControlTarget {
        switch self {
        case .call: .call
        case .voice: .voice
        case .chat: .chat
        case .open: .open
        }
    }
}

extension QuietAgentChoice {
    /// The bot's profile, as the app knows it (`WidgetBot.id` ends in it).
    var profile: String? {
        guard let slash = id.firstIndex(of: "/") else { return nil }
        let name = String(id[id.index(after: slash)...])
        return name.isEmpty ? nil : name
    }
}

// MARK: The Lock Screen

struct QuietBotConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Bot"
    static let description = IntentDescription("Which bot it opens. With none picked, your main bot.")
    @Parameter(title: "Bot") var agent: QuietAgentChoice?
}

struct QuietQuickEntry: TimelineEntry {
    let date = Date()
    /// The bot picked, none for the main one.
    var profile: String?
    var name: String?
}

struct QuietBotProvider: AppIntentTimelineProvider {
    private func entry(_ configuration: QuietBotConfiguration) -> QuietQuickEntry {
        QuietQuickEntry(profile: configuration.agent?.profile, name: configuration.agent?.name)
    }

    func placeholder(in context: Context) -> QuietQuickEntry { QuietQuickEntry() }
    func snapshot(for configuration: QuietBotConfiguration, in context: Context) async -> QuietQuickEntry { entry(configuration) }
    func timeline(for configuration: QuietBotConfiguration, in context: Context) async -> Timeline<QuietQuickEntry> {
        Timeline(entries: [entry(configuration)], policy: .never)
    }
}

/// Nothing on it changes: one entry, never reloaded.
struct QuietOpenProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuietQuickEntry { QuietQuickEntry() }
    func getSnapshot(in context: Context, completion: @escaping (QuietQuickEntry) -> Void) { completion(QuietQuickEntry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuietQuickEntry>) -> Void) {
        completion(Timeline(entries: [QuietQuickEntry()], policy: .never))
    }
}

private let quietLockFamilies: [WidgetFamily] = [.accessoryCircular, .accessoryRectangular, .accessoryInline]

struct QuietCallWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: QuietWidgetKind.call, intent: QuietBotConfiguration.self, provider: QuietBotProvider()) { entry in
            QuietQuickView(action: .call, entry: entry)
        }
        .configurationDisplayName("Call")
        .description("Starts a call with a bot.")
        .supportedFamilies(quietLockFamilies)
    }
}

struct QuietVoiceMessageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: QuietWidgetKind.voice, intent: QuietBotConfiguration.self, provider: QuietBotProvider()) { entry in
            QuietQuickView(action: .voice, entry: entry)
        }
        .configurationDisplayName("Voice Message")
        .description("Records a voice message to a bot.")
        .supportedFamilies(quietLockFamilies)
    }
}

struct QuietBotChatWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: QuietWidgetKind.botChat, intent: QuietBotConfiguration.self, provider: QuietBotProvider()) { entry in
            QuietQuickView(action: .chat, entry: entry)
        }
        .configurationDisplayName("Chat")
        .description("Opens a bot's chat.")
        .supportedFamilies(quietLockFamilies)
    }
}

struct QuietOpenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QuietWidgetKind.open, provider: QuietOpenProvider()) { entry in
            QuietQuickView(action: .open, entry: entry)
        }
        .configurationDisplayName("Open Conduit")
        .description("Opens Conduit where you left it.")
        .supportedFamilies(quietLockFamilies)
    }
}

/// A symbol, with what it does and whom it goes to where there is room.
private struct QuietQuickView: View {
    let action: QuietQuickAction
    let entry: QuietQuickEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    Image(systemName: action.symbol)
                        .font(.title2.weight(.semibold))
                        .widgetAccentable()
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: entry.name ?? "Conduit")
                            .font(.headline)
                            .lineLimit(1)
                        Text(verbatim: action.title)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            case .accessoryInline:
                Label { Text(verbatim: action.title(for: entry.name)) } icon: { Image(systemName: action.symbol) }
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: action.symbol)
                        .font(.title2.weight(.semibold))
                        .widgetAccentable()
                }
            }
        }
        .widgetURL(action.target.link(bot: entry.profile).url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: action.title(for: entry.name)))
        .accessibilityAddTraits(.isButton)
        .containerBackground(.clear, for: .widget)
    }
}

// MARK: Control Center

struct QuietBotControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Bot"
    static let description = IntentDescription("Which bot it opens. With none picked, your main bot.")
    @Parameter(title: "Bot") var agent: QuietAgentChoice?
}

private struct QuietControlLabel: View {
    let action: QuietQuickAction
    var bot: String?

    var body: some View {
        Label { Text(verbatim: action.title(for: bot)) } icon: { Image(systemName: action.symbol) }
    }
}

struct QuietCallControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: QuietWidgetKind.callControl, intent: QuietBotControlConfiguration.self) { configuration in
            ControlWidgetButton(action: OpenQuietIntent(.call, bot: configuration.agent?.profile)) {
                QuietControlLabel(action: .call, bot: configuration.agent?.name)
            }
        }
        .displayName("Call")
        .description("Starts a call with a bot.")
    }
}

struct QuietVoiceMessageControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: QuietWidgetKind.voiceControl, intent: QuietBotControlConfiguration.self) { configuration in
            ControlWidgetButton(action: OpenQuietIntent(.voice, bot: configuration.agent?.profile)) {
                QuietControlLabel(action: .voice, bot: configuration.agent?.name)
            }
        }
        .displayName("Voice Message")
        .description("Records a voice message to a bot.")
    }
}

struct QuietBotChatControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: QuietWidgetKind.botChatControl, intent: QuietBotControlConfiguration.self) { configuration in
            ControlWidgetButton(action: OpenQuietIntent(.chat, bot: configuration.agent?.profile)) {
                QuietControlLabel(action: .chat, bot: configuration.agent?.name)
            }
        }
        .displayName("Chat")
        .description("Opens a bot's chat.")
    }
}

struct QuietOpenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: QuietWidgetKind.openControl) {
            ControlWidgetButton(action: OpenQuietIntent(.open)) {
                QuietControlLabel(action: .open)
            }
        }
        .displayName("Open Conduit")
        .description("Opens Conduit where you left it.")
    }
}

/// The widget bundle takes ten at most, so these come as one.
struct QuietQuickWidgets: WidgetBundle {
    var body: some Widget {
        #if !targetEnvironment(macCatalyst)
        QuietCallWidget()
        QuietVoiceMessageWidget()
        QuietBotChatWidget()
        QuietOpenWidget()
        #endif
        QuietCallControl()
        QuietVoiceMessageControl()
        QuietBotChatControl()
        QuietOpenControl()
    }
}
