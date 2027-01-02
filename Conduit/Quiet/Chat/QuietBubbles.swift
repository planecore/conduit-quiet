import SwiftUI

/// Quiet's look for the transcript's leaf rows. Upstream decides which row
/// each message is and keeps its cards; these draw the plain ones.

enum QuietBubbleMetrics {
    static let horizontalPadding: CGFloat = 18
    static let verticalPadding: CGFloat = 14
    /// The transcript sets its rows 18 pt in; Quiet's bubbles sit at 16.
    static let rowInset = QuietTheme.chatMargin - 18
    /// What an agent's bubble leaves free beside it.
    static let agentTrailingGap: CGFloat = 20
    /// What is inside a card, at its widest: as wide as upstream's boards, which stop at 560.
    static let cardWidth = 560 - agentTrailingGap - 2 * rowInset - 2 * horizontalPadding
    static let userLeadingGap: CGFloat = 48
    static let chipOverlap: CGFloat = 14
    /// The small line over a reply, while it works and once it has: one
    /// height, or the reply under it moves as it ends.
    static let stepLineHeight: CGFloat = 28
}

// MARK: - Agent

struct QuietAgentMessage: View {
    let message: ChatMessage
    /// The words to draw when they differ from the message's own (its work
    /// names linked). Copy and Share keep the message's.
    let shownContent: String?
    let gatewayResolver: GatewayMediaDataURLResolver?

    @ObservedObject private var appLinks = QuietAppLinks.shared
    @Environment(\.chatRowState) private var rowState
    @Environment(\.chatRowActions) private var rowActions
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.chatTextSize) private var chatTextSize

    var body: some View {
        HStack(spacing: 0) {
            if let failure = message.turnFailure {
                TurnFailureCard(message: message, failure: failure)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    QuietAgentWords(
                        message: message,
                        source: appLinks.naming(QuietBotNotes.without(shownContent ?? message.content)),
                        gatewayResolver: gatewayResolver,
                        boards: message.role == .assistant ? rowState.placedBoards(in: message.id) : [],
                        sizeCategory: sizeCategory,
                        chatTextSize: chatTextSize
                    )
                    .equatable()
                    .environment(\.quietInBubble, true)
                    QuietLinkCards(source: message.content).padding(.top, 12)
                    // Only the newest reply watches for suggestions: the
                    // store publishes on every keystroke.
                    if message.id == rowState.latestAssistantMessageID, let appState = rowActions?.appState {
                        QuietSuggestedReplies(messageID: message.id, store: appState.predictive, appState: appState)
                            .padding(.top, 12)
                    }
                }
                .modifier(QuietAgentBubble())
                .modifier(QuietMessageMenu(message: message))
                .modifier(QuietReactionChip(message: message))
            }
            Spacer(minLength: QuietBubbleMetrics.agentTrailingGap)
        }
        .padding(.horizontal, QuietBubbleMetrics.rowInset)
    }
}

private struct QuietAgentWords: View, Equatable {
    let message: ChatMessage
    let source: String
    let gatewayResolver: GatewayMediaDataURLResolver?
    let boards: [String]
    let sizeCategory: ContentSizeCategory
    let chatTextSize: ChatTextAppearance

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.source == rhs.source && lhs.gatewayResolver === rhs.gatewayResolver
            && lhs.boards == rhs.boards && lhs.sizeCategory == rhs.sizeCategory && lhs.chatTextSize == rhs.chatTextSize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if boards.isEmpty {
                if let closing = QuietClosingQuestion.split(source) {
                    words(closing.body)
                    // The page's separator all but vanishes on the bubble's grey.
                    QuietTheme.textSecondary.opacity(0.45).frame(height: 1)
                    words(closing.question)
                } else if !source.isEmpty {
                    words(source)
                }
            } else {
                let pieces = TranscriptDirectives.pieces(in: source, placing: boards)
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                    switch piece {
                    case .text(let text): words(text)
                    case .board(let id): PlacedBoardView(id: id, reply: message.id)
                    }
                }
            }
            if let code = message.code { ChatCodeBlock(source: code) }
        }
        // A page in a reply is a picture of itself: a tap opens it whole.
        .environment(\.inlinePreviewInteractionEnabled, false)
    }

    @ViewBuilder
    private func words(_ source: String) -> some View {
        let text = MarkdownText(
            source: source,
            gatewayMediaDataURL: gatewayResolver.map { resolver in
                { path in await resolver.dataURL(for: path) }
            }
        )
        // A bubble is as wide as its words. Finding that out sets the whole
        // text once more on one endless line, which for a long reply was a
        // seventh of what a row cost to come on screen: one with a line that
        // wraps anyway fills the row, and isn't measured for it.
        if QuietBubbleMetrics.fillsRow(source) {
            text
        } else {
            HugsIdealWidth { text }
        }
    }
}

