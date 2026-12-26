#if targetEnvironment(macCatalyst)
import SwiftUI

/// Settings, laid out as System Settings is: pages at the side.
struct QuietMacSettings: View {
    private enum Page: String, CaseIterable, Identifiable {
        case general, agent, voice, connections, channels, everything
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .agent: "Your agent"
            case .voice: "Voice"
            case .connections: "Connections"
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
            case .channels: "bubble.left.and.bubble.right"
            case .everything: "slider.horizontal.3"
            }
        }
    }

    @EnvironmentObject private var appState: AppState
    @State private var page: Page? = .general
    @State private var detail: QuietConnectionDetail?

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
        .tint(QuietTheme.accent)
    }

    @ViewBuilder
    private func detail(of page: Page) -> some View {
        switch page {
        case .voice: QuietUpstreamSettings(link: .voice).id(page)
        case .everything: QuietUpstreamSettings().id(page)
        default:
            NavigationStack {
                switch page {
                case .agent: QuietAgentForm()
                case .channels: QuietMacChannels()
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

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appState.themePreference) {
                    Text("Same as the Mac").tag(ThemePreference.system)
                    Text("Light").tag(ThemePreference.light)
                    Text("Dark").tag(ThemePreference.dark)
                }
            }
            QuietLockSection()
            Section {
                Toggle("Use full Conduit UI", isOn: Binding(get: { !quietEnabled }, set: { quietEnabled = !$0 }))
            } footer: {
                Text("Every feature, in the full app's own layout.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(QuietTheme.background)
        .navigationTitle("General")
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
                Text("Chats people started with your agent in other apps.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(QuietTheme.background)
        .navigationTitle("Channels")
    }
}
#endif
