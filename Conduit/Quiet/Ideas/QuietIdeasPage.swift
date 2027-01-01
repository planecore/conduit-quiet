import SwiftUI

/// What the agent could do next, under the themes it gave them.
struct QuietIdeasPage: View {
    @ObservedObject var model: QuietIdeasModel
    @ObservedObject private var digest: QuietDigestModel
    let showChat: () -> Void

    private var appState: AppState { .quiet }
    @State private var seen: Facts?
    private var facts: Facts { seen ?? Facts(appState) }

    /// What the page reads of AppState (`quietReads`).
    private struct Facts: Equatable {
        let team: [QuietTeammate]
        let page: String

        @MainActor init(_ appState: AppState) {
            team = appState.quietTeam
            page = appState.quietPageKey
        }
    }
    @State private var opened: QuietIdea?
    @State private var isStarting = false
    @State private var startFailed = false
    /// Said once, after More like this: nothing on the page changes.
    @State private var showsNoted = false

    init(model: QuietIdeasModel, showChat: @escaping () -> Void) {
        self.model = model
        digest = model.digest
        self.showChat = showChat
    }

    var body: some View {
        let sections = QuietIdea.sections(runs: digest.runs, cards: model.cards, brief: digest.brief)
        QuietPageList(title: "Ideas") {
            Text(facts.team.count > 1
                 ? "We're always thinking about new ways to help you. Our favorite ideas show up here."
                 : "I'm always thinking about new ways to help you. I'll surface my favorite ideas here.")
                .font(.body)
                .foregroundStyle(QuietTheme.textSecondary)
                .quietRow(top: 2, bottom: 20)
            if digest.isWriting {
                Text("Thinking of some. This can take a few minutes.")
                    .font(.subheadline)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .quietRow(bottom: 16)
            }
            if sections.isEmpty { empty.quietRow(top: 8) }
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if !QuietMac.isMac { QuietHairline() }
                    Text(verbatim: section.title)
                        .font(.title2.bold())
                        .quietNaturalSide(of: section.title)
                        .padding(.top, QuietMac.isMac ? 8 : 20)
                        .padding(.bottom, QuietMac.isMac ? 10 : 4)
                        .accessibilityAddTraits(.isHeader)
                }
                .quietRow()
                if QuietMac.isMac {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                        ForEach(section.ideas) { card($0) }
                    }
                    .quietRow(bottom: 16)
                } else {
                    ForEach(section.ideas) { idea in
                        row(idea, isLast: idea == section.ideas.last).quietRow()
                    }
                }
            }
        }
        .refreshable { await model.load(appState) }
        .quietReads($seen, Facts.init)
        .task(id: facts.page) { await model.load(appState) }
        .sheet(item: $opened) { idea in
            QuietIdeaDetail(idea: idea) { choice in
                opened = nil
                choose(choice, idea)
            }
        }
        .overlay(alignment: .bottom) {
            if showsNoted {
                Text("Noted. I'll look for more like it.")
                    .font(.subheadline)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .quietGlass(in: Capsule(), interactive: false)
                    .padding(.bottom, 16)
                    .transition(.opacity)
            }
        }
        .animation(QuietTheme.motion, value: showsNoted)
        .task(id: showsNoted) {
            guard showsNoted else { return }
            AccessibilityNotification.Announcement(String(localized: "Noted. I'll look for more like it.")).post()
            try? await Task.sleep(for: .seconds(2.5))
            showsNoted = false
        }
        .alert("Couldn't do that", isPresented: failure) {} message: {
            Text("Check your connection and try again.")
        }
        .alert("Couldn't start right now", isPresented: $digest.runFailed) {} message: {
            Text("It's set up, and will think of some by itself in the morning.")
        }
    }

    /// Named only where there is more than one.
    private func agentName(_ idea: QuietIdea) -> String? {
        let team = facts.team
        guard team.count > 1, let agent = idea.agent else { return nil }
        return team.first { AppState.profilesMatch($0.id, agent) }?.name
    }

    private var failure: Binding<Bool> {
        Binding(
            get: { digest.saveFailed || model.actionFailed || startFailed },
            set: { if !$0 { digest.saveFailed = false; model.actionFailed = false; startFailed = false } }
        )
    }

    private func row(_ idea: QuietIdea, isLast: Bool) -> some View {
        VStack(spacing: 0) {
            button(idea) {
                QuietItemLayout(emoji: idea.emoji, symbol: Self.symbol) { words(idea) }
                    .padding(.vertical, 16)
                    .contentShape(Rectangle())
            }
            if !isLast { QuietHairline() }
        }
    }

    /// A Mac's window has room for a few beside each other.
    private func card(_ idea: QuietIdea) -> some View {
        button(idea) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: idea.emoji ?? "💡").font(.system(size: 30)).padding(.bottom, 4).accessibilityHidden(true)
                words(idea)
            }
            .quietMacCard(QuietTheme.cover(for: idea.emoji ?? Self.symbol).opacity(0.75))
        }
    }

    private static let symbol = "calendar.badge.plus"

    private func button(_ idea: QuietIdea, @ViewBuilder label: () -> some View) -> some View {
        Button { opened = idea } label: { label() }
            .buttonStyle(.plain)
            .contextMenu {
                QuietMenuItems {
                    ForEach(QuietIdeaChoice.offered(for: idea)) { choice in
                        Button { choose(choice, idea) } label: { Label(choice.title, systemImage: choice.symbol) }
                    }
                }
            }
    }

    @ViewBuilder
    private func words(_ idea: QuietIdea) -> some View {
        Text(verbatim: idea.title).font(.headline).quietNaturalSide(of: idea.title)
        if !idea.body.isEmpty {
            Text(verbatim: idea.body)
                .font(.body)
                .foregroundStyle(QuietTheme.textSecondary)
                .lineLimit(4)
                .quietNaturalSide(of: idea.body)
        }
        if let agent = agentName(idea) {
            Text(verbatim: agent)
                .font(.footnote)
                .foregroundStyle(QuietTheme.textSecondary)
                .quietNaturalSide(of: idea.title)
        }
    }

    @ViewBuilder
    private var empty: some View {
        if digest.phase == .failed {
            ContentUnavailableView {
                Label("Couldn't get my ideas", systemImage: "wifi.exclamationmark")
            } actions: {
                Button("Try again") { Task { await model.load(appState) } }
            }
        } else if !model.hasLoaded, !digest.isWriting {
            // Being read: the page was its heading alone until the list came.
            ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
        } else if model.hasLoaded, !digest.isWriting {
            ContentUnavailableView {
                Label("No ideas yet", systemImage: "lightbulb")
            } description: {
                if digest.brief == nil {
                    Text("I can think of some every morning. That adds a daily scheduled job to your Hermes, called \(QuietDigestKind.ideas.jobName), which uses your model.")
                } else {
                    Text("I'll have some for you in the morning.")
                }
            } actions: {
                if digest.brief == nil {
                    Button("Start thinking", action: begin).disabled(isStarting)
                }
            }
        }
    }

    private func begin() {
        isStarting = true
        Task {
            startFailed = await !digest.write(request: nil)
            isStarting = false
        }
    }

    private func choose(_ choice: QuietIdeaChoice, _ idea: QuietIdea) {
        switch choice {
        case .start: Task { await model.start(idea, in: appState, showChat: showChat) }
        case .more:
            model.moreLike(idea)
            showsNoted = true
        case .decline: Task { await model.decline(idea, in: appState) }
        }
    }
}