extension QuietBubbleMetrics {
    /// A line this long is wider than any bubble, whatever it says.
    static let wrapsFrom = 170
    /// A reply this long fills its row, written or being written.
    static let fillsFrom = 600

    /// Whether some line of `source` is sure to wrap in a bubble. A link's
    /// address isn't shown, so it isn't counted.
    static func fillsRow(_ source: String) -> Bool {
        guard source.utf8.count > wrapsFrom else { return false }
        // A long reply fills the row while it is written, whatever its
        // lines, so it does once it is done: one of many short lines (a
        // count, a table) shrank to its words as it ended or was stopped.
        if source.utf8.count >= fillsFrom { return true }
        for line in source.split(whereSeparator: \.isNewline) where line.utf8.count > wrapsFrom {
            var shown = 0
            var inAddress = false
            var last: Character = " "
            for character in line {
                if inAddress {
                    if character == ")" { inAddress = false }
                } else if character == "(", last == "]" {
                    inAddress = true
                } else {
                    shown += 1
                    if shown > wrapsFrom { return true }
                }
                last = character
            }
        }
        return false
    }
}

/// Something the agent says that isn't a plain reply, in a bubble like one.
struct QuietAgentRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            content.modifier(QuietAgentBubble())
            Spacer(minLength: QuietBubbleMetrics.agentTrailingGap)
        }
        .padding(.horizontal, QuietBubbleMetrics.rowInset)
    }
}

struct QuietAgentBubble: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, QuietBubbleMetrics.horizontalPadding)
            .padding(.vertical, QuietBubbleMetrics.verticalPadding)
            .background(
                QuietTheme.agentBubble,
                in: RoundedRectangle(cornerRadius: QuietTheme.bubbleRadius, style: .continuous)
            )
    }
}

/// The reply while it is written, in the bubble it settles into.
struct QuietStreamingMessage: View {
    let text: String
    let active: Bool
    let gatewayMediaDataURL: (String) async -> String?

    private var words: some View {
        StreamingText(text: text, active: active, gatewayMediaDataURL: gatewayMediaDataURL)
    }

    var body: some View {
        HStack(spacing: 0) {
            // As wide as its words, as the reply it becomes: a short one
            // doesn't fill the row and then shrink. A long one fills the row
            // anyway, and isn't measured a second time at every word.
            Group {
                // By the one rule the finished reply goes by.
                if QuietBubbleMetrics.fillsRow(text) {
                    words
                } else {
                    HugsIdealWidth { words }
                }
            }
            .modifier(QuietAgentBubble())
            Spacer(minLength: QuietBubbleMetrics.agentTrailingGap)
        }
        .padding(.horizontal, QuietBubbleMetrics.rowInset)
    }
}

/// The agent is at work and has said nothing yet.
struct QuietWorkingRow: View {
    /// What it is doing, for VoiceOver.
    let phrase: String
    /// The reply is going to another device: said, since none comes here.
    let isElsewhere: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var dotSize: CGFloat = 6

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if isElsewhere {
                    Text(verbatim: phrase).foregroundStyle(QuietTheme.textSecondary)
                } else {
                    QuietWorkingDots(moves: !reduceMotion, size: dotSize)
                        .fixedSize()
                        .frame(minHeight: 24)
                }
            }
            .modifier(QuietAgentBubble())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, QuietBubbleMetrics.rowInset)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: phrase))
    }
}

