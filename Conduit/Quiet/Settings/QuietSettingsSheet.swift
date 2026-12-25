import SwiftUI

/// Quiet's settings. For now, the way into every upstream setting and the
/// switch back to the full UI; the rest comes with Phase 3.
struct QuietSettingsSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage(QuietPreference.key) private var quietEnabled = QuietPreference.defaultValue
    @State private var showsEverySetting = false
    @AppStorage(QuietBrowserAddress.key) private var browserAddress = ""
    @AppStorage(QuietArtifactSite.addressKey) private var siteAddress = QuietArtifactSite.defaultAddress

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $siteAddress)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Artifacts site")
                } footer: {
                    if QuietArtifactSite.url(siteAddress) == nil {
                        Text("Needs an address that starts with https.")
                    } else {
                        Text("Where the Library's apps come from.")
                    }
                }
                Section {
                    TextField("Address", text: $browserAddress)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Agent's browser")
                } footer: {
                    if browserAddress.isEmpty {
                        Text("Add the address of Camofox's viewer to watch your agent browse and take over.")
                    } else if QuietBrowserAddress.url(browserAddress) == nil {
                        Text("Needs an address that starts with https.")
                    } else {
                        Text("Anyone who can open this address can use the browser. Keep it behind a sign-in.")
                    }
                }
                Section("Advanced") {
                    Button {
                        showsEverySetting = true
                    } label: {
                        LabeledContent("All settings") {
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
            .scrollContentBackground(.hidden)
            .background(QuietTheme.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showsEverySetting) { QuietUpstreamSettings(link: nil) }
    }
}

/// Upstream's Settings as it is, on its home page or a link's page.
struct QuietUpstreamSettings: View {
    let link: ConduitAppLink.SettingsLink?

    @EnvironmentObject private var appState: AppState
    @State private var snapshot: SettingsSnapshot?

    var body: some View {
        Group {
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
                    disconnect: { appState.disconnect() }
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
