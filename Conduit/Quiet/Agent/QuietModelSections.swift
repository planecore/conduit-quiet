import SwiftUI

/// The model the agent runs on and how it runs, then the models a tap away.
struct QuietModelSections: View {
    let models: QuietModelSwitch
    let showAll: () -> Void

    @EnvironmentObject private var appState: AppState

    private static let quickLimit = 4

    var body: some View {
        Section {
            current
            if appState.activeSessionId != nil {
                if models.levels.count > 1 { thinking }
                speed
                approvals
            }
            if models.differsFromStarting {
                Button("Use this model for new chats") { models.startWithCurrent() }
                    .foregroundStyle(QuietTheme.accent)
                    .disabled(models.writing != nil)
            }
        } header: {
            Text("Model")
        } footer: {
            if let line = models.failure ?? models.note {
                Text(verbatim: line).foregroundStyle(models.failure == nil ? QuietTheme.textSecondary : QuietTheme.negative)
            }
        }
        let picks = models.quickPicks.filter { !models.isCurrent($0) }.prefix(Self.quickLimit)
        if !picks.isEmpty {
            Section("Switch to") {
                ForEach(picks) { QuietModelRow(models: models, pick: $0) }
            }
        }
    }

    private var current: some View {
        let selection = models.current
        let provider = models.provider(of: selection)
        let isChanging = if case .model = models.writing { true } else { false }
        return QuietSettingRow(isBusy: isChanging, open: showAll) {
            Label {
                if selection.model.isEmpty {
                    Text("Choose a model")
                } else {
                    QuietModelTitle(id: selection.model, label: provider?.models.first { $0.id == selection.model }?.label,
                                    provider: provider?.title ?? selection.provider)
                }
            } icon: {
                if let provider {
                    ProviderLogoView(provider: provider, size: 24)
                } else {
                    Image(systemName: "cpu").foregroundStyle(QuietTheme.textPrimary)
                }
            }
        }
        .accessibilityHint(Text("Shows every model"))
    }

    private var thinking: some View {
        Picker(selection: Binding(
            get: { models.level ?? models.levels[0] },
            set: { models.think($0) }
        )) {
            ForEach(models.levels) { Text(verbatim: $0.title).tag($0) }
        } label: {
            QuietSettingLabel(title: "Thinking", symbol: "gauge.with.dots.needle.50percent")
        }
        .settingMenu(isWriting: models.writing != nil)
    }

    private var speed: some View {
        Toggle(isOn: Binding(get: { appState.chatRuntimeState.fast }, set: { models.setFast($0) })) {
            QuietSettingLabel(title: "Fast replies", symbol: "bolt")
        }
        .disabled(models.writing != nil)
    }

    @ViewBuilder
    private var approvals: some View {
        let runtime = appState.chatRuntimeState
        if let mode = ApprovalMode.effective(reported: runtime.approvalsMode, yolo: runtime.yolo) {
            Picker(selection: Binding(get: { mode }, set: { models.setApprovals($0) })) {
                ForEach(ApprovalMode.allCases) { Text(verbatim: Self.words(for: $0)).tag($0) }
            } label: {
                // Whole on one line in a Mac's narrow panel; the menu beside it gives way.
                QuietSettingLabel(title: "Ask me first", symbol: "hand.raised").fixedSize()
            }
            .settingMenu(isWriting: models.writing != nil)
        }
    }

    static func words(for mode: ApprovalMode) -> String {
        switch mode {
        case .manual: String(localized: "Always")
        case .smart: String(localized: "When it matters")
        case .off: String(localized: "Never")
        }
    }
}

private extension View {
    func settingMenu(isWriting: Bool) -> some View {
        pickerStyle(.menu).tint(QuietTheme.textSecondary).disabled(isWriting)
    }
}

/// A row that switches to a model, with its star.
struct QuietModelRow: View {
    let models: QuietModelSwitch
    let pick: QuietModelSwitch.Pick
    var showsProvider = true

    var body: some View {
        HStack(spacing: 12) {
            Button { models.choose(pick) } label: {
                HStack(spacing: 12) {
                    if showsProvider { ProviderLogoView(provider: pick.provider, size: 22).frame(width: 28) }
                    QuietModelTitle(id: pick.model.id, label: pick.model.label,
                                    provider: showsProvider ? pick.provider.title : nil)
                    Spacer(minLength: 0)
                    if models.writing == .model(pick.id) {
                        ProgressView()
                    } else if models.isCurrent(pick) {
                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(QuietTheme.accent)
                    }
                }
                .foregroundStyle(QuietTheme.textPrimary)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(models.isCurrent(pick) ? .isSelected : [])
            Button { models.toggleStar(pick) } label: {
                Image(systemName: models.isStarred(pick) ? "star.fill" : "star")
                    .foregroundStyle(models.isStarred(pick) ? QuietTheme.accent : QuietTheme.textSecondary)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(models.isStarred(pick) ? Text("Remove star") : Text("Star"))
        }
        .buttonStyle(.borderless)
        .disabled(models.writing != nil)
    }
}

/// Hermes' own question before some models, such as an expensive one.
struct QuietModelConfirmation: ViewModifier {
    @Bindable var models: QuietModelSwitch

    func body(content: Content) -> some View {
        content.alert(
            "Switch model?",
            isPresented: Binding(get: { models.confirmation != nil }, set: { if !$0 { models.confirmation = nil } }),
            presenting: models.confirmation
        ) { asked in
            Button("Cancel", role: .cancel) {}
            Button("Switch") { models.choose(asked.pick, confirmed: true) }
        } message: { asked in
            Text(verbatim: asked.message)
        }
    }
}
