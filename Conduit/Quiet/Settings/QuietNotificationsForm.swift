import SwiftUI

/// Which moments reach the person, and through which relay. Everything else
/// about notifications stays in upstream's Settings.
struct QuietNotificationsForm: View {
    @ObservedObject var notifications: PushNotificationService

    @EnvironmentObject private var appState: AppState
    @AppStorage(PushNotificationService.relayURLDefaultsKey) private var savedRelay = ""
    @State private var relay = ""

    /// Apple delivers only through a key of the team that signed the app, so
    /// upstream's relay can't reach this build.
    static func canDeliver(savedRelay: String, bundleID: String? = Bundle.main.bundleIdentifier) -> Bool {
        bundleID == QuietAppIdentity.upstreamBundleID
            || PushNotificationService.configuredRelayURL(from: savedRelay) != PushNotificationService.upstreamRelayURL
    }

    private var canDeliver: Bool { Self.canDeliver(savedRelay: savedRelay) }

    var body: some View {
        Form {
            Section {
                Toggle("Notifications", isOn: Binding(
                    get: { notifications.isEnabled },
                    set: { on in Task { await turn(on) } }
                ))
                .disabled(notifications.isWorking || notifications.isPairing || !notifications.isEnabled && !canDeliver)
                if notifications.authorizationStatus == .denied {
                    Button(QuietMac.isMac ? "Allow them in System Settings" : "Allow them in iPhone Settings") {
                        SystemSettings.open(.notifications)
                    }
                }
            } footer: {
                if let error = notifications.lastError {
                    Text(verbatim: error).foregroundStyle(QuietTheme.negative)
                } else if !canDeliver {
                    Text("Add your own relay below first. Conduit's relay can't reach this app.")
                }
            }
            if notifications.isEnabled {
                Section("Tell me when") {
                    toggle("It needs my OK", \.approvalNeeded)
                    toggle("It has a question", \.inputNeeded)
                    toggle("A reply is ready", \.responseReady)
                    toggle("Something failed", \.turnFailed)
                    toggle("Work in the background ends", \.backgroundTaskFinished)
                    if appState.offersFeeds { toggle("The feed has something new", \.feedReport) }
                }
                Section {
                    toggle("Sound when it waits for me", \.attentionSound)
                    toggle("Sound when it's done", \.completionSound)
                    Picker("Shows", selection: Binding(
                        get: { notifications.preferences.detail },
                        set: { detail in Task { await notifications.setDetail(detail) } }
                    )) {
                        ForEach(NotificationDetail.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    }
                }
            }
            Section {
                TextField("https://push.example.com", text: $relay)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(saveRelay)
                if relay.trimmingCharacters(in: .whitespaces) != savedRelay || notifications.relayMovePending {
                    Button("Save", action: saveRelay)
                        .disabled(notifications.isWorking || !PushNotificationService.isValidRelayInput(relay))
                }
            } header: {
                Text("Your relay")
            } footer: {
                if let notice = notifications.relayNotice {
                    Text(verbatim: notice)
                } else if !PushNotificationService.isValidRelayInput(relay) {
                    Text("Needs an address that starts with https.")
                } else {
                    Text(QuietMac.isMac ? "The server that sends to this Mac, with your own Apple key. The same one as your iPhone's."
                                        : "The server that sends to this iPhone, with your own Apple key.")
                }
            }
        }
        .quietFormBackground()
        .tint(QuietTheme.accent)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { relay = savedRelay }
        .task {
            await notifications.refresh()
            await notifications.refreshMeta()
        }
    }

    private func toggle(_ title: LocalizedStringKey,
                        _ key: WritableKeyPath<ConduitNotificationPreferences, Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { notifications.preferences[keyPath: key] },
            set: { on in
                Haptics.selection()
                Task { await notifications.setPreference(key, enabled: on) }
            }
        ))
    }

    private func turn(_ on: Bool) async {
        if on { await notifications.enable() } else { await notifications.disable() }
        // Pairs the host now rather than on the next connect.
        if notifications.isEnabled { await appState.refreshNotifierPluginStatus() }
    }

    private func saveRelay() {
        guard !notifications.isWorking, PushNotificationService.isValidRelayInput(relay) else { return }
        relay = relay.trimmingCharacters(in: .whitespacesAndNewlines)
        savedRelay = relay
        Task { await notifications.applyRelayChange() }
    }
}
