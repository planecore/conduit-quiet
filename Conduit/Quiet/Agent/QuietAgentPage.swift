import SwiftUI

/// The agent's own page, behind its face: what it needs and does, the model
/// it runs on, and the ways into everything else about it.
struct QuietAgentPage: View {
    private enum Page: Hashable { case looks, models, setting(QuietAgentSetting), answer(QuietJobAnswer) }

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismissPage
    /// Beside the chat, it stays there.
    @Environment(\.quietStandsBeside) private var standsBeside
    /// One at a time, and no path: beside a Mac's chat, a path of its own
    /// gets mixed up with the window's and stops the app.
    @State private var page: Page?
    @ObservedObject private var requests = QuietPlaceRequests.shared
    @State private var models = QuietModelSwitch()
    @State private var opened: QuietGoal?
    @State private var presented: QuietAgentSetting?

    var body: some View {
        NavigationStack { root.navigationDestination(item: $page) { content(of: $0) } }
        .foregroundStyle(QuietTheme.textPrimary)
        .tint(QuietTheme.accent)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .sheet(item: $opened) { goal in
            QuietGoalDetail(appState: appState, kept: goal) { chat in
                opened = nil
                dismiss()
                QuietChatTrail.shared.willOpen(in: appState)
                appState.openWorkstream(session: chat, profile: appState.activeProfile)
            }
        }
        .sheet(item: $presented) { QuietAgentSettingPage(setting: $0) }
        .modifier(QuietModelConfirmation(models: models))
        .onChange(of: requests.answer, initial: true) { _, answer in
            guard let answer else { return }
            requests.answer = nil
            opened = nil
            presented = nil
            page = .answer(answer)
        }
        .task { await models.follow(appState) }
        .task { await appState.loadCronJobs() }
        .task { await appState.refreshNeedsYou() }
        .task { await appState.refreshBotWork(profile: appState.activeProfile) }
        #if DEBUG
        .onAppear(perform: walk)
        #endif
    }

    #if DEBUG
    private static var hasWalked = false

    /// Each page in turn, for a look at them beside a Mac's chat. Not a view's
    /// task: a Mac ends the panel's when it opens a page.
    private func walk() {
        guard QuietUITestFixture.walksAgentPages, !Self.hasWalked else { return }
        Self.hasWalked = true
        Task {
            for setting in [nil] + QuietAgentSetting.allCases.map(Optional.some) {
                try? await Task.sleep(for: .seconds(2))
                NSLog("QUIET-WALK \(setting?.rawValue ?? "models")")
                if let setting { open(setting) } else { page = .models }
                try? await Task.sleep(for: .seconds(4))
                page = nil
                presented = nil
            }
            NSLog("QUIET-WALK done")
        }
    }
    #endif

    private func open(_ setting: QuietAgentSetting) {
        if setting.isSheet { presented = setting } else { page = .setting(setting) }
    }

    @ViewBuilder
    private func content(of page: Page) -> some View {
        switch page {
        case .looks: QuietAgentForm()
        case .models: QuietModelList(models: models)
        case .setting(let setting): QuietAgentSettingPage(setting: setting)
        case .answer(let answer):
            QuietAnswerPage(answer: answer) {
                self.page = nil
                dismiss()
                QuietChatTrail.shared.willOpen(in: appState)
                appState.openWorkstream(session: answer.id, profile: answer.profile ?? appState.activeProfile)
            }
            .id(answer.id)
        }
    }

    private var root: some View {
        List {
            face
            QuietActivitySections(part: .needsYou, close: { dismiss() }, opened: $opened) { page = .answer($0) }
            QuietModelSections(models: models) { page = .models }
            QuietActivitySections(part: .rest, close: { dismiss() }, opened: $opened) { page = .answer($0) }
            QuietAgentSettings(open: open)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .quietFormBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(standsBeside ? .hidden : .automatic, for: .navigationBar)
        .quietSheetToolbar {
            if !standsBeside {
                ToolbarItem(placement: .topBarTrailing) {
                    QuietDoneButton(action: dismiss)
                }
            }
        }
    }

    private func dismiss() { if !standsBeside { dismissPage() } }

    private var face: some View {
        VStack(spacing: 12) {
            Button { page = .looks } label: {
                QuietAgentFace(identity: appState.quietAgentIdentity, diameter: 112)
                    .quietPencil()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change name and picture")
            VStack(spacing: 2) {
                Text(verbatim: appState.quietAgentName)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: status)
                    .font(.subheadline)
                    .foregroundStyle(QuietTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .quietRow(top: 0, bottom: 8)
    }

    private var status: String {
        appState.quietStatusLine.text
            ?? (appState.isConnected ? String(localized: "Connected") : String(localized: "Not connected"))
    }
}
