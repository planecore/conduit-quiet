import SwiftUI

/// What the agent found, wrote and noticed for the person, newest first.
struct QuietFeedPage: View {
    @ObservedObject var model: QuietFeedModel
    @ObservedObject private var digest: QuietDigestModel
    let editPrompt: () -> Void
    let showChat: () -> Void

    private var appState: AppState { .quiet }
    @State private var seen: Facts?
    private var facts: Facts { seen ?? Facts(appState) }

    /// What the page reads of AppState (`quietReads`).
    private struct Facts: Equatable {
        let page: String
        let hasPulse: Bool
        /// An item's own chat is offered unless it is this one (`source`).
        let pulseHome: String?

        @MainActor init(_ appState: AppState) {
            page = appState.quietPageKey
            hasPulse = appState.showsPulseScreen
            pulseHome = appState.pulseHomeChat
        }
    }
    @ObservedObject private var requests = QuietPlaceRequests.shared
    /// A tab stays built behind the others.
    @State private var isShown = false

    /// Pulse is known only once Hermes' plugin has answered, after the rest.
    private struct Visit: Equatable {
        let page: String
        let hasPulse: Bool
        let count: Int
    }

    init(model: QuietFeedModel, editPrompt: @escaping () -> Void, showChat: @escaping () -> Void) {
        self.model = model
        digest = model.digest
        self.editPrompt = editPrompt
        self.showChat = showChat
    }

    var body: some View {
        let items = model.items()
        QuietPageList(title: "Feed") {
            QuietFeedPrompt(request: digest.brief?.request, edit: editPrompt)
                .quietRow(top: 4, bottom: 18)
            if digest.isWriting {
                Text("Writing new items. This can take a few minutes.")
                    .font(.subheadline)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .quietRow(bottom: 16)
            }
            if items.isEmpty {
                empty.quietRow(top: 24)
            }
            ForEach(items) { item in
                let row = QuietFeedRow(
                    item: item,
                    isLiked: model.isLiked(item),
                    like: { model.toggleLike(item, in: appState) },
                    discuss: { discuss(item) },
                    showSource: source(of: item)
                )
                if QuietMac.isMac {
                    row.quietMacCard().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).quietRow(bottom: 12)
                } else {
                    row.quietFeedCard().quietRow(bottom: 12)
                }
            }
        }
        .refreshable { await model.load(appState) }
        .quietReads($seen, Facts.init)
        .task(id: Visit(page: facts.page, hasPulse: facts.hasPulse, count: requests.feedVisits)) {
            await model.load(appState)
        }
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if isShown { Task { await model.load(appState) } }
        }
        .alert("Couldn't start right now", isPresented: $digest.runFailed) {} message: {
            Text("What you asked for is kept, and will be written by itself in the morning.")
        }
        .alert("Couldn't save that", isPresented: $digest.saveFailed) {} message: {
            Text("Check your connection and try again.")
        }
    }

    @ViewBuilder
    private var empty: some View {
        if digest.phase == .failed {
            ContentUnavailableView {
                Label("Couldn't get your feed", systemImage: "wifi.exclamationmark")
            } actions: {
                Button("Try again") { Task { await model.load(appState) } }
            }
        } else if model.hasLoaded, !digest.isWriting {
            ContentUnavailableView {
                Label("Nothing here yet", systemImage: "newspaper")
            } description: {
                Text("Tell me what you care about, and I'll write you something every morning.")
            } actions: {
                if digest.brief == nil { Button("Set up my feed", action: editPrompt) }
            }
        }
    }

    /// The chat an item was written from, where it says all of it: Pulse
    /// keeps its own words short, and cuts them where they run long.
    private func source(of item: QuietFeedItem) -> (() -> Void)? {
        guard case .pulse(let card) = item.origin, appState.pulseCardHasChat(card) else { return nil }
        return {
            if card.chatID.hasPrefix("cron_") {
                // A job's run is a chat nobody lists: its answer is in the activity.
                let answer = QuietJobAnswer(id: card.chatID, profile: card.profile.isEmpty ? nil : card.profile,
                                            title: item.title, date: item.date)
                QuietPlaceRequests.shared.show(.answer(answer))
            } else {
                appState.openPulseCardChat(card)
                showChat()
            }
        }
    }

    private func discuss(_ item: QuietFeedItem) {
        Task {
            if case .report(let row) = item.origin {
                if await appState.askHermes(about: row) { showChat() }
            } else {
                await appState.quietStartChat(item.discussPrompt, showChat: showChat)
            }
        }
    }
}

/// The feed prompt on one line; tapping it opens the editor.
private struct QuietFeedPrompt: View {
    let request: String?
    let edit: () -> Void

