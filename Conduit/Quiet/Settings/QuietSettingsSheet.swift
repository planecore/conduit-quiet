import SwiftUI

/// Quiet's settings: the few things that matter day to day, and the way into
/// every upstream setting.
struct QuietSettingsSheet: View {
    private enum Page: Hashable { case agent, agents, voice, connections, mail, notifications, channels, channel(SessionSource) }

    /// WhatsApp, Telegram and the like, once Hermes has chats from them.
    let channels: [QuietSidebarContent.Channel]
    let openChat: (SessionSummary) -> Void
    /// Moves to an agent just made, which may say hello.
    let meetAgent: (String, Bool) -> Void
    /// Another agent is in use, and Settings stays open over it.
    let changedAgent: () -> Void

    /// Upstream's Settings, from its first page.
    private enum Upstream: Identifiable {
        case everything
        var id: Self { self }
    }

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var notifications = PushNotificationService.shared
    @ObservedObject private var mail = QuietMailIdentity.shared
    @AppStorage(QuietPreference.key) private var quietEnabled = QuietPreference.defaultValue
    @State private var path = NavigationPath()
    @State private var upstream: Upstream?
    @State private var detail: QuietConnectionDetail?
    @State private var makesAgent = false

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    row { path.append(Page.agent) } label: {
                        HStack(spacing: 14) {
                            QuietAgentFace(identity: appState.quietAgentIdentity, diameter: 52)
                                .accessibilityHidden(true)
                            Text(verbatim: appState.quietAgentName).font(.title3.weight(.semibold))
                        }
                        .padding(.vertical, 4)
                    }
                    if !appState.quietAgents.isEmpty {
                        row { path.append(Page.agents) } label: {
                            label("Change bot", symbol: "arrow.left.arrow.right")
                        }
                    }
                    if appState.quietTakesNewAgents {
                        row { makesAgent = true } label: { label("New bot", symbol: "plus") }
                    }
                }
                Section {
                    row { path.append(Page.voice) } label: { label("Voice", symbol: "waveform") } value: { voice }
                    row { path.append(Page.connections) } label: { label("Connections", symbol: "powerplug.portrait") }
                    row { path.append(Page.mail) } label: { label("Mail", symbol: "envelope") } value: {
                        mail.senders.first?.address ?? ""
                    }
                    row { path.append(Page.notifications) } label: { label("Notifications", symbol: "bell") } value: {
                        notifications.isEnabled ? String(localized: "On") : String(localized: "Off")
                    }
                    if !channels.isEmpty {
                        row { path.append(Page.channels) } label: {
                            label("Channels", symbol: "bubble.left.and.bubble.right")
                        }
                    }
                }
                Section {
                    Picker(selection: $appState.themePreference) {
                        Text("System").tag(ThemePreference.system)
                        Text("Light").tag(ThemePreference.light)
                        Text("Dark").tag(ThemePreference.dark)
                    } label: { label("Theme", symbol: "circle.lefthalf.filled") }
                        .tint(QuietTheme.textSecondary)
                }
                QuietSyncSection(controller: appState.syncedPreferences)
                QuietLockSection()
                Section("Advanced") {
                    row { upstream = .everything } label: { Text("All settings") }
                    Toggle("Use full Conduit UI", isOn: Binding(
                        get: { !quietEnabled },
                        set: { full in
                            guard full else { return }
                            dismiss()
                            quietEnabled = false
                        }
                    ))
                }
            }
            .listSectionSpacing(.compact)
            .quietFormBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .quietSheetToolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    QuietDoneButton { dismiss() }
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .agent: QuietAgentForm(showsSettings: true)
                case .agents:
                    QuietAgentPicker(changed: changedAgent)
                case .mail: QuietMailSettings()
                case .notifications: QuietNotificationsForm(notifications: .shared)
                // Upstream's Voice page alone, in this stack: opened as a
                // sheet it stood over all of upstream's settings, and its
                // Back went to that list and not here.
                case .voice:
                    QuietUpstreamSettings(page: .voice)
                        .navigationTitle("Voice")
                        .navigationBarTitleDisplayMode(.inline)
                case .channels: channelList
                case .channel(let source):
                    QuietChannelPage(source: source) { chat in
                        dismiss()
                        openChat(chat)
                    }
                    .background(QuietTheme.background)
                    .navigationTitle(Text(verbatim: source.label))
                    .environment(\.quietUsesNavigationTitles, true)
                case .connections:
                    QuietConnectionsForm(phone: appState.phoneSync, health: appState.healthSync,
                                         location: .shared, detail: $detail)
                        .navigationTitle("Connections")
                        .navigationBarTitleDisplayMode(.inline)
                        .navigationDestination(item: $detail) { QuietConnectionDetailPage(detail: $0) }
                }
            }
        }
        .tint(QuietTheme.accent)
        .sheet(item: $upstream) { _ in QuietUpstreamSettings() }
        .sheet(isPresented: $makesAgent) {
            QuietNewAgent { name, greets in
                dismiss()
                meetAgent(name, greets)
            }
        }
    }

    private var channelList: some View {
        Form {
            Section {
                ForEach(channels) { channel in
                    row { path.append(Page.channel(channel.source)) } label: {
                        Label { Text(verbatim: channel.source.label) } icon: {
                            Image(systemName: channel.source.iconName).foregroundStyle(QuietTheme.textPrimary)
                        }
                    } value: {
                        channel.isUnread ? String(localized: "New") : ""
                    }
                }
            } footer: {
                Text("Chats people started with your bot in other apps.")
            }
        }
        .quietFormBackground()
        .navigationTitle("Channels")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The live voice in use, or nothing for the classic one.
    private var voice: String {
        appState.configuredLiveVoiceEngine(profile: appState.activeProfile)?.liveVoiceModeName.displayName ?? ""
    }

    private func label(_ title: LocalizedStringKey, symbol: String) -> some View {
        QuietSettingLabel(title: title, symbol: symbol)
    }

    private func row(open: @escaping () -> Void, @ViewBuilder label: () -> some View,
                     value: () -> String = { "" }) -> some View {
        QuietSettingRow(value: value(), open: open, label: label)
    }
}

