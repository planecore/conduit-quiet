import SwiftUI

/// One small line for something the agent did. Its words and results open
/// in a sheet, so the chat stays a conversation.
struct QuietStepLine: View {
    enum Trailing: Equatable {
        /// Opens a sheet.
        case opens
        /// Folds what is under it.
        case folds(isExpanded: Bool)
    }

    var symbol: String?
    let title: String
    var subject: String?
    var time: String?
    var isRunning = false
    var trailing = Trailing.opens
    /// One of a few under a line that names them.
    var isBullet = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var iconWidth: CGFloat = 20

    private var isExpanded: Bool { trailing == .folds(isExpanded: true) }

    private var words: Text {
        let title = Text(verbatim: title).foregroundStyle(QuietTheme.textPrimary.opacity(0.8))
        guard let subject, !subject.isEmpty else { return title }
        return Text("\(title)  \(Text(verbatim: subject).foregroundStyle(QuietTheme.textSecondary))")
    }

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(isBullet ? .system(size: 4) : .footnote)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
            }
            words
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .multilineTextAlignment(.leading)
            if isRunning {
                ProgressView().controlSize(.mini)
            } else if let time {
                Text(verbatim: time).monospacedDigit().layoutPriority(1)
            }
            Image(systemName: "chevron.forward")
                .font(.caption2.weight(.semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .foregroundStyle(QuietTheme.textSecondary)
        .padding(.horizontal, QuietBubbleMetrics.horizontalPadding + QuietBubbleMetrics.rowInset)
        .frame(minHeight: QuietBubbleMetrics.stepLineHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tools

/// A tool the agent used: what it did on one line, what went in and came
/// out in a sheet.
struct QuietToolRow: View {
    let message: ChatMessage
    let label: ChatStepLabel
    let gatewayResolver: GatewayMediaDataURLResolver?

    @Environment(\.chatRowActions) private var rowActions
    @Environment(\.chatRowState) private var rowState
    @State private var isOpen = false

    var body: some View {
        if let tool = message.tool {
            let title = title(tool)
            Button { isOpen = true } label: {
                QuietStepLine(
                    symbol: ChatStepStyle(toolName: tool.name).symbol,
                    title: title,
                    subject: Self.subject(of: tool, label: label),
                    time: ChatStepTiming.text(tool.duration),
                    isRunning: tool.status == .running
                )
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $isOpen) {
                QuietStepSheet(title: title) {
                    QuietToolDetail(messageID: message.id, tool: tool, label: label, gatewayResolver: gatewayResolver)
                }
            }
        }
    }

    private func title(_ tool: ToolActivity) -> String {
        let isRunning = tool.status == .running
        let work = BotWorkCall.parse(toolName: tool.name, input: tool.input, output: tool.output)
        if let title = work?.title(running: isRunning) { return title }
        guard let delivery = BotTeammateMessages.delivery(of: tool) else {
            return isRunning ? label.runningTitle : label.doneTitle
        }
        // The name lands with the roster.
        let _ = rowState.botLabels
        let name = BotTeammateMessages.displayName(for: delivery.target, in: rowActions?.appState.shownBotRoster ?? [])
        return isRunning
            ? AppLocalization.string("Messaging \(name)…", table: .chat)
            : AppLocalization.string("Messaged \(name)", table: .chat)
    }

    /// What the step was about, in words: raw JSON is only in the sheet.
    static func subject(of tool: ToolActivity, label: ChatStepLabel) -> String? {
        let place = ChatStepPlace(input: tool.input, output: tool.status == .running ? nil : tool.output)
        let about = [
            BotTeammateMessages.delivery(of: tool)?.message.flatMap { ChatStepSubject.line(from: $0) },
            label.subjectLine,
            ChatStepSubject.line(from: tool.input),
            ChatStepSubject.line(from: tool.output),
        ]
        .lazy.compactMap { $0 }
        .first { !$0.hasPrefix("{") && !$0.hasPrefix("[") }
        let parts = [place?.title, about].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private struct QuietToolDetail: View {
    let messageID: String
    let tool: ToolActivity
    let label: ChatStepLabel
    let gatewayResolver: GatewayMediaDataURLResolver?

    @Environment(\.chatRowActions) private var rowActions
    @Environment(\.chatRowsKeptChat) private var keptChat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: tool.name).font(.footnote.monospaced())
            if let detail = label.detail { Text(verbatim: detail).font(.footnote) }
        }
        .foregroundStyle(QuietTheme.textSecondary)

        if let appState = rowActions?.appState {
            if let work = BotWorkCall.parse(toolName: tool.name, input: tool.input, output: tool.output),
               let session = work.sessionID, let ref = work.ref {
                Button(AppLocalization.string("Open \(ref)")) {
                    QuietMainWindow.show(from: keptChat) { open(session, profile: work.profile, in: appState) }
                }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
            if tool.status == .complete, let delivery = BotTeammateMessages.delivery(of: tool), let reply = delivery.reply {
                TeammateMessageNote(
                    inbound: BotTeammateMessages.Inbound(
                        sender: BotTeammateMessages.displayName(for: delivery.target, in: appState.shownBotRoster),
                        handle: delivery.target,
                        body: reply
                    ),
                    roster: appState.shownBotRoster,
                    appState: appState,
                    disclosureID: messageID + "#teammate-reply"
                )
            }
        }
        if tool.status == .complete, let shown = ToolResultPresentation.cached(
            toolName: tool.name, input: tool.input, output: tool.output
        ) {
            ToolResultBodyView(presentation: shown, gatewayResolver: gatewayResolver)
        }
        if let input = tool.input, !input.isEmpty {
            QuietRawText(title: AppLocalization.string("Input"), text: input)
        }
        if let output = tool.output, !output.isEmpty {
            QuietRawText(title: AppLocalization.string("Output"), text: output)
        }
    }

    private func open(_ session: String, profile: String?, in appState: AppState) {
        QuietChatTrail.shared.willOpen(in: appState)
        if let farID = appState.farChatDashboardID {
            _ = appState.openFarWorkstreamInPlace(session, profile: profile ?? appState.composerOwnerProfile, in: farID)
        } else {
            appState.openAppLink(.session(id: session, profile: profile))
        }
    }
}

/// What a tool was given or gave back, word for word.
private struct QuietRawText: View {
    let title: String
    let text: String

    @Environment(\.sizeCategory) private var sizeCategory
    @State private var copied = false

    private var shown: String { ToolResultPresentation.cachedPrettyJSON(text) ?? text }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: title).foregroundStyle(QuietTheme.textSecondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = shown
                    Haptics.light()
                    copied = true
                } label: {
                    Label("Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderless)
            }
            .font(.subheadline)
            SelectableTextView(
                text: ToolCard.truncateForDisplay(shown, maxLines: ToolResultPresentation.displayLineLimit),
                font: .monospacedSystemFont(
                    ofSize: UIFont.preferredFont(
                        forTextStyle: .footnote,
                        compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(sizeCategory))
                    ).pointSize,
                    weight: .regular
                ),
                textColor: .label,
                maximumNumberOfLines: 0
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(QuietTheme.agentBubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

/// The sheet every small line opens.
struct QuietStepSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, QuietTheme.pageMargin)
                    .padding(.vertical, 12)
            }
            .quietSheetMargins()
            .background(QuietTheme.background)
            .navigationTitle(Text(verbatim: title))
            .navigationBarTitleDisplayMode(.inline)
            .quietSheetToolbar {
                ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { dismiss() } }
            }
        }
        .tint(QuietTheme.accent)
        .presentationDetents([.medium, .large])
        .quietGrabber(.visible)
    }
}

