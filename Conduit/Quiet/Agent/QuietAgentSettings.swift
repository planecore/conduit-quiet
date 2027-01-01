import SwiftUI

/// What can be set about an agent, the same behind its face and in Settings.
enum QuietAgentSetting: String, CaseIterable, Identifiable {
    case abilities, servers, memory, personality, context, usage, approvals, advanced
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .abilities: "Skills and tools"
        case .servers: "MCP servers"
        case .memory: "Memory"
        case .personality: "Personality"
        case .context: "Context"
        case .usage: "Usage"
        case .approvals: "Approvals and safety"
        case .advanced: "Advanced"
        }
    }

    var symbol: String {
        switch self {
        case .abilities: "hammer"
        case .servers: "point.3.connected.trianglepath.dotted"
        case .memory: "brain"
        case .personality: "theatermasks"
        case .context: "circle.dotted.circle"
        case .usage: "chart.bar"
        case .approvals: "checkmark.shield"
        case .advanced: "slider.horizontal.3"
        }
    }

    /// Upstream's own sheet, with a stack of its own.
    var isSheet: Bool { self == .context }
}

/// The settings by group, each a row that opens one. The surroundings push
/// or present it.
struct QuietAgentSettings: View {
    let open: (QuietAgentSetting) -> Void

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Section("Abilities") {
            row(.abilities)
            row(.servers)
            row(.memory)
            if appState.canEditProfileSoul { row(.personality) }
        }
        Section("More") {
            if appState.activeSessionId != nil { row(.context, value: contextUsed) }
            row(.usage)
            row(.approvals)
            row(.advanced)
        }
    }

    private var contextUsed: String {
        let percent = appState.chatRuntimeState.contextPercent
        return percent > 0 ? (percent / 100).formatted(.percent.precision(.fractionLength(0))) : ""
    }

    private func row(_ setting: QuietAgentSetting, value: String = "") -> some View {
        QuietSettingRow(setting.title, symbol: setting.symbol, value: value) { open(setting) }
    }
}

/// One of them, open.
struct QuietAgentSettingPage: View {
    let setting: QuietAgentSetting

    @EnvironmentObject private var appState: AppState

    var body: some View {
        // A page opened beside a Mac's chat leaves the panel's styles behind.
        page.quietPageControls()
    }

    @ViewBuilder
    private var page: some View {
        switch setting {
        case .abilities: CapabilitiesView()
        case .servers: QuietServersPage()
        case .personality:
            SettingsDetailContainer { ProfilePersonalitySection(profile: appState.activeProfile) }
                .navigationTitle("Personality")
        case .usage: UsageSettingsDetail()
        case .context: ContextSheet().presentationDetents([.medium, .large]).quietGrabber()
        case .memory: QuietUpstreamSettings(page: .memory)
        case .approvals: QuietUpstreamSettings(page: .workspace)
        case .advanced: QuietUpstreamSettings(page: .advanced)
        }
    }
}