/// Upstream's Settings as it is, on its home page, a link's page or `page`.
struct QuietUpstreamSettings: View {
    var link: ConduitAppLink.SettingsLink?
    /// This one alone, in the stack it is opened in.
    var page: SettingsDestination?

    @Environment(\.quietStandsBeside) private var standsBeside
    @EnvironmentObject private var appState: AppState
    @State private var snapshot: SettingsSnapshot?

    var body: some View {
        // A stack is there before the settings are; an empty group never appears.
        ZStack {
            if let snapshot {
                SettingsView(
                    snapshot: snapshot,
                    saveTheme: { appState.themePreference = $0 },
                    persistBusyInputMode: { await appState.setBusyInputMode($0) },
                    persistChatResumeBehavior: { appState.setChatResumeBehavior($0) },
                    persistChatReturnSurface: { appState.setChatReturnSurface($0) },
                    loadProfileSettings: { await appState.loadProfileSettings(keys: $0) },
                    persistProfileSetting: { await appState.setProfileSetting($0, value: $1) },
                    loadProfileConfigOptions: { await appState.loadProfileConfigOptions() },
                    loadProfileModelDefaults: { await appState.loadProfileModelDefaults() },
                    persistProfileMainModel: { provider, model, reasoning in
                        await appState.setProfileMainModel(provider: provider, model: model, reasoning: reasoning)
                    },
                    reconnect: {
                        await appState.reconnect()
                        return appState.isConnected
                    },
                    disconnect: { appState.disconnect() },
                    // A window has its own way to close.
                    homeHeader: standsBeside ? AnyView(EmptyView()) : nil,
                    onlyPage: page
                )
            }
        }
        .onAppear {
            guard snapshot == nil else { return }
            appState.isSettingsSheetPresented = true
            var fresh = appState.makeSettingsSnapshot()
            fresh.opensAt = link.flatMap { appState.quietOffersSettings($0) ? $0 : nil }
            snapshot = fresh
        }
        .onDisappear {
            appState.isSettingsSheetPresented = false
            Task { await appState.refreshVoiceCapabilities() }
        }
    }
}

extension AppState {
    /// This host has the page a settings link names.
    func quietOffersSettings(_ link: ConduitAppLink.SettingsLink) -> Bool {
        switch link {
        case .voice, .plugin, .appearance: true
        case .calls: supportsHermesCalls
        case .health: showsHealthSettings
        case .location: showsLocationSettings
        case .phone: showsPhoneSettings
        }
    }
}
