#if targetEnvironment(macCatalyst)
import SwiftUI

/// The window under the menu bar's icon.
struct QuietMenuChatScene: Scene {
    static let sceneID = "quiet-menu-chat"
    let dress: (AnyView) -> AnyView

    var body: some Scene {
        WindowGroup(id: Self.sceneID, for: Int.self) { _ in
            dress(AnyView(QuietMenuChatView().background { QuietMenuWindowMark() }))
        }
        .commandsRemoved()
        // No default size: SwiftUI asked for it again each time the kit put
        // the window in its place, a title bar's height too tall.
        // A link, a file or the Dock never brings this one.
        .handlesExternalEvents(matching: [])
    }
}

/// Names the window for the kit to find, and says when it is there.
private struct QuietMenuWindowMark: UIViewRepresentable {
    final class Mark: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else { return }
            scene.title = QuietMacPanels.menuWindowTitle
            scene.titlebar?.titleVisibility = .hidden
            scene.titlebar?.toolbar = nil
            scene.sizeRestrictions?.minimumSize = QuietPanelPlacement.menuMinimum
            QuietMacPanels.shared.menuWindowCame(scene)
        }
    }

    func makeUIView(context: Context) -> Mark {
        let mark = Mark()
        mark.isUserInteractionEnabled = false
        return mark
    }

    func updateUIView(_ mark: Mark, context: Context) {}
}

struct QuietMenuChatView: View {
    @ObservedObject private var model = QuietMenuChat.shared
    @ObservedObject private var pick = QuietMenuChat.shared.pick
    @ObservedObject private var waits = QuietChatWaits.shared

    @ObservedObject private var mail = QuietMailOutbox.shared

    private var appState: AppState { .quiet }

