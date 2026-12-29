import SwiftUI
import WidgetKit

/// Quiet's own complications, beside upstream's Talk to Hermes: a voice
/// message to the main bot in one press, its chat, and the app itself. Each only carries a
/// link (`QuietWatchRoute`); the Watch app does the rest. Which bot is the
/// app's to know: the complications share nothing with it, so they name none.
struct QuietVoiceMessageComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.matan.quiet.watch.voice", provider: TalkToHermesProvider()) { _ in
            QuietComplicationView(symbol: "mic.fill", title: "Voice message")
                .widgetURL(QuietWatchRoute.voice.url)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Voice message")
        .description("Records a voice message to your bot.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct QuietChatComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.matan.quiet.watch.chat", provider: TalkToHermesProvider()) { _ in
            QuietComplicationView(symbol: "message.fill", title: "Chat")
                .widgetURL(QuietWatchRoute.chat.url)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Chat")
        .description("Opens your bot's chat.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct QuietOpenComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.matan.quiet.watch.open", provider: TalkToHermesProvider()) { _ in
            QuietComplicationView(symbol: "bubble.left.and.text.bubble.right.fill", title: "Open Conduit")
                .widgetURL(QuietWatchRoute.open.url)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Open Conduit")
        .description("Opens Conduit where you left it.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

/// A symbol, with what it does beside it where a face has the room.
struct QuietComplicationView: View {
    let symbol: String
    let title: LocalizedStringKey

    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCorner:
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .widgetLabel { Text(title) }
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "Conduit")
                        .font(.headline)
                    Text(title)
                        .font(.caption)
                }
                Spacer(minLength: 0)
            }
        case .accessoryInline:
            Label(title, systemImage: symbol)
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
            }
            .accessibilityLabel(Text(title))
        }
    }
}
