import AppIntents
import SwiftUI
import WidgetKit

// Quiet's widgets, in upstream's place. The app reloads them as it writes
// what they show, so none has a timeline of its own.

struct QuietWidgetEntry: TimelineEntry {
    let date = Date()
    let data: QuietWidgetData?
    let chats: WidgetSnapshot?

    static func read() -> Self { Self(data: .read(), chats: WidgetSnapshotStore.production?.read()) }

    /// The workspace in use, as the app last wrote it.
    private var workspace: WidgetWorkspaceSnapshot? {
        guard let chats, let id = chats.currentWorkspaceID else { return nil }
        return chats.workspaces.first { $0.id == id }
    }

    var agentName: String { data?.agent?.name ?? workspace?.profileLabel ?? "Hermes" }

    func link(_ action: WidgetLaunchAction) -> URL {
        workspace.flatMap { WidgetLaunchLink(action: action, workspace: $0.id, reference: nil) }?.url ?? QuietWidgetLink.chat.url
    }

    struct Chat: Identifiable {
        let id: String
        let title: String
        let isPinned: Bool
        let url: URL
    }

    /// The side chats, pinned first and then the newest.
    var sideChats: [Chat] {
        guard let workspace else { return [] }
        return workspace.choices.filter { $0.reference.kind == .dashboard }
            .sorted { $0.isPinned == $1.isPinned ? $0.recency > $1.recency : $0.isPinned }
            .compactMap { choice in
                WidgetLaunchLink(action: .resume, workspace: workspace.id, reference: choice.reference).map {
                    Chat(id: choice.reference.sessionID, title: choice.title, isPinned: choice.isPinned, url: $0.url)
                }
            }
    }
}

struct QuietWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuietWidgetEntry { QuietWidgetEntry(data: nil, chats: nil) }
    func getSnapshot(in context: Context, completion: @escaping (QuietWidgetEntry) -> Void) { completion(.read()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuietWidgetEntry>) -> Void) {
        completion(Timeline(entries: [.read()], policy: .never))
    }
}

// MARK: Parts

/// The agent's face and name, and the two ways to begin.
private struct QuietWidgetHeader: View {
    let entry: QuietWidgetEntry
    var size: CGFloat = 44

    var body: some View {
        HStack(spacing: 10) {
            Link(destination: QuietWidgetLink.chat.url) {
                HStack(spacing: 10) {
                    QuietWidgetFace(profile: entry.data?.agent?.profile, dashboardID: entry.data?.agent?.dashboardID,
                                    name: entry.agentName, size: size)
                    Text(verbatim: entry.agentName)
                        .font(.title3.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .accessibilityLabel(Text("Main chat with \(entry.agentName)"))
            Spacer(minLength: 4)
            circle("mic", "Talk", entry.link(.talk))
            circle("square.and.pencil", "New side chat", entry.link(.newChat))
        }
    }

    private func circle(_ symbol: String, _ label: LocalizedStringKey, _ url: URL) -> some View {
        Link(destination: url) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .medium))
                .frame(width: size, height: size)
                .background(QuietWidgetStyle.fill, in: Circle())
        }
        .accessibilityLabel(Text(label))
    }
}

private struct QuietWidgetEmpty: View {
    let symbol: String
    let words: LocalizedStringKey

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2).accessibilityHidden(true)
            Text(words).font(.subheadline).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct QuietWidgetHeading: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct QuietWidgetPicture: View {
    let data: Data?
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let image = data.flatMap(UIImage.init(data:)) {
            Color.clear.overlay {
                Image(uiImage: image)
                    .resizable()
                    .widgetAccentedRenderingMode(renderingMode == .accented ? .accentedDesaturated : .fullColor)
                    .scaledToFill()
            }
            .clipped()
            .accessibilityHidden(true)
        }
    }
}

// MARK: Shortcuts

struct QuietShortcutsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QuietWidgetKind.shortcuts, provider: QuietWidgetProvider()) { entry in
            QuietShortcutsView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Shortcuts")
        .description("Open your main chat, start a side chat, or go to any of your tabs.")
        .supportedFamilies([.systemMedium])
    }
}

private struct QuietShortcutsView: View {
    let entry: QuietWidgetEntry