enum QuietIdeaChoice: String, Identifiable, CaseIterable {
    case start, more, decline

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .start: "Let's do it"
        case .more: "More like this"
        case .decline: "Not interested"
        }
    }

    var symbol: String {
        switch self {
        case .start: "checkmark"
        case .more: "hand.thumbsup"
        case .decline: "hand.thumbsdown"
        }
    }

    static func offered(for idea: QuietIdea) -> [QuietIdeaChoice] {
        idea.canLearn ? allCases : [.start, .decline]
    }
}

private struct QuietIdeaDetail: View {
    let idea: QuietIdea
    let choose: (QuietIdeaChoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let emoji = idea.emoji {
                        Text(verbatim: emoji).font(.system(size: 52)).accessibilityHidden(true)
                    }
                    Text(verbatim: idea.title).font(.title2.bold()).quietNaturalSide(of: idea.title)
                    Text(verbatim: idea.body)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .quietNaturalSide(of: idea.body)
                    VStack(spacing: 10) {
                        ForEach(QuietIdeaChoice.offered(for: idea)) { choice in
                            button(choice)
                        }
                    }
                    .padding(.vertical, 10)
                }
                .padding(.horizontal, QuietTheme.pageMargin)
            }
            .scrollBounceBehavior(.basedOnSize)
            .quietSheetMargins()
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top
            } action: { _, fitting in
                height = fitting
            }
            .quietSheetToolbar {
                ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { dismiss() } }
            }
        }
        .foregroundStyle(QuietTheme.textPrimary)
        // As tall as the idea, so its choices are never below the fold.
        .presentationBackground(QuietTheme.background)
        .presentationDetents(height.map { [.height($0)] } ?? [.medium])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func button(_ choice: QuietIdeaChoice) -> some View {
        let label = Button { choose(choice) } label: {
            Text(choice.title)
                .foregroundStyle(choice == .start ? .white : QuietTheme.textPrimary)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        if choice == .start {
            label.buttonStyle(.borderedProminent).tint(QuietTheme.accent)
        } else {
            label.buttonStyle(.bordered).tint(QuietTheme.textSecondary)
        }
    }
}

/// The same page for the same model: its action is the shell's own, made
/// anew each time the shell is drawn, and does the same thing.
extension QuietIdeasPage: @MainActor Equatable {
    static func == (old: QuietIdeasPage, new: QuietIdeasPage) -> Bool { old.model === new.model }
}