    var body: some View {
        let shown = model.bot
        let name = appState.quietPanelName(shown.bot)
        VStack(spacing: 0) {
            header(shown, name: name)
            if let notice = shown.notice { line(QuietQuickChat.words(for: notice, main: name), symbol: "info.circle") }
            if let chat = model.chat {
                let ask = appState.quietPanelAsk(chat)?.wait
                let card = ask.flatMap(AppState.quietCard)
                QuietMenuTranscript(live: appState.besideChatLive.notice(for: chat), chat: chat, ask: card, isWaiting: ask != nil,
                                    gatewayResolver: appState.keptChatMediaResolver(chat), openChat: openChat)
                    .id(ObjectIdentifier(chat.state))
                    .onChange(of: ask.map { AppState.quietWords(for: $0, name: name) }) { _, words in
                        if let words, model.isOpen { AccessibilityNotification.Announcement(words).post() }
                    }
                    // Its own field went with it, and the next word typed is
                    // for the chat.
                    .onChange(of: card?.id) { _, id in if id == nil, model.isOpen { model.takeCursor() } }
                if card == nil, let wait = appState.quietPanelWait(chat, name: name) { waiting(wait) }
                if !appState.isConnected { line(String(localized: "Connecting…"), symbol: "wifi.slash") }
                if model.mayHaveGone { line(QuietLostSend.words, symbol: "questionmark.circle") }
                QuietMenuField(model: model, appState: appState)
            } else {
                standIn(name)
            }
        }
        .task(id: "\(model.isOpen) \(mail.held)") {
            // Looks again rather than being told, as `QuietMailTelling` does.
            while model.isOpen, !Task.isCancelled, !mail.untold.isEmpty {
                await model.tellAboutMail()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .voiceMessageLockAccessoryHost(recorder: VoiceMessageRecorder.shared)
        .background(QuietTheme.background)
        .tint(QuietTheme.accent)
        .quietMacControls()
        .environment(\.quietComposerFoot, 12)
        .ignoresSafeArea(.container, edges: .top)
        .modifier(QuietMacDropTarget(isEnabled: model.chat != nil) { model.dropped($0) })
    }

    private func header(_ shown: QuietPanelBot, name: String) -> some View {
        HStack(spacing: 8) {
            Menu {
                QuietPanelBotItems(shown: shown.bot) { model.picked($0) }
            } label: {
                HStack(spacing: 8) {
                    QuietAgentFace(identity: appState.quietIdentity(of: shown.bot), diameter: 28)
                    Text(verbatim: name).font(.headline).lineLimit(1)
                    if appState.quietPanelBots.count > 1 {
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(QuietTheme.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .disabled(appState.quietPanelBots.count < 2)
            .foregroundStyle(QuietTheme.textPrimary)
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityHint(Text("Changes the bot shown here"))
            .help(Text("Change bot"))
            Spacer(minLength: 8)
            Button(action: openChat) {
                Image(systemName: "arrow.up.forward.app").font(.body).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(QuietTheme.accent)
            .keyboardShortcut("o")
            .accessibilityLabel(Text("Open in Conduit"))
            .help(Text("Open in Conduit"))
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func line(_ words: String, symbol: String) -> some View {
        Label { Text(verbatim: words) } icon: { Image(systemName: symbol) }
            .font(.footnote)
            .foregroundStyle(QuietTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
    }

    private func waiting(_ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: words).font(.subheadline).lineLimit(3)
            Spacer(minLength: 0)
            Button("Open in Conduit", action: openChat)
                .buttonStyle(.plain)
                .fontWeight(.medium)
                .foregroundStyle(QuietTheme.accent)
        }
        .padding(12)
        .background(QuietTheme.agentBubble, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func standIn(_ name: String) -> some View {
        Group {
            switch model.problem {
            case .signedOut?:
                ContentUnavailableView {
                    Label("Sign in first", systemImage: "person.crop.circle.badge.questionmark")
                } actions: { Button("Open Conduit", action: openChat) }
            case .offline?:
                ContentUnavailableView {
                    Label("Can't reach Hermes", systemImage: "wifi.slash")
                } actions: { Button("Try again") { model.retry() } }
            case .noChat?:
                ContentUnavailableView {
                    Label("No chat yet", systemImage: "bubble.left")
                } description: { Text("Open \(name) in Conduit once, and its chat is here too.") } actions: { Button("Open Conduit", action: openChat) }
            case .unavailable?:
                ContentUnavailableView {
                    Label("Couldn't open this chat", systemImage: "bubble.left")
                } actions: { Button("Open Conduit", action: openChat) }
            case nil:
                ProgressView().controlSize(.small).accessibilityLabel(Text("Opening \(name)'s chat"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func openChat() { if let place = model.place { QuietMacPanels.shared.open(place) } }
}

/// The bots, with their pictures, news and a tick at the one shown.
private struct QuietPanelBotItems: View {
    let shown: String
    let pick: (String) -> Void

    var body: some View {
        let appState = AppState.quiet
        ForEach(appState.quietPanelBots, id: \.name) { bot in
            Toggle(isOn: Binding(get: { AppState.profilesMatch(bot.name, shown) }, set: { _ in pick(bot.name) })) {
                Label {
                    Text(verbatim: bot.displayLabel)
                    if appState.isBotChatUnread(bot) { Text("Unread") }
                } icon: {
                    if let face = QuietMacPanels.shared.faces[bot.name]?.cgImage {
                        Image(uiImage: UIImage(cgImage: face, scale: CGFloat(face.width) / 20, orientation: .up))
                    }
                }
            }
            // The switches of this window's pages leave a menu's rows dead.
            .toggleStyle(.automatic)
            .labelStyle(.titleAndIcon)
        }
    }
}

/// The chat's newest rows, and its reply as it streams.
private struct QuietMenuTranscript: View {
    @ObservedObject var live: BesideChatLive.Chat
    let chat: BackgroundChat
    /// What it waits on, to answer here.
    let ask: ChatMessage?
    /// For that, or for something only the main window can take.
    let isWaiting: Bool
    let gatewayResolver: GatewayMediaDataURLResolver
    let openChat: () -> Void

    @State private var placement = LineBoards.PlacementMemo()
    @State private var gallery = ImageGallerySource()
    @State private var unfolded: Set<String> = []

    var body: some View {
        let state = chat.state
        let isRunning = chat.isRunning
        let settled = chat.newestSettledRows(QuietMenuRows.limit)
        let boards = placement.placement(in: settled)
        let items = QuietMenuRows.items(QuietMenuRows.rows(settled, among: state.messages), hidden: boards.hiddenRows) { $0.tool.flatMap { RichBoard.board(for: $0) } != nil }
        gallery.update { [gatewayResolver, chat] in
            ChatImageGallery.items(in: state.messages, resolver: gatewayResolver, keptChat: chat)
        }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if settled.count == QuietMenuRows.limit {
                    Button("Earlier messages are in Conduit", action: openChat)
                        .buttonStyle(.plain)
                        .font(.footnote)
                        .foregroundStyle(QuietTheme.accent)
                        .frame(maxWidth: .infinity)
                }
                ForEach(items) { item in
                    switch item {
                    case .row(let row): bubble(row)
                    case .work(let rows): work(rows, id: item.id, isLive: isRunning && item.id == items.last?.id)
                    }
                }
                if !state.streamingBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    StreamingBubble(text: state.streamingBuffer, active: isRunning).allowsHitTesting(false)
                } else if isRunning, !isWaiting {
                    ProgressView().controlSize(.small).padding(.leading, 16).accessibilityLabel(Text("Working"))
                }
                // Its own, one ask after another: what was typed for one is no
                // answer to the next.
                if let ask { bubble(ask).id(ask.id) }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(.bottom)
        .environment(\.imageGallery, gallery)
        .chatRowsBeside(profile: chat.runsIn ?? chat.profile, isBusy: isRunning, boards: boards, chat: chat)
        .environment(\.selectableTextDrawsUntilTouched, true)
        .environment(\.gatewayMediaFiles, gatewayResolver)
    }

    @ViewBuilder
    private func bubble(_ row: ChatMessage) -> some View {
        let isAnswered = !QuietMenuRows.isForMainWindow(row)
        MessageBubble(message: row, gatewayResolver: gatewayResolver)
            .equatable()
            .disabled(!isAnswered)
            .allowsHitTesting(isAnswered)
        if !isAnswered {
            Button("Open in Conduit", action: openChat)
                .buttonStyle(.plain)
                .font(.footnote.weight(.medium))
                .foregroundStyle(QuietTheme.accent)
                .padding(.leading, QuietBubbleMetrics.horizontalPadding)
        }
    }

    @ViewBuilder
    private func work(_ rows: [ChatMessage], id: String, isLive: Bool) -> some View {
        let isOpen = unfolded.contains(id)
        Button {
            if isOpen { unfolded.remove(id) } else { unfolded.insert(id) }
        } label: {
            QuietWorkedLabel(seconds: QuietMenuRows.seconds(rows), toolCount: rows.count { $0.role == .tool }, isLive: isLive, isExpanded: isOpen)
        }
        .buttonStyle(.plain)
        if isOpen {
            ForEach(rows) { row in
                // An email draft's earlier save is a step: its card is the newest.
                if QuietMailRow.of(row) != nil { ToolCard(message: row) } else { bubble(row) }
            }
        }
    }
}
#endif