/// Three dots that take turns. Core Animation moves them, so a long reply
/// costs the app nothing: the system's own symbol effect draws every frame
/// in the app, an eighth of a core for as long as the agent works.
private struct QuietWorkingDots: UIViewRepresentable {
    let moves: Bool
    let size: CGFloat

    func makeUIView(context: Context) -> Dots { Dots() }

    func updateUIView(_ view: Dots, context: Context) {
        guard view.moves != moves || view.size != size else { return }
        view.moves = moves
        view.size = size
        view.invalidateIntrinsicContentSize()
        view.setNeedsLayout()
        view.animate()
    }

    final class Dots: UIView {
        var moves = false
        var size: CGFloat = 0
        private let dots = (0..<3).map { _ in UIView() }

        override init(frame: CGRect) {
            super.init(frame: frame)
            for dot in dots {
                dot.backgroundColor = UIColor(QuietTheme.textSecondary)
                addSubview(dot)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var intrinsicContentSize: CGSize { CGSize(width: size * 5, height: size) }

        override func layoutSubviews() {
            super.layoutSubviews()
            for (index, dot) in dots.enumerated() {
                dot.frame = CGRect(x: CGFloat(index) * size * 2, y: (bounds.height - size) / 2, width: size, height: size)
                dot.layer.cornerRadius = size / 2
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            animate()
        }

        func animate() {
            for (index, dot) in dots.enumerated() {
                dot.layer.removeAllAnimations()
                guard moves, window != nil else { continue }
                let turn = CAKeyframeAnimation(keyPath: "opacity")
                turn.values = [0.3, 1, 0.3, 0.3]
                turn.keyTimes = [0, 0.25, 0.5, 1]
                turn.duration = 1.2
                turn.repeatCount = .infinity
                turn.isRemovedOnCompletion = false
                turn.timeOffset = 1.2 - Double(index) * 0.2
                dot.layer.add(turn, forKey: "turn")
            }
        }
    }
}

/// A turn's work, folded: "Worked for 12s · 3 tools".
struct QuietWorkedLabel: View {
    let seconds: TimeInterval?
    let toolCount: Int
    let isLive: Bool
    let isExpanded: Bool

    private var time: String? { ChatStepTiming.text(seconds) }

    private var title: String {
        guard let time else {
            return isLive ? AppLocalization.string("Working…") : AppLocalization.string("Worked", table: .chat)
        }
        return isLive
            ? AppLocalization.string("Working for \(time)", table: .chat)
            : AppLocalization.string("Worked for \(time)", table: .chat)
    }

    private var words: String {
        toolCount == 0 ? title : title + " · " + AppLocalization.string("\(toolCount) tools")
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: words).monospacedDigit()
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .foregroundStyle(QuietTheme.textSecondary)
        .padding(.horizontal, QuietBubbleMetrics.horizontalPadding + QuietBubbleMetrics.rowInset)
        .frame(minHeight: QuietBubbleMetrics.stepLineHeight)
        .contentShape(Rectangle())
    }
}

// MARK: - Person

struct QuietUserMessage: View {
    let message: ChatMessage
    let gatewayResolver: GatewayMediaDataURLResolver?
    /// Who wrote it, when it came through a channel from someone else.
    var inboundAuthor: String?

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.chatTextSize) private var chatTextSize

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: QuietBubbleMetrics.userLeadingGap)
            VStack(alignment: .trailing, spacing: 4) {
                if let inboundAuthor { InboundDMAuthorLabel(name: inboundAuthor) }
                UserMessageContent(
                    message: message,
                    gatewayResolver: gatewayResolver,
                    sizeCategory: sizeCategory,
                    chatTextSize: chatTextSize
                )
                .equatable()
                .environment(\.quietOwnMessage, true)
                .modifier(QuietMessageMenu(message: message))
                .modifier(QuietReactionChip(message: message))
            }
        }
        .padding(.horizontal, QuietBubbleMetrics.rowInset)
    }
}

/// The bubble of a sent message: its quotes, words, recording and files.
struct QuietUserWords: View {
    let message: ChatMessage
    let gatewayResolver: GatewayMediaDataURLResolver?