    var body: some View {
        let words = request.map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") } ?? ""
        Button(action: edit) {
            Group {
                if words.isEmpty { Text("What should your feed be about?") } else { Text(verbatim: words) }
            }
            .font(.body)
            .foregroundStyle(QuietTheme.textSecondary)
            .lineLimit(1)
            .quietNaturalSide(of: words)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(QuietTheme.background, in: Capsule())
            .overlay { Capsule().strokeBorder(QuietTheme.separator, lineWidth: 1) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Feed prompt"))
        .accessibilityValue(Text(verbatim: words))
        .accessibilityHint(Text("Opens it to change"))
    }
}

private struct QuietFeedRow: View {
    let item: QuietFeedItem
    let isLiked: Bool?
    let like: () -> Void
    let discuss: () -> Void
    var showSource: (() -> Void)?

    @State private var showsSource = false
    @Environment(\.openURL) private var openURL

    private var isRightToLeft: Bool { QuietTextDirection.isRightToLeft(item.title) == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Its picture, its title and where it came from, as one line
            // that starts on the side the title reads from.
            HStack(alignment: .top, spacing: 12) {
                QuietEmojiTile(emoji: item.emoji, symbol: item.symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: "\(QuietJobName.readable(item.source)) · \(QuietRelativeTime.text(item.date))")
                        .font(.footnote)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)
            if !item.body.characters.isEmpty {
                QuietFeedText(words: item.words, showSource: showSource).id(item.id)
            }
            if item.image != nil || item.page != nil {
                QuietFeedPicture(image: item.image, page: item.page).id(item.id)
            }
            card
            footer
        }
    }

    @ViewBuilder
    private var card: some View {
        switch item.origin {
        case .digest(let written):
            if let card = item.card {
                RichCardView(card: card).environment(\.quietCardFill, QuietTheme.warmCard).environment(\.quietGuardsPictures, true).padding(.top, 6)
            } else if let card = written.card {
                QuietWarmCard(card: card).padding(.top, 6)
            }
        case .pulse(let card):
            if let look = card.look, look.drawsBody {
                PulseLookBody(look: look)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(QuietTheme.warmCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.top, 6)
            }
        case .report: EmptyView()
        }
    }

    private var footer: some View {
        HStack(spacing: 18) {
            if let isLiked {
                Button {
                    Haptics.selection()
                    like()
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .foregroundStyle(isLiked ? QuietTheme.accent : QuietTheme.textPrimary)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Like"))
                .accessibilityAddTraits(isLiked ? .isSelected : [])
            }
            Button(action: discuss) {
                HStack(spacing: 6) {
                    Image(systemName: "bubble")
                    Text("Discuss").font(.subheadline.weight(.medium))
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            Spacer(minLength: 0)
            if let link = item.link {
                Button { openURL(link) } label: {
                    Image(systemName: "safari")
                        .foregroundStyle(QuietTheme.textSecondary)
                        .frame(minWidth: 28, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Open page"))
                .accessibilityValue(Text(verbatim: link.host() ?? ""))
            }
            Button { showsSource = true } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(QuietTheme.textSecondary)
                    .frame(minWidth: 28, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Why you're seeing this"))
            .popover(isPresented: $showsSource) {
                VStack(alignment: .leading, spacing: 6) {
                    if let why = item.why { Text(verbatim: why).font(.subheadline) }
                    Text(verbatim: item.source).font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                    Text(item.date, format: .dateTime.day().month().hour().minute())
                        .font(.footnote)
                        .foregroundStyle(QuietTheme.textSecondary)
                    if let showSource {
                        Button("Show in chat", systemImage: "bubble.left") {
                            showsSource = false
                            showSource()
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.top, 4)
                    }
                }
                .padding(16)
                .frame(maxWidth: 280, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .presentationCompactAdaptation(.popover)
            }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(QuietTheme.textPrimary)
        .lineLimit(1)
    }
}

extension View {
    /// A feed item on a phone: a card of its own, so one item ends and the
    /// next begins without reading for it.
    func quietFeedCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(QuietTheme.agentBubble.opacity(0.55))
            // A row of places slides under its edge.
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// "1 hr", "3 days".
enum QuietRelativeTime {
    static func text(_ date: Date, now: Date = Date()) -> String {
        let past = max(0, now.timeIntervalSince(date))
        if past < 60 { return String(localized: "Now") }
        let unit: Duration.UnitsFormatStyle.Unit = past < 3_600 ? .minutes : past < 86_400 ? .hours
            : past < 604_800 ? .days : .weeks
        return Duration.seconds(past).formatted(
            .units(allowed: [unit], width: .abbreviated, fractionalPart: .hide(rounded: .down))
        )
    }
}

/// A few dates or facts on the feed's only colored surface. Rows with a date
/// or label each are a timeline.
private struct QuietWarmCard: View {
    let card: QuietDigestItem.Card

    private static let dot: CGFloat = 8
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    private var isTimeline: Bool { card.rows.count > 1 && card.rows.allSatisfy { !$0.label.isEmpty } }
    private var isRightToLeft: Bool { QuietTextDirection.isRightToLeft(card.rows.first?.text ?? card.title) == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !card.title.isEmpty {
                Text(verbatim: card.title).font(.headline).quietNaturalSide(of: card.title)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(card.rows.enumerated()), id: \.offset) { index, row in
                    let isLast = index == card.rows.count - 1
                    HStack(alignment: .top, spacing: 10) {
                        if isTimeline { marker(isLast: isLast) }
                        text(row).padding(.bottom, isLast ? 0 : 12)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(16)
        .background(QuietTheme.warmCard)
        .overlay(alignment: .top) { QuietTheme.accent.frame(height: 3).accessibilityHidden(true) }
        .clipShape(shape)
        // The dots stand on the side the text starts from.
        .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)
    }

    private func marker(isLast: Bool) -> some View {
        Circle()
            .fill(QuietTheme.accent)
            .frame(width: Self.dot, height: Self.dot)
            .padding(.top, 5)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(alignment: .top) {
                if !isLast { QuietTheme.accent.opacity(0.25).frame(width: 1).padding(.top, 9).padding(.bottom, -9) }
            }
    }

    private func text(_ row: QuietDigestItem.Card.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !row.label.isEmpty {
                Text(verbatim: row.label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(QuietTheme.textSecondary)
                    .quietNaturalSide(of: row.text)
            }
            Text(verbatim: row.text).font(.subheadline).quietNaturalSide(of: row.text)
        }
    }
}

/// Edit, then Generate.
struct QuietFeedPromptEditor: View {
    @ObservedObject var model: QuietDigestModel

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var isSending = false
    @State private var failed = false
    @State private var asksToReplace = false
    @FocusState private var isFocused: Bool

    private var trimmed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What should your feed be about?", text: $words, axis: .vertical)
                        .lineLimit(6...14)
                        .focused($isFocused)
                        .onChange(of: words) { _, next in
                            if next.count > QuietDigestBrief.requestLimit {
                                words = String(next.prefix(QuietDigestBrief.requestLimit))
                            }
                        }
                } footer: {
                    Text("I write new items every morning. This runs as a daily scheduled job on your Hermes, called \(QuietDigestKind.feed.jobName), and uses your model.")
                }
                if model.brief?.isOwn == true { ownPrompt }
            }
            .navigationTitle("Your feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                    } else {
                        Button("Generate", action: generate).disabled(trimmed.isEmpty)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isSending)
        .presentationDetents([.medium, .large]).quietGrabber()
        .onAppear {
            words = model.brief.map(\.request).flatMap { $0.isEmpty ? nil : $0 } ?? QuietDigestBrief.defaultFeedRequest
            isFocused = true
        }
        .alert("Couldn't ask for a new feed", isPresented: $failed) {} message: {
            Text("Check your connection and try again.")
        }
    }

    /// The job has other words than the app's: the person's own, which
    /// nothing replaces but this.
    private var ownPrompt: some View {
        Section {
            Button("Use the app's prompt…") { asksToReplace = true }
                .confirmationDialog("Replace the job's prompt?", isPresented: $asksToReplace, titleVisibility: .visible) {
                    Button("Replace", role: .destructive) { model.change { ($0.isOwn, $0.takesOurs) = (false, true) } }
                } message: {
                    Text("What was written into it by hand goes. Your words above stay, and so does what you liked and turned down.")
                }
        } footer: {
            Text("This job's prompt was changed on your Hermes, so I left it as it is. The app's own can show more, such as cards with dates, numbers and places. To keep yours, copy it from the job first.")
        }
    }

    private func generate() {
        isSending = true
        Task {
            model.follow(appState.quietDigestSource, scope: appState.quietTeamScope)
            let asked = await model.write(request: trimmed)
            isSending = false
            if asked { dismiss() } else { failed = true }
        }
    }
}

/// The same page for the same model: its actions are the shell's own, made
/// anew each time the shell is drawn, and do the same thing.
extension QuietFeedPage: @MainActor Equatable {
    static func == (old: QuietFeedPage, new: QuietFeedPage) -> Bool { old.model === new.model }
}