    var body: some View {
        VStack(spacing: 14) {
            QuietWidgetHeader(entry: entry)
            HStack(spacing: 0) {
                tab("message", "Main chat", .chat)
                tab("newspaper", "Feed", .feed)
                tab("lightbulb", "Ideas", .ideas)
                tab("checkmark.square", "Goals", .goals)
                if let space = entry.data?.spaces.first {
                    Link(destination: QuietWidgetLink.space(space.id).url) {
                        Group {
                            if let emoji = space.emoji { Text(verbatim: emoji) } else { Image(systemName: space.symbol) }
                        }
                        .font(.title2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(verbatim: space.name))
                }
            }
            .padding(.horizontal, 8)
            .frame(maxHeight: 62)
            .background(QuietWidgetStyle.fill, in: Capsule())
        }
    }

    private func tab(_ symbol: String, _ label: LocalizedStringKey, _ link: QuietWidgetLink) -> some View {
        Link(destination: link.url) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
    }
}

// MARK: Chats

struct QuietChatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QuietWidgetKind.chats, provider: QuietWidgetProvider()) { entry in
            QuietChatsView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Chats")
        .description("Open your main chat, start a side chat, or go back to one.")
        .supportedFamilies([.systemLarge])
    }
}

private struct QuietChatsView: View {
    let entry: QuietWidgetEntry
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let chats = entry.sideChats.prefix(typeSize.isAccessibilitySize ? 3 : typeSize >= .xxLarge ? 5 : 6)
        VStack(alignment: .leading, spacing: 0) {
            QuietWidgetHeader(entry: entry)
            Divider().padding(.vertical, 12)
            if chats.isEmpty {
                QuietWidgetEmpty(symbol: "bubble.left.and.bubble.right", words: "Your side chats show here.")
            } else {
                QuietWidgetHeading(title: "Side chats").padding(.bottom, 4)
                ForEach(chats) { chat in
                    Link(destination: chat.url) {
                        HStack(spacing: 6) {
                            Text(verbatim: chat.title).font(.body).lineLimit(1).privacySensitive()
                            Spacer(minLength: 0)
                            if chat.isPinned {
                                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                                    .accessibilityLabel(Text("Pinned"))
                            }
                        }
                        .frame(maxHeight: 42)
                        .contentShape(Rectangle())
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: Feed

struct QuietFeedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QuietWidgetKind.feed, provider: QuietWidgetProvider()) { entry in
            QuietFeedView(items: entry.data?.feed ?? [])
        }
        .configurationDisplayName("Feed")
        .description("The newest from your feed.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct QuietFeedView: View {
    let items: [QuietWidgetData.Item]
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    var body: some View {
        Group {
            if let first = items.first {
                if family == .systemLarge { large(first) } else { cover(first) }
            } else {
                QuietWidgetEmpty(symbol: "newspaper", words: "Your feed shows here.").padding(16)
            }
        }
        .widgetURL(QuietWidgetLink.feed.url)
        .containerBackground(for: .widget) {
            if family != .systemLarge, let picture = items.first?.picture {
                QuietWidgetPicture(data: QuietWidgetData.picture(picture))
                    // Its words stay readable on any picture.
                    .overlay { Color.black.opacity(0.45) }
            } else {
                Color(uiColor: .systemBackground)
            }
        }
    }

    /// One item, over its picture when there is one.
    private func cover(_ item: QuietWidgetData.Item) -> some View {
        let isOverPicture = item.picture != nil && showsBackground
        return VStack(alignment: .leading, spacing: 4) {
            if let emoji = item.emoji { Text(verbatim: emoji).font(.title3).accessibilityHidden(true) }
            Spacer(minLength: 0)
            Text(verbatim: item.title)
                .font(family == .systemSmall ? .headline : .title3.weight(.semibold))
                .lineLimit(family == .systemSmall ? 4 : 2)
                .minimumScaleFactor(0.85)
            if family != .systemSmall, !item.text.isEmpty {
                Text(verbatim: item.text)
                    .font(.subheadline)
                    .foregroundStyle(isOverPicture ? AnyShapeStyle(Color.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
            }
        }
        .foregroundStyle(isOverPicture ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .privacySensitive()
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func large(_ first: QuietWidgetData.Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let picture = QuietWidgetData.picture(first.picture) {
                QuietWidgetPicture(data: picture).frame(height: 150)
            }
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    title(first).font(.title3.weight(.semibold)).lineLimit(2)
                    if !first.text.isEmpty {
                        Text(verbatim: first.text).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(first.picture == nil ? 5 : 2)
                    }
                }
                ForEach(items.dropFirst().prefix(first.picture == nil ? 3 : 2)) { item in
                    Divider()
                    title(item).font(.subheadline.weight(.medium)).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .privacySensitive()
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func title(_ item: QuietWidgetData.Item) -> Text {
        Text(verbatim: [item.emoji, item.title].compactMap(\.self).joined(separator: " "))
    }
}

// MARK: Goals

struct QuietGoalsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QuietWidgetKind.goals, provider: QuietWidgetProvider()) { entry in
            QuietGoalsView(goals: entry.data?.goals ?? []).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Goals")
        .description("What your agent keeps at, and how it's going.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct QuietGoalsView: View {
    let goals: [QuietWidgetData.Goal]
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var typeSize

    private var limit: Int {
        let rows = family == .systemLarge ? 6 : 2
        return typeSize.isAccessibilitySize ? max(1, rows / 2) : rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if goals.isEmpty {
                QuietWidgetEmpty(symbol: "checkmark.square", words: "Your goals show here.")
            } else {
                QuietWidgetHeading(title: "Goals")
                ForEach(goals.prefix(limit)) { goal in
                    HStack(alignment: .top, spacing: 10) {
                        QuietGoalMark(goal: goal)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: goal.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(verbatim: goal.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
                .privacySensitive()
                Spacer(minLength: 0)
            }
        }
        .widgetURL(QuietWidgetLink.goals.url)
    }
}

/// How far along a goal with steps is; a plain ring for one without.
private struct QuietGoalMark: View {
    let goal: QuietWidgetData.Goal

    var body: some View {
        ZStack {
            Circle().stroke(QuietWidgetStyle.fill, lineWidth: 3)
            if goal.total > 0 {
                Circle().trim(from: 0, to: CGFloat(goal.done) / CGFloat(goal.total))
                    .stroke(QuietWidgetStyle.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 20, height: 20)
        .padding(.top, 1)
        .accessibilityLabel(goal.total > 0 ? Text("\(goal.done) of \(goal.total)") : Text(verbatim: ""))
    }
}

// MARK: One agent

struct QuietAgentChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Agent")
    static let defaultQuery = QuietAgentQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct QuietAgentQuery: EntityQuery {
    private var bots: [WidgetBot] { WidgetBots.bots(in: WidgetSnapshotStore.production?.read()) }
    func suggestedEntities() async throws -> [QuietAgentChoice] { bots.map { QuietAgentChoice(id: $0.id, name: $0.name) } }
    func entities(for identifiers: [String]) async throws -> [QuietAgentChoice] {
        bots.filter { identifiers.contains($0.id) }.map { QuietAgentChoice(id: $0.id, name: $0.name) }
    }
}

struct QuietAgentConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Agent"
    static let description = IntentDescription("Whose face the widget shows.")
    @Parameter(title: "Agent") var agent: QuietAgentChoice?
}

struct QuietAgentEntry: TimelineEntry {
    let date = Date()
    let name: String
    let profile: String?
    let dashboardID: String?
    let url: URL
}

struct QuietAgentProvider: AppIntentTimelineProvider {
    private func entry(_ configuration: QuietAgentConfiguration) -> QuietAgentEntry {
        if let id = configuration.agent?.id,
           let bot = WidgetBots.bots(in: WidgetSnapshotStore.production?.read()).first(where: { $0.id == id }) {
            return QuietAgentEntry(name: bot.name, profile: bot.profile, dashboardID: bot.workspace.dashboardID.uuidString,
                                   url: bot.link ?? QuietWidgetLink.chat.url)
        }
        let current = QuietWidgetEntry.read()
        return QuietAgentEntry(name: current.agentName, profile: current.data?.agent?.profile,
                               dashboardID: current.data?.agent?.dashboardID, url: QuietWidgetLink.chat.url)
    }

    func placeholder(in context: Context) -> QuietAgentEntry {
        QuietAgentEntry(name: "Hermes", profile: nil, dashboardID: nil, url: QuietWidgetLink.chat.url)
    }
    func snapshot(for configuration: QuietAgentConfiguration, in context: Context) async -> QuietAgentEntry { entry(configuration) }
    func timeline(for configuration: QuietAgentConfiguration, in context: Context) async -> Timeline<QuietAgentEntry> {
        Timeline(entries: [entry(configuration)], policy: .never)
    }
}

struct QuietAgentWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: QuietWidgetKind.agent, intent: QuietAgentConfiguration.self, provider: QuietAgentProvider()) { entry in
            VStack(spacing: 8) {
                QuietWidgetFace(profile: entry.profile, dashboardID: entry.dashboardID, name: entry.name, size: 92)
                Text(verbatim: entry.name).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .widgetURL(entry.url)
            .accessibilityElement(children: .combine)
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Agent")
        .description("One agent, a tap from its chat.")
        .supportedFamilies([.systemSmall])
    }
}

// MARK: One space

struct QuietSpaceChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Space")
    static let defaultQuery = QuietSpaceQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct QuietSpaceQuery: EntityQuery {
    private var spaces: [QuietSpaceChoice] { QuietWidgetData.read()?.spaces.map { .init(id: $0.id, name: $0.name) } ?? [] }
    func suggestedEntities() async throws -> [QuietSpaceChoice] { spaces }
    func entities(for identifiers: [String]) async throws -> [QuietSpaceChoice] { spaces.filter { identifiers.contains($0.id) } }
}

struct QuietSpaceConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Space"
    static let description = IntentDescription("Which of your pinned spaces the widget shows.")
    @Parameter(title: "Space") var space: QuietSpaceChoice?
}

struct QuietSpaceEntry: TimelineEntry {
    let date = Date()
    let space: QuietWidgetData.Space?
}

struct QuietSpaceProvider: AppIntentTimelineProvider {
    private func entry(_ configuration: QuietSpaceConfiguration) -> QuietSpaceEntry {
        let spaces = QuietWidgetData.read()?.spaces ?? []
        // One picked and since unpinned doesn't turn into another.
        return QuietSpaceEntry(space: configuration.space.map { pick in spaces.first { $0.id == pick.id } } ?? spaces.first)
    }

    func placeholder(in context: Context) -> QuietSpaceEntry { QuietSpaceEntry(space: nil) }
    func snapshot(for configuration: QuietSpaceConfiguration, in context: Context) async -> QuietSpaceEntry { entry(configuration) }
    func timeline(for configuration: QuietSpaceConfiguration, in context: Context) async -> Timeline<QuietSpaceEntry> {
        Timeline(entries: [entry(configuration)], policy: .never)
    }
}

struct QuietSpaceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: QuietWidgetKind.space, intent: QuietSpaceConfiguration.self, provider: QuietSpaceProvider()) { entry in
            QuietSpaceView(space: entry.space)
        }
        .configurationDisplayName("Space")
        .description("One of your pinned spaces, a tap away.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct QuietSpaceView: View {
    let space: QuietWidgetData.Space?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let space {
                let cover = colorScheme == .dark ? space.darkCover ?? space.lightCover : space.lightCover ?? space.darkCover
                if let picture = QuietWidgetData.picture(cover) {
                    Color.clear
                        .containerBackground(for: .widget) {
                            QuietWidgetPicture(data: picture)
                        }
                } else {
                    VStack(spacing: 8) {
                        Group {
                            if let emoji = space.emoji { Text(verbatim: emoji) } else { Image(systemName: space.symbol) }
                        }
                        .font(.system(size: family == .systemSmall ? 44 : 60))
                        .accessibilityHidden(true)
                        Text(verbatim: space.name).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .containerBackground(.background, for: .widget)
                }
            } else {
                QuietWidgetEmpty(symbol: "macwindow", words: "Pin a space in Library to see it here.")
                    .padding(16)
                    .containerBackground(.background, for: .widget)
            }
        }
        .widgetURL(space.map { QuietWidgetLink.space($0.id).url } ?? QuietWidgetLink.library.url)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: space?.name ?? "Library"))
    }
}