// MARK: - Thoughts and notes

struct QuietThoughtRow: View {
    let message: ChatMessage
    var isStreaming = false

    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            QuietStepLine(
                symbol: ChatStepStyle.thinking.symbol,
                title: AppLocalization.string("Thinking"),
                time: ChatStepTiming.text(message.stepDuration),
                isRunning: isStreaming
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) {
            QuietStepSheet(title: AppLocalization.string("Thinking")) {
                SelectableTextView(text: message.content, font: .preferredFont(forTextStyle: .body), textColor: .label)
            }
        }
    }
}

/// What the agent said between two steps.
struct QuietProgressNote: View {
    let message: ChatMessage
    let gatewayResolver: GatewayMediaDataURLResolver?

    var body: some View {
        QuietSystemLine(text: message.content, gatewayResolver: gatewayResolver)
            .modifier(QuietMessageMenu(message: message))
            .padding(.vertical, 6)
    }
}

// MARK: - Reviews and reports

/// What the agent kept from the chat. Two or more in a row fold behind one
/// line, as upstream's do.
struct QuietReviewMessage: View {
    let review: ReviewActivity
    let timestamp: String
    let placement: ChatReviewPlacement?

    @Environment(\.chatRowDisclosure) private var disclosure

    var body: some View {
        if let placement, placement.run.count >= 2, placement.index == 0, let disclosure {
            QuietReviewRun(run: placement.run, disclosure: disclosure, toggles: disclosure.groupToggles) {
                QuietReviewRow(review: review, timestamp: timestamp, isInRun: true)
            }
        } else {
            QuietReviewRow(review: review, timestamp: timestamp, isInRun: (placement?.run.count ?? 0) >= 2)
        }
    }
}

private struct QuietReviewRun<First: View>: View {
    let run: ChatReviewRun
    let disclosure: ChatRowDisclosure
    @ObservedObject var toggles: ChatStepGroupToggles
    @ViewBuilder let first: First

