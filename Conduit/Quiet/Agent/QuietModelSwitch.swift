import SwiftUI

/// The open chat's model, how hard it thinks, how fast, and when it asks.
/// Every change goes to Hermes at once, by the same calls as upstream's
/// Model sheet; what is shown is what Hermes says the chat runs.
@MainActor
@Observable
final class QuietModelSwitch {
    struct Pick: Equatable, Identifiable {
        let provider: ProviderInfo
        let model: ModelInfo

        var id: String { provider.name + "\u{1F}" + model.id }
        var selection: ModelPickerSelection { ModelPickerSelection(model: model.id, provider: provider.name) }
    }

    /// A pick Hermes wants a yes for first, such as an expensive model.
    struct Confirmation: Identifiable {
        let pick: Pick
        let message: String
        var id: String { pick.id }
    }

    enum Write: Equatable { case model(String), thinking, speed, approvals, starting }

    /// Hermes' models, without the ones hidden in the full settings.
    private(set) var providers: [ProviderInfo] = []
    private(set) var isLoaded = false
    private(set) var loadFailed = false
    private(set) var writing: Write?
    private(set) var note: String?
    private(set) var failure: String?
    /// The level under the finger, until Hermes takes it.
    private(set) var pickedLevel: ReasoningEffortLevel?
    /// What new chats start with.
    private(set) var starting: ProfileModelDefaults?
    var confirmation: Confirmation?

    /// The row last switched to: Hermes can run it under another name.
    private var switched: ModelPickerSwitchedRow?
    @ObservationIgnored private weak var appState: AppState?

    /// For an agent still being made: a pick is only kept, nothing is sent.
    @ObservationIgnored private let isDraft: Bool
    var draft: Pick?

    init(isDraft: Bool = false) { self.isDraft = isDraft }

    // MARK: Reading

    func follow(_ appState: AppState) async {
        self.appState = appState
        if providers.isEmpty { show(appState.keptChatModelProviders()) }
        starting = appState.keptProfileModelDefaults()
        await load()
        if appState.dashboardTicketBridge != nil, let read = await appState.loadProfileModelDefaults() { starting = read }
    }

    func load(refresh: Bool = false) async {
        guard let appState else { return }
        let read = await appState.loadChatModelProviders(sessionId: appState.activeSessionId, refresh: refresh)
        #if DEBUG
        if read == nil, QuietUITestFixture.isEnabled { return finish(QuietSampleModels.providers) }
        #endif
        guard let read else {
            guard !Task.isCancelled else { return }
            loadFailed = true
            isLoaded = true
            return
        }
        finish(read)
    }

    private func finish(_ read: [ProviderInfo]) {
        show(read)
        loadFailed = false
        isLoaded = true
    }

    private func show(_ read: [ProviderInfo]) {
        guard let appState else { return }
        let route = appState.modelRouteOnScreen
        providers = appState.chatModelVisibility.visible(
            modelProvidersIncludingCurrentSelection(read, model: route.model, provider: route.provider)
        )
    }

    /// The model the chat runs, as the list names it.
    var current: ModelPickerSelection {
        if isDraft { return draft?.selection ?? ModelPickerSelection(model: "", provider: "") }
        guard let route = appState?.modelRouteOnScreen else { return ModelPickerSelection(model: "", provider: "") }
        if let switched, switched.resolvedModel == route.model { return switched.selection }
        return ModelPickerSelection(model: route.model, provider: route.provider)
    }

    func provider(of selection: ModelPickerSelection) -> ProviderInfo? {
        providers.first { $0.matches(selection.provider) }
    }

    func isCurrent(_ pick: Pick) -> Bool {
        let current = current
        return pick.model.id == current.model && pick.provider.matches(current.provider)
    }

    var levels: [ReasoningEffortLevel] {
        guard let route = appState?.modelRouteOnScreen else { return [] }
        return providers.first { $0.matches(route.provider) }?.reasoningLevels(for: route.model)
            ?? ReasoningEffortLevel.allCases
    }

    var level: ReasoningEffortLevel? {
        pickedLevel ?? appState.flatMap { ReasoningEffortLevel(runtimeEffort: $0.chatRuntimeState.reasoningEffort) }
    }

    /// The starred models first, then the ones used lately.
    var quickPicks: [Pick] {
        guard let picks = appState?.chatModelQuickPicks else { return [] }
        return (picks.pinnedRows(in: providers) + picks.recentRows(in: providers, excluding: current))
            .map { Pick(provider: $0.provider, model: $0.model) }
    }

    func isStarred(_ pick: Pick) -> Bool {
        appState?.chatModelQuickPicks.isPinned(model: pick.model.id, provider: pick.provider) ?? false
    }

    /// Whether the chat runs something other than what new chats start with.
    var differsFromStarting: Bool {
        guard let appState, let starting, appState.activeSessionId != nil,
              AppState.profilesMatch(appState.chatOnScreenRunsIn, appState.activeProfile) else { return false }
        let saved = starting.selection
        let current = current
        guard !current.model.isEmpty else { return false }
        return saved.model != current.model
            || ProviderInfo.normalized(saved.provider) != ProviderInfo.normalized(current.provider)
    }

    static func matches(_ query: String, in providers: [ProviderInfo]) -> [Pick] {
        let search = ModelSearchQuery(query)
        guard !search.isEmpty else { return [] }
        // Upstream's search, and the name Quiet shows.
        return providers.flatMap { row in
            row.models.filter {
                search.matches([$0.id, $0.label, QuietModelName.title($0), row.name, row.displayName] + row.aliases)
            }.map { Pick(provider: row, model: $0) }
        }
    }