    var body: some View {
        let parts = QuotedPartsEnvelope.parse(message.content)
        let reply = parts == nil ? ReplyQuoteEnvelope.parse(message.content) : nil
        let text = parts?.message ?? reply?.message ?? message.content
        let voice = VoiceMessage.parse(text)
        let words = QuietBotNotes.without(voice?.transcript ?? text)
        VStack(alignment: .leading, spacing: 10) {
            if let parts {
                QuotedPartsCards(parts: parts.parts, quotedIn: message.id)
            } else if let reply {
                ReplyReferenceQuoteCard(quote: reply.quote, quotedIn: message.id)
            }
            if voice != nil { files }
            if words.contains(where: { !$0.isWhitespace }) {
                HugsIdealWidth {
                    MarkdownText(source: words)
                }
                if voice == nil { QuietLinkCards(source: words) }
            }
            if voice == nil { files }
        }
        .padding(.horizontal, QuietBubbleMetrics.horizontalPadding)
        .padding(.vertical, QuietBubbleMetrics.verticalPadding)
        .background(
            QuietTheme.userBubble,
            in: RoundedRectangle(cornerRadius: QuietTheme.bubbleRadius, style: .continuous)
        )
        .background { if SentBubbleMark.isLocal(message.id) { SentBubbleMark() } }
    }

    private var files: some View {
        UserAttachmentPreviews(message: message, gatewayResolver: gatewayResolver, onAccent: false)
    }
}

// MARK: - Around a bubble

/// Copy, Reply, Edit, React and Share, on a long press.
struct QuietMessageMenu: ViewModifier {
    let message: ChatMessage

    @Environment(\.chatRowState) private var rowState
    @Environment(\.chatRowActions) private var rowActions
    @State private var selects = false

    private var text: String {
        message.role == .user ? UserMessageCopyButton.copyText(for: message) : message.content
    }

    func body(content: Content) -> some View {
        content
            .contentShape(
                .contextMenuPreview,
                QuietPreviewShape()
            )
            .contextMenu {
                QuietMenuItems {
                    if let appState = rowActions?.appState {
                        if message.role != .user, rowState.canReact(to: message) {
                            if QuietMac.isMac {
                                // A Mac's menu draws a palette as one empty row.
                                Menu("React", systemImage: "face.smiling") {
                                    ForEach(MessageReaction.tapbacks.prefix(4), id: \.self) { emoji in
                                        Button(emoji) { Task { await appState.react(to: message.id, with: emoji) } }
                                    }
                                }
                            } else {
                                ControlGroup {
                                    ForEach(MessageReaction.tapbacks.prefix(4), id: \.self) { emoji in
                                        Button(emoji) { Task { await appState.react(to: message.id, with: emoji) } }
                                    }
                                }
                                .controlGroupStyle(.palette)
                            }
                        }
                        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                        // A finger held on the words opens this menu, so it
                        // can't start a selection in them: the words stand
                        // alone on a sheet, where it can. A pointer selects
                        // in the chat itself.
                        if !QuietMac.isMac {
                            Button("Select Text", systemImage: "character.cursor.ibeam") { selects = true }
                        }
                        Button("Reply", systemImage: "arrowshape.turn.up.left") {
                            if message.role == .user {
                                appState.quoteOwnMessageIntoComposer(message)
                            } else {
                                appState.replyInComposer(to: message)
                            }
                        }
                        .disabled(!rowState.canQuoteIntoComposer)
                        if message.role == .user, UserMessageMoreMenu(message: message).canEdit {
                            Button("Edit", systemImage: "pencil") { QuietMessageEditing.shared.request = message }
                                .disabled(rowState.isBusy || rowState.isOffline || !rowState.canQuoteIntoComposer)
                        }
                        ShareLink(item: text)
                    }
                }
            }
            .sheet(isPresented: $selects) {
                QuietStepSheet(title: AppLocalization.string("Select Text")) {
                    MarkdownText(source: text)
                }
            }
    }
}

/// The reactions, over the bubble's lower edge.
private struct QuietReactionChip: ViewModifier {
    let message: ChatMessage

