import SwiftUI

/// The agent's own page, behind its face: what it needs and does, the model
/// it runs on, and the ways into everything else about it.
struct QuietAgentPage: View {
    private enum Page: Hashable { case looks, models, abilities, servers, personality, usage }
    private enum Upstream: Identifiable {
        case context, page(SettingsDestination)
        var id: String {
            switch self {
            case .context: "context"
            case .page(let page): "\(page)"
            }
        }
    }

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismissPage
    /// Beside the chat, it stays there.
    @Environment(\.quietStandsBeside) private var standsBeside
    @State private var path: [Page] = []
    @State private var models = QuietModelSwitch()
    @State private var opened: QuietGoal?
    @State private var upstream: Upstream?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                face
                QuietActivitySections(part: .needsYou, close: { dismiss() }, opened: $opened)
                QuietModelCard(models: models) { path.append(.models) }
                    .quietRow(top: 4, bottom: 20)
                QuietActivitySections(part: .rest, close: { dismiss() }, opened: $opened)
                about
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(QuietTheme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !standsBeside {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: dismiss)
                    }
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .looks: QuietAgentForm()
                case .models: QuietModelList(models: models)
                case .abilities: CapabilitiesView()
                case .servers: QuietServersPage()
                case .personality:
                    SettingsDetailContainer { ProfilePersonalitySection(profile: appState.activeProfile) }
                        .navigationTitle("Personality")
                case .usage: UsageSettingsDetail()
                }
            }
        }
        .foregroundStyle(QuietTheme.textPrimary)
        .tint(QuietTheme.accent)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .sheet(item: $opened) { goal in
            QuietGoalDetail(goalID: goal.id, kept: goal) { chat in
                opened = nil
                dismiss()
                QuietChatTrail.shared.willOpen(in: appState)
                appState.openWorkstream(session: chat, profile: appState.activeProfile)
            }
        }
        .sheet(item: $upstream) { page in
            switch page {
            case .context: ContextSheet().presentationDetents([.medium, .large])
            case .page(let page): QuietUpstreamSettings(page: page)
            }
        }
        .modifier(QuietModelConfirmation(models: models))
        .task { await models.follow(appState) }
        .task { await appState.loadCronJobs() }
        .task { await appState.refreshNeedsYou() }
        .task { await appState.refreshBotWork(profile: appState.activeProfile) }
    }

    private func dismiss() { if !standsBeside { dismissPage() } }

    private var face: some View {
        VStack(spacing: 12) {
            Button { path.append(.looks) } label: {
                QuietAgentFace(identity: appState.quietAgentIdentity, diameter: 112)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "pencil")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(QuietTheme.textPrimary)
                            .frame(width: 32, height: 32)
                            .background(QuietTheme.background, in: Circle())
                            .overlay { Circle().stroke(QuietTheme.separator, lineWidth: 1) }
                    }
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
        .quietRow(top: 4, bottom: 20)
    }

    private var status: String {
        appState.quietStatusLine.text
            ?? (appState.isConnected ? String(localized: "Connected") : String(localized: "Not connected"))
    }

    @ViewBuilder
    private var about: some View {
        Section {
            row("Skills and tools", symbol: "hammer") { path.append(.abilities) }
            row("Servers", symbol: "point.3.connected.trianglepath.dotted") { path.append(.servers) }
            row("Memory", symbol: "brain") { upstream = .page(.memory) }
            if appState.canEditProfileSoul {
                row("Personality", symbol: "theatermasks") { path.append(.personality) }
            }
        } header: { header("Abilities") }
        Section {
            if appState.activeSessionId != nil {
                row("Context", symbol: "circle.dotted.circle", value: contextUsed) { upstream = .context }
            }
            row("Usage", symbol: "chart.bar") { path.append(.usage) }
            row("Approvals and safety", symbol: "checkmark.shield") { upstream = .page(.workspace) }
            row("Advanced", symbol: "slider.horizontal.3") { upstream = .page(.advanced) }
        } header: { header("More") }
    }

    private var contextUsed: String? {
        let percent = appState.chatRuntimeState.contextPercent
        return percent > 0 ? (percent / 100).formatted(.percent.precision(.fractionLength(0))) : nil
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(QuietTheme.textSecondary)
            .quietListHeader()
    }

    private func row(_ title: LocalizedStringKey, symbol: String, value: String? = nil,
                     open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: symbol).frame(width: 26).accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 0)
                if let value { Text(verbatim: value).foregroundStyle(QuietTheme.textSecondary) }
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(QuietTheme.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .quietListRow()
    }
}
