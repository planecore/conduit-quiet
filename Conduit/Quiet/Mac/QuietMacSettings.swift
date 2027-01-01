#if targetEnvironment(macCatalyst)
import SwiftUI

/// Settings, laid out as System Settings is: pages at the side.
struct QuietMacSettings: View {
    private enum Page: String, CaseIterable, Identifiable {
        case general, agent, voice, connections, mail, notifications, channels, everything
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .agent: "Your bot"
            case .voice: "Voice"
            case .connections: "Connections"
            case .mail: "Mail"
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
            case .mail: "envelope"
            case .notifications: "bell"
            case .channels: "bubble.left.and.bubble.right"
            case .everything: "slider.horizontal.3"
            }
        }
    }

    @EnvironmentObject private var appState: AppState
    @State private var page: Page? = .general
    #if DEBUG
    @MainActor private static var startedWalk = false
    #endif

    var body: some View {
        let channels = QuietSidebarContent.listedChannels(appState.chatListRows.sessions) { appState.sessionCategory(for: $0) }
        let pages = Page.allCases.filter { $0 != .channels || !channels.isEmpty }
        NavigationSplitView {
            List(pages, selection: $page) { page in
                Label { Text(page.title) } icon: { QuietMacIcon(symbol: page.symbol) }
            }
            .quietMacSourceList()
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
        } detail: {
            detail(of: page ?? .general, channels: channels)
                .quietMacControls()
                .environment(\.quietStandsBeside, true)
                .navigationTitle("Settings")
        }
        // SwiftUI keeps the detail column's pushed destination even when its
        // stack changes. Start a fresh column for each sidebar selection.
        .id(page)
        .tint(QuietTheme.accent)
        #if DEBUG
        .onAppear { if let name = QuietUITestFixture.settingsPage, let first = Page(rawValue: name) { page = first } }
        // Regression check for the split view comparing mismatched paths.
        .task {
            // Restored Settings windows must not start overlapping test runs.
            guard QuietUITestFixture.settingsPage == "walk", !Self.startedWalk else { return }
            Self.startedWalk = true
            for next in [Page.voice, .general, .connections, .voice, .everything, .agent,
                         .voice, .connections, .everything, .general, .voice, .notifications, .agent, .general] {
                guard (try? await Task.sleep(for: .seconds(1.3))) != nil else { return }
                NSLog("QUIET-SETTINGS %@", next.rawValue)
                page = next
                // Connections opens its servers by itself then (QuietMacConnections).
                if next == .connections { guard (try? await Task.sleep(for: .seconds(1))) != nil else { return } }
            }
            NSLog("QUIET-SETTINGS done")
        }
        #endif
    }

    @ViewBuilder
    private func detail(of page: Page, channels: [SessionSource]) -> some View {
        switch page {
        case .everything:
            QuietUpstreamSettings().id(page)
                // Upstream's home hides its bar for a header of its own,
                // which a window has no use for: its rows ran under the
                // window's title with nothing behind them, and the title
                // was the app's name.
                .overlay(alignment: .top) {
                    GeometryReader { page in
                        // As tall as the title's strip, and told so: given no
                        // height to grow from it drew nothing at all.
                        let strip = page.safeAreaInsets.top
                        LinearGradient(stops: [.init(color: QuietTheme.background, location: 0.8), .init(color: QuietTheme.background.opacity(0), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: strip + 10)
                            .offset(y: -strip)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .background { QuietMacWindowTitle(title: String(localized: "All settings")) }
        default:
            NavigationStack {
                switch page {
                case .agent: QuietAgentForm(showsSettings: true)
                case .channels: QuietMacChannels(channels: channels)
                case .notifications: QuietNotificationsForm(notifications: .shared)
                case .connections: QuietMacConnections()
                case .mail: QuietMailSettings().formStyle(.grouped)
                // Voice alone, at the stack's root: opened as a link it came
                // as a page pushed over all of upstream's settings, with a
                // Back to them, and was pushed in the pass that made its stack.
                case .voice: QuietUpstreamSettings(page: .voice).navigationTitle("Voice")
                default: QuietMacGeneral()
                }
            }
            .id(page)
        }
    }
}

/// The window's own title, for a page that has no bar to carry one.
private struct QuietMacWindowTitle: UIViewRepresentable {
    let title: String

    final class Mark: UIView {
        var title = ""
        private weak var scene: UIWindowScene?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene {
                self.scene = scene
                scene.title = title
            } else {
                // The next page's bar names the window again.
                scene?.title = nil
            }
        }
    }

    func makeUIView(context: Context) -> Mark {
        let mark = Mark()
        mark.title = title
        mark.isUserInteractionEnabled = false
        return mark
    }

    func updateUIView(_ mark: Mark, context: Context) {
        mark.title = title
        mark.window?.windowScene?.title = title
    }
}

/// Connections, with the page one of its rows opens. The page is its own to
/// keep: it goes with it when another of Settings' pages is chosen.
private struct QuietMacConnections: View {
    @EnvironmentObject private var appState: AppState
    @State private var detail: QuietConnectionDetail?

    var body: some View {
        QuietConnectionsForm(phone: appState.phoneSync, health: appState.healthSync, location: .shared, detail: $detail)
            .navigationTitle("Connections")
            .navigationDestination(item: $detail) { QuietConnectionDetailPage(detail: $0) }
            #if DEBUG
            .task {
                guard QuietUITestFixture.settingsPage == "walk",
                      (try? await Task.sleep(for: .seconds(0.8))) != nil else { return }
                NSLog("QUIET-SETTINGS servers")
                detail = .servers
            }
            #endif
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
            QuietMacPanelSettings()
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
    let channels: [SessionSource]
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Form {
            Section {
                ForEach(channels, id: \.self) { source in
                    NavigationLink {
                        QuietChannelPage(source: source) { appState.openListedSession($0) }
                            .environment(\.quietUsesNavigationTitles, true)
                    } label: {
                        Label { Text(verbatim: source.label) } icon: { Image(systemName: source.iconName) }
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