    @Environment(\.chatRowState) private var rowState

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                if !message.reactions.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(MessageReactionChips.groups(for: message.reactions), id: \.emoji) { group in
                            Text(verbatim: group.count > 1 ? "\(group.emoji) \(group.count)" : group.emoji)
                        }
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(QuietTheme.agentBubble, in: Capsule())
                    .padding(2)
                    .background(QuietTheme.background, in: Capsule())
                    .offset(x: -10, y: QuietBubbleMetrics.chipOverlap)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("Reactions"))
                    .accessibilityValue(Text(verbatim: message.reactions.map(\.emoji).joined(separator: " ")))
                }
            }
            .padding(.bottom, message.reactions.isEmpty ? 0 : QuietBubbleMetrics.chipOverlap)
    }
}

// MARK: - The rest

/// What the system or a command said: small, centered, no card.
struct QuietSystemLine: View {
    let text: String
    var gatewayResolver: GatewayMediaDataURLResolver?

    var body: some View {
        // Faded, not colored: upstream caches its Markdown by its own colors.
        MarkdownText(source: text, gatewayMediaDataURL: gatewayResolver.map { resolver in
            { path in await resolver.dataURL(for: path) }
        })
            .opacity(0.6)
            .environment(\.chatTextSize, ChatTextAppearance(size: .smaller, style: .standard))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, QuietBubbleMetrics.horizontalPadding + QuietBubbleMetrics.rowInset)
    }
}

struct QuietEmptyChat: View {
    /// Where the name over a phone's chat ends, with its second line.
    nonisolated private static let nameFoot: CGFloat = 184
    /// A Duo's keyboard leaves about half as much room as another iPhone's.
    /// Read, not heard of: New Chat brings this page up with the keyboard
    /// already there.
    private var isShort: Bool { QuietKeyboard.shared.top.map { $0 < 460 } ?? false }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "bubble.left")
                .font(.system(size: 48))
                .foregroundStyle(QuietTheme.textSecondary.opacity(0.6))
                .accessibilityHidden(true)
                // Gone before it slides under the bot's name, as a long
                // draft over the keyboard pushes the two up there.
                .visualEffect { [isShort] picture, proxy in
                    picture.opacity(isShort || proxy.frame(in: .global).minY >= Self.nameFoot ? 1 : 0)
                }
            Text("What's on your mind?")
                .font(.title2.bold())
                .foregroundStyle(QuietTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        // The chat keeps 60 points over and under this. Without the room for
        // them, it would scroll up under the bot's name.
        .padding(.vertical, isShort ? -34 : 24)
        .offset(y: isShort ? 7 : 0)
    }
}

/// Something to allow or not, asked in the chat. Once answered, only what
/// was decided stays.
struct QuietApprovalMessage: View {
    let message: ChatMessage

    var body: some View {
        if let approval = QuietActivity.approval(message) {
            QuietAgentRow { QuietApprovalRow(approval: approval) }
        } else if let answered = message.approval {
            QuietApprovalReceipt(message: message, approval: answered)
        }
    }

    private static var answeredElsewhere: String { AppLocalization.string("This approval was answered elsewhere.") }
    private static var noLongerActive: String { AppLocalization.string("This approval is no longer active.") }

    static func outcome(_ approval: ApprovalActivity) -> String {
        switch approval.status {
        case .approved: String(localized: "You allowed this")
        case .rejected: String(localized: "You didn't allow this")
        // Hermes says more than that when it was answered on another device,
        // or its turn ended.
        default: [answeredElsewhere, noLongerActive].first { $0 == approval.error } ?? String(localized: "This wasn't answered in time")
        }
    }
}

/// What a message shows over its menu. The system shrinks the whole message
/// to fit: one of a hundred lines became a sliver nobody could read. A tall
/// one shows its first lines, at their size.
struct QuietPreviewShape: Shape {
    static let tallest: CGFloat = 360

    func path(in rect: CGRect) -> Path {
        let shown = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.height, Self.tallest))
        return RoundedRectangle(cornerRadius: QuietTheme.bubbleRadius, style: .continuous).path(in: shown)
    }
}