    // MARK: Changing

    func toggleStar(_ pick: Pick) {
        Haptics.selection()
        appState?.updateChatModelQuickPicks { $0.togglePin(model: pick.model.id, provider: pick.provider) }
    }

    func choose(_ pick: Pick, confirmed: Bool = false) {
        if isDraft {
            Haptics.selection()
            draft = pick
            return
        }
        guard let appState, writing == nil, !appState.modelPickLocked, confirmed || !isCurrent(pick) else { return }
        note = nil
        failure = nil
        guard let session = appState.activeSessionId else {
            if appState.stageNewChatModel(pick.model.id, provider: pick.provider.name) { Haptics.selection() }
            return
        }
        guard let client = appState.chatClient else {
            failure = AppLocalization.string("Not connected to a conversation.")
            return
        }
        Haptics.selection()
        let previous = current
        writing = .model(pick.id)
        Task {
            defer { writing = nil }
            let answer = await runModelPickerSwitch(to: pick.model.id, confirmed: confirmed) { confirmed in
                try await client.setModel(session, model: pick.model.id, provider: pick.provider.name, confirmed: confirmed)
            }
            // Another chat opened meanwhile: this one's row isn't on screen.
            guard appState.chatClient === client, appState.activeSessionId == session else { return }
            switch answer {
            case .switched(let model, let deferred):
                switched = ModelPickerSwitchedRow(selection: pick.selection, resolvedModel: model)
                appState.quietTookModel(model, pick: pick.selection, session: session)
                let left = previous.model.isEmpty ? nil : ModelQuickPick(
                    provider: provider(of: previous)?.name ?? previous.provider, model: previous.model
                )
                appState.updateChatModelQuickPicks {
                    $0.recordSwitch(to: ModelQuickPick(provider: pick.provider.name, model: pick.model.id), from: left)
                }
                if deferred { note = String(localized: "Switches when this reply is done.") }
                let runtime = appState.chatRuntimeState
                if let slower = modelPickerSpeedAfterSwitch(
                    ModelSpeed(fast: runtime.fast, serviceTier: runtime.serviceTier),
                    ultrafastOffered: pick.provider.offersUltrafast(pick.model.id)
                ) { await send(slower, client: client, session: session) }
            case .needsConfirmation(let message):
                confirmation = Confirmation(pick: pick, message: message)
            case .failed(let message):
                failure = message
            }
        }
    }

    func think(_ level: ReasoningEffortLevel) {
        guard let appState, writing == nil else { return }
        guard level != ReasoningEffortLevel(runtimeEffort: appState.chatRuntimeState.reasoningEffort) else {
            pickedLevel = nil
            return
        }
        pickedLevel = level
        run(.thinking) {
            defer { self.pickedLevel = nil }
            if case .failed(let message) = await appState.setReasoningEffort(level.rawValue) { return message }
            return nil
        }
    }

    func setFast(_ fast: Bool) {
        guard let appState, writing == nil else { return }
        guard let client = appState.chatClient, let session = appState.activeSessionId else {
            failure = AppLocalization.string("Not connected to a conversation.")
            return
        }
        run(.speed) { await self.send(fast ? .fast : .normal, client: client, session: session) }
    }

    func setApprovals(_ mode: ApprovalMode) {
        guard let appState, writing == nil else { return }
        run(.approvals) { await appState.setApprovalModeReportingFailure(mode) }
    }

    /// New chats start with what this one runs.
    func startWithCurrent() {
        guard let appState, let starting, writing == nil else { return }
        let current = current
        let effort = appState.chatRuntimeState.reasoningEffort
        run(.starting) {
            let saved = await appState.setProfileMainModel(
                provider: self.provider(of: current)?.name ?? current.provider, model: current.model,
                reasoning: effort.isEmpty ? starting.reasoning : effort
            )
            guard saved else { return String(localized: "Hermes didn't save it.") }
            self.starting?.model = current.model
            self.starting?.provider = current.provider
            return nil
        }
    }

    private func run(_ what: Write, _ work: @escaping @MainActor () async -> String?) {
        writing = what
        note = nil
        failure = nil
        Task {
            failure = await work()
            writing = nil
            if failure == nil { Haptics.selection() }
        }
    }

    @discardableResult
    private func send(_ speed: ModelSpeed, client: HermesClient, session: String) async -> String? {
        do { try await client.setSpeed(session, speed: speed) } catch { return UserFacingError.message(for: error) }
        guard let appState, appState.chatClient === client, appState.activeSessionId == session else { return nil }
        appState.updateChatRuntimeState {
            $0.fast = speed != .normal
            $0.serviceTier = speed.serviceTier
        }
        return nil
    }
}

extension AppState {
    /// What upstream's Model sheet does once Hermes took a switch.
    func quietTookModel(_ model: String, pick: ModelPickerSelection, session: String) {
        updateChatRuntimeState {
            $0.model = model
            $0.provider = pick.provider
        }
        if shownChat.newChatOpenedSessionID == session {
            shownChat.newChatModelChoice = NewChatModelDraft(
                owner: composerDraftKeyOnScreen, model: pick.model, provider: pick.provider
            )
        }
        if chatRuntimeState.contextMax == 0 || chatRuntimeState.contextIsBaseline {
            Task { await refreshContextUsage() }
        }
    }
}