    var body: some View {
        let isExpanded = disclosure.isGroupExpanded(run.id, default: false)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(ConduitMotion.response) { disclosure.willToggleGroup(run.id, to: !isExpanded) }
            } label: {
                QuietStepLine(
                    symbol: QuietReviewRow.symbol,
                    title: AppLocalization.string("\(run.count) self-improvement reviews"),
                    trailing: .folds(isExpanded: isExpanded)
                )
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            if isExpanded { first.transition(.rowFoldSwap) }
        }
    }
}

private struct QuietReviewRow: View {
    static let symbol = "sparkles"

    let review: ReviewActivity
    let timestamp: String
    /// The line above says what these are, so a row says only what changed.
    let isInRun: Bool

    @State private var isOpen = false

    var body: some View {
        let summary = MessageNormalizer.localizedReviewSummary(review.summary)
        Button { isOpen = true } label: {
            let line = summary.replacingOccurrences(of: "\n", with: " ")
            if isInRun {
                QuietStepLine(symbol: "circle.fill", title: line, isBullet: true)
            } else {
                QuietStepLine(symbol: Self.symbol, title: String(localized: "Self-improvement review"), subject: line)
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) {
            QuietStepSheet(title: String(localized: "Self-improvement review")) {
                QuietReviewDetail(review: review, summary: summary, timestamp: timestamp)
            }
        }
    }
}

private struct QuietReviewDetail: View {
    let review: ReviewActivity
    let summary: String
    let timestamp: String

    @Environment(\.chatRowActions) private var rowActions
    @Environment(\.chatRowState) private var rowState
    @Environment(\.chatRowsKeptChat) private var keptChat
    @Environment(\.dismiss) private var dismiss
    /// What the host kept about this review; nil until read, or when it
    /// kept nothing.
    @State private var changes: [ReviewChange]?
    @State private var opened: ReviewChange?

    var body: some View {
        Text(verbatim: summary).font(.body).textSelection(.enabled)
        ForEach(Array((review.details ?? []).enumerated()), id: \.offset) { _, detail in
            if !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.callout)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .textSelection(.enabled)
            }
        }
        if let changes, !changes.isEmpty { ReviewChangesList(changes: changes) { opened = $0 } }
        if let session = review.fullSessionId, !session.isEmpty, let appState = rowActions?.appState {
            Button("Open full review") {
                dismiss()
                QuietMainWindow.show(from: keptChat) { appState.requestOpenSession(session) }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
        Color.clear.frame(height: 0)
            .task(id: rowState.reviewChanges) { await readChanges() }
            .sheet(item: $opened) { change in
                if let appState = rowActions?.appState {
                    ReviewChangeFileSheet(change: change, profile: appState.reviewChangesProfile)
                        .environmentObject(appState)
                }
            }
    }

    private func readChanges() async {
        guard let appState = rowActions?.appState,
              let time = ReviewChanges.readsChanges(asked: changes != nil, hostKeeps: rowState.reviewChanges,
                                                    timestamp: timestamp) else { return }
        let date: Date?
        switch time {
        case .unreadable: return
        case .none: date = nil
        case .at(let moment): date = moment
        }
        changes = await appState.loadReviewChanges(summary: review.summary, at: date)
    }
}

/// Background agents finished: one line, each result in the sheet.
struct QuietDelegationRow: View {
    let message: ChatMessage
    let report: DelegationReport

    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            QuietStepLine(symbol: "person.2", title: message.content.replacingOccurrences(of: "\n", with: " "))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) {
            QuietStepSheet(title: String(localized: "Background work")) {
                DelegationReportCard(message: message, report: report)
            }
        }
    }
}

/// Work the agent did in a thread of its own, back in the chat with what it
/// found. The thread's own card follows it.
struct QuietWorkResult: View {
    let ref: String
    let text: String
    let gatewayResolver: GatewayMediaDataURLResolver?

    @State private var isOpen = false

    private var isLong: Bool { text.count > WorkResultCard.foldsAt }

    private var whole: some View {
        MarkdownText(source: text, gatewayMediaDataURL: gatewayResolver.map { resolver in
            { path in await resolver.dataURL(for: path) }
        })
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        let title = AppLocalization.string("\(ref) finished")
        QuietAgentRow {
            VStack(alignment: .leading, spacing: 8) {
                Label { Text(verbatim: title) } icon: { Image(systemName: "checkmark.circle") }
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                if isLong {
                    Text(BotWorkLook.rendered(text)).font(.body).lineLimit(8)
                    Button(AppLocalization.string("Show all")) { isOpen = true }.font(.body)
                } else {
                    whole
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $isOpen) { QuietStepSheet(title: title) { whole } }
    }
}
