#if targetEnvironment(macCatalyst)
import SwiftUI

/// Settings, laid out as System Settings is: pages at the side.
struct QuietMacSettings: View {
    private enum Page: String, CaseIterable, Identifiable {
        case general, agent, voice, connections, notifications, channels, everything
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .agent: "Your bot"
            case .voice: "Voice"
            case .connections: "Connections"
            case .notifications: "Notifications"
            case .channels: "Channels"
            case .everything: "All settings"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .agent: "person.crop.circle"
            case .voice: "waveform"
            case .connections: "powerplug.portrait"
            case .notifications: "bell"
            case .channels: "bubble.left.and.bubble.right"
            case .everything: "slider.horizontal.3"
            }
        }
    }

    @EnvironmentObject private var appState: AppState
    @State private var page: Page? = .general
    @State private var detail: QuietConnectionDetail?
    // The split view compares paths when swapping detail stacks. Match the
    // path type used by Voice and All settings even on pages with no links.
    @State private var path: [SettingsDestination] = []

    private var pages: [Page] {
        Page.allCases.filter { $0 != .channels || !appState.quietSidebarContent.channels.isEmpty }
    }

    var body: some View {
        NavigationSplitView {
            List(pages, selection: $page) { page in
                Label { Text(page.title) } icon: { QuietMacIcon(symbol: page.symbol) }
            }
            .quietMacSourceList()
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
        } detail: {
            detail(of: page ?? .general)
                .quietMacControls()
                .environment(\.quietStandsBeside, true)
                .navigationTitle("Settings")
        }
        .onChange(of: page) { _, _ in detail = nil }
        .tint(QuietTheme.accent)
        #if DEBUG
        .onAppear { if let name = QuietUITestFixture.settingsPage, let first = Page(rawValue: name) { page = first } }
        // Regression check for the split view comparing mismatched paths.
        .task {
            guard QuietUITestFixture.settingsPage == "walk" else { return }
            for next in [Page.voice, .general, .connections, .voice, .everything, .agent,
                         .voice, .connections, .everything, .general, .voice, .notifications, .agent, .general] {
                guard (try? await Task.sleep(for: .seconds(1.3))) != nil else { return }
                NSLog("QUIET-SETTINGS %@", next.rawValue)
                page = next
                if next == .connections {
                    guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                    detail = .servers
                }
            }
            NSLog("QUIET-SETTINGS done")
        }
        #endif
    }

    @ViewBuilder
    private func detail(of page: Page) -> some View {
        switch page {
        case .voice: QuietUpstreamSettings(link: .voice).id(page)
        case .everything: QuietUpstreamSettings().id(page)
        default:
            NavigationStack(path: $path) {
                switch page {
                case .agent: QuietAgentForm(showsSettings: true)
                case .channels: QuietMacChannels()
                case .notifications: QuietNotificationsForm(notifications: .shared)
                case .connections:
                    QuietConnectionsForm(phone: appState.phoneSync, health: appState.healthSync,
                                         location: .shared, detail: $detail)
                        .navigationTitle("Connections")
                        .navigationDestination(item: $detail) { QuietConnectionDetailPage(detail: $0) }
                default: QuietMacGeneral()
                }
            }
            .id(page)
        }
    }
}

private struct QuietMacGeneral: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage(QuietPreference.key) private var quietEnabled = QuietPreference.defaultValue
    @State private var showsAgents = false
    @State private var makesAgent = false

    var body: some View {
        Form {
            if !appState.quietAgents.isEmpty || appState.quietTakesNewAgents {
                Section {
                    if !appState.quietAgents.isEmpty {
                        QuietSettingRow("Change bot", symbol: "arrow.left.arrow.right", value: appState.quietAgentName) {
                            showsAgents = true
                        }
                    }
                    if appState.quietTakesNewAgents {
                        QuietSettingRow("New bot", symbol: "plus") { makesAgent = true }
                    }
                }
            }
            Section {
                Picker(selection: $appState.themePreference) {
                    Text("System").tag(ThemePreference.system)
                    Text("Light").tag(ThemePreference.light)
                    Text("Dark").tag(ThemePreference.dark)
                } label: {
                    QuietSettingLabel(title: "Theme", symbol: "circle.lefthalf.filled")
                }
            }
            QuietSyncSection(controller: appState.syncedPreferences)
            QuietLockSection()
            Section {
                Toggle(isOn: Binding(get: { !quietEnabled }, set: { quietEnabled = !$0 })) {
                    QuietSettingLabel(title: "Use full Conduit UI", symbol: "square.grid.2x2")
                }
            } footer: {
                Text("Every feature, in the full app's own layout.")
            }
        }
        .formStyle(.grouped)
        .listSectionSpacing(.compact)
        .quietFormBackground()
        .navigationTitle("General")
        .navigationDestination(isPresented: $showsAgents) { QuietAgentPicker() }
        .sheet(isPresented: $makesAgent) {
            QuietNewAgent { appState.quietSwitchAgent(to: $0, greets: $1) }
        }
    }
}

/// The chats people started with the agent in other apps.
private struct QuietMacChannels: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            Section {
                ForEach(appState.quietSidebarContent.channels) { channel in
                    NavigationLink {
                        QuietChannelPage(source: channel.source) { appState.openListedSession($0) }
                            .environment(\.quietUsesNavigationTitles, true)
                    } label: {
                        Label { Text(verbatim: channel.source.label) } icon: { Image(systemName: channel.source.iconName) }
                    }
                }
            } footer: {
                Text("Chats people started with your bot in other apps.")
            }
        }
        .formStyle(.grouped)
        .quietFormBackground()
        .navigationTitle("Channels")
    }
}
#endif
