import SwiftUI

/// The model the chat runs, how hard it thinks, how fast, when it asks, and
/// the starred models one tap away.
struct QuietModelCard: View {
    let models: QuietModelSwitch
    let showAll: () -> Void

    @EnvironmentObject private var appState: AppState

    private static let quickLimit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            current
            if appState.activeSessionId != nil {
                if models.levels.count > 1 { QuietThinkingSlider(models: models) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { tiles }
                    VStack(spacing: 10) { tiles }
                }
            }
            quick
            if models.differsFromStarting {
                Button("Use this model for new chats") { models.startWithCurrent() }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.borderless)
                    .disabled(models.writing != nil)
                    .padding(.horizontal, 4)
            }
            if let line = models.failure ?? models.note {
                Text(verbatim: line)
                    .font(.footnote)
                    .foregroundStyle(models.failure == nil ? QuietTheme.textSecondary : QuietTheme.negative)
                    .padding(.horizontal, 4)
            }
        }
        // Several buttons in one row of a list.
        .buttonStyle(.borderless)
    }

    private var current: some View {
        let selection = models.current
        let provider = models.provider(of: selection)
        return Button(action: showAll) {
            HStack(spacing: 14) {
                if let provider {
                    ProviderLogoView(provider: provider, size: 28).frame(width: 34)
                } else {
                    Image(systemName: "cpu").font(.title2).frame(width: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: selection.model.isEmpty ? String(localized: "Choose a model") : QuietModelName.short(selection.model))
                        .font(.headline)
                        .lineLimit(2)
                    let detail = provider?.title ?? selection.provider
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.subheadline).foregroundStyle(QuietTheme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if case .model = models.writing { ProgressView() }
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(QuietTheme.textSecondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(QuietTheme.textPrimary)
            .multilineTextAlignment(.leading)
            .quietTile()
        }
        .accessibilityHint(Text("Shows every model"))
    }

    @ViewBuilder
    private var tiles: some View {
        let runtime = appState.chatRuntimeState
        Button { models.setFast(!runtime.fast) } label: {
            QuietSettingTile(title: "Speed", value: runtime.fast ? String(localized: "Fast") : String(localized: "Normal"),
                             symbol: runtime.fast ? "bolt.fill" : "bolt", isBusy: models.writing == .speed)
        }
        .accessibilityHint(Text("Switches between fast and normal"))
        if let mode = ApprovalMode.effective(reported: runtime.approvalsMode, yolo: runtime.yolo) {
            Menu {
                Picker("Approvals", selection: Binding(get: { mode }, set: { models.setApprovals($0) })) {
                    ForEach(ApprovalMode.allCases) { Label(Self.words(for: $0), systemImage: $0.symbol).tag($0) }
                }
            } label: {
                QuietSettingTile(title: "Approvals", value: mode.title, symbol: mode.symbol,
                                 isBusy: models.writing == .approvals)
            }
        }
    }

    static func words(for mode: ApprovalMode) -> String {
        switch mode {
        case .manual: String(localized: "Ask me every time")
        case .smart: String(localized: "Ask me when it matters")
        case .off: String(localized: "Never ask")
        }
    }

    @ViewBuilder
    private var quick: some View {
        let picks = models.quickPicks.filter { !models.isCurrent($0) }.prefix(Self.quickLimit)
        if !picks.isEmpty {
            VStack(spacing: 0) {
                ForEach(picks) { pick in
                    if pick.id != picks.first?.id { QuietHairline() }
                    QuietModelRow(models: models, pick: pick)
                }
            }
            .padding(.horizontal, 16)
            .background(QuietTheme.agentBubble, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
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
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: pick.model.label ?? QuietModelName.short(pick.model.id)).font(.body)
                        if showsProvider {
                            Text(verbatim: pick.provider.title)
                                .font(.footnote)
                                .foregroundStyle(QuietTheme.textSecondary)
                        }
                    }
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

/// How hard the model thinks, one stop for each level it takes.
private struct QuietThinkingSlider: View {
    let models: QuietModelSwitch

    /// The stop under the finger, until it lifts.
    @State private var dragged: Double?

    var body: some View {
        let levels = models.levels
        let index = models.level.flatMap(levels.firstIndex(of:)) ?? 0
        let shown = levels[min(Int((dragged ?? Double(index)).rounded()), levels.count - 1)]
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Thinking").font(.subheadline.weight(.medium))
                Spacer()
                if models.writing == .thinking { ProgressView().controlSize(.small) }
                Text(verbatim: shown.title).font(.subheadline).foregroundStyle(QuietTheme.textSecondary)
            }
            .accessibilityHidden(true)
            Slider(
                value: Binding(get: { dragged ?? Double(index) }, set: { dragged = $0 }),
                in: 0...Double(levels.count - 1), step: 1
            ) {
                Text("Thinking")
            } onEditingChanged: { editing in
                guard !editing, let stop = dragged else { return }
                dragged = nil
                models.think(levels[min(Int(stop.rounded()), levels.count - 1)])
            }
            .tint(QuietTheme.accent)
            .accessibilityValue(Text(verbatim: shown.title))
            .disabled(models.writing != nil)
        }
        .quietTile()
    }
}

/// A small setting: its name over what it is set to.
private struct QuietSettingTile: View {
    let title: LocalizedStringKey
    let value: String
    let symbol: String
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                Text(verbatim: value).font(.body.weight(.medium)).foregroundStyle(QuietTheme.textPrimary)
            }
            .fixedSize()
            Spacer(minLength: 0)
            if isBusy {
                ProgressView()
            } else {
                Image(systemName: symbol).foregroundStyle(QuietTheme.textSecondary).accessibilityHidden(true)
            }
        }
        .quietTile()
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    func quietTile() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(QuietTheme.agentBubble, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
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
