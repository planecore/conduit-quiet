import SwiftUI

/// Quiet's own settings, shared by every device on one Hermes. Conduit's
/// plugin keeps them, beside upstream's preferences and by the same rules.
/// Those have a copy for each agent; these have one, in Hermes' first
/// profile, so switching agents never brings an old look back.
@MainActor
@Observable
final class QuietSettingsSync {
    static let shared = QuietSettingsSync()

    enum State: Equatable { case idle, syncing, synced(Date), failed }

    private(set) var state = State.idle
    /// Counts the asks: one that waited and isn't the latest gives way to it.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private let defaults: UserDefaults

    private static let ledgerKey = "quiet.settings.sync"
    /// Always sent, so a host without it has never kept these.
    static let markKey = "quiet.theme"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var ledgers: [String: SyncedPreferencesLedgerEntry] {
        get {
            defaults.data(forKey: Self.ledgerKey)
                .flatMap { try? JSONDecoder().decode([String: SyncedPreferencesLedgerEntry].self, from: $0) } ?? [:]
        }
        set { if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.ledgerKey) } }
    }

    func turnedOff() { state = .idle }

    /// Shares what changed here and takes the rest. `put` sends the changes
    /// and answers with everything the host keeps. True when this device
    /// took something.
    func sync(_ slots: [SyncedPreferenceSlot], with dashboard: String, onlyIfChanged: Bool = false,
              put: ([String: Any]) async throws -> [String: Any]?) async -> Bool {
        // One at a time, and the latest ask is the one that runs next, with
        // its own slots and its own Hermes, whatever came of the one before:
        // a second ask used to run again with the first one's, and not at
        // all once the first had failed.
        asked += 1
        let mine = asked
        while state == .syncing {
            guard (try? await Task.sleep(for: .milliseconds(120))) != nil else { return false }
        }
        guard mine == asked else { return false }
        return await once(slots, with: dashboard, onlyIfChanged: onlyIfChanged, put: put)
    }

    private func once(_ slots: [SyncedPreferenceSlot], with dashboard: String, onlyIfChanged: Bool,
                      put: ([String: Any]) async throws -> [String: Any]?) async -> Bool {
        var ledger = ledgers[dashboard]
        var changes = ledger == nil ? [:] : SyncedPreferencesEngine.changes(slots: slots, ledger: ledger, host: nil, start: .useHost)
        if onlyIfChanged, ledger != nil, changes.isEmpty { return false }
        state = .syncing
        do {
            var uploaded = Set(changes.keys)
            var before = SyncedPreferencesEngine.snapshot(slots)
            guard var host = try await put(changes) else { throw URLError(.cannotParseResponse) }
            if ledger == nil || host[Self.markKey] == nil {
                // The first time with this host, or it lost its copy: its
                // side wins, and what only this device has is added to it.
                ledger = nil
                before = SyncedPreferencesEngine.snapshot(slots)
                changes = [:]
                for slot in slots {
                    guard let own = slot.read() else { continue }
                    let joined = Self.joined(own, host[slot.key])
                    if SyncedPreferencesEngine.canonical(joined) != SyncedPreferencesEngine.canonical(host[slot.key]) {
                        changes[slot.key] = joined
                    }
                }
                if !changes.isEmpty {
                    guard let answer = try await put(changes) else { throw URLError(.cannotParseResponse) }
                    host = answer
                }
                // The joined ones are news here too.
                uploaded = []
            }
            let entry = SyncedPreferencesEngine.apply(host: host, slots: slots, uploaded: uploaded, ledger: ledger, before: before)
            ledgers[dashboard] = entry
            state = .synced(Date())
            return SyncedPreferencesEngine.snapshot(slots) != before
        } catch {
            state = .failed
            return false
        }
    }

    /// The host's value, with what a list or a map has only here.
    static func joined(_ own: Any, _ host: Any?) -> Any {
        guard let host else { return own }
        if let own = own as? [String: Any], let host = host as? [String: Any] { return host.merging(own) { theirs, _ in theirs } }
        if let own = own as? [[String: Any]], let host = host as? [[String: Any]] {
            func name(_ item: [String: Any]) -> [String] {
                ["kind", "ref", "profile", "dashboard"].map { item[$0] as? String ?? "" }
            }
            let known = Set(host.map(name))
            return host + own.filter { !known.contains(name($0)) }
        }
        return host
    }
}

extension AppState {
    /// What Quiet shares. Never a password, who may see what on this device
    /// or what it may read, nor upstream's own preferences.
    var quietSettingSlots: [SyncedPreferenceSlot] {
        let defaults = syncedPreferences.defaults
        return [
            SyncedPreferenceSlot(
                key: QuietSettingsSync.markKey,
                read: { [weak self] in self?.themePreference.rawValue },
                write: { [weak self] value in
                    guard let theme = (value as? String).flatMap(ThemePreference.init(rawValue:)) else { return }
                    self?.themePreference = theme
                }
            ),
            quietSpacesSlot(defaults),
            SyncedPreferenceSlot(
                key: "quiet.goals.jobs",
                read: { defaults.dictionary(forKey: QuietBackgroundJob.key) as? [String: Bool] },
                write: { defaults.set($0 as? [String: Bool], forKey: QuietBackgroundJob.key) }
            ),
            Self.quietAddressSlot("quiet.artifacts.address", QuietArtifactSite.addressKey, defaults) {
                QuietArtifactSite.url($0) != nil
            },
            Self.quietAddressSlot("quiet.browser.address", QuietBrowserAddress.key, defaults) {
                QuietBrowserAddress.url($0) != nil
            },
            Self.quietAddressSlot("quiet.relay.address", PushNotificationService.relayURLDefaultsKey, defaults) {
                PushNotificationService.isValidRelayInput($0)
            } changed: {
                Task { await PushNotificationService.shared.applyRelayChange() }
            },
            .defaults("quiet.suggested_replies", Predictive.repliesKey, .bool, in: defaults),
        ] + quietBotReadSlots
    }

    /// An address this device wouldn't take when typed isn't taken from
    /// another one either.
    private static func quietAddressSlot(_ key: String, _ localKey: String, _ defaults: UserDefaults,
                                         allows: @escaping (String) -> Bool,
                                         changed: @escaping () -> Void = {}) -> SyncedPreferenceSlot {
        SyncedPreferenceSlot(
            key: key,
            read: { defaults.string(forKey: localKey).flatMap { $0.isEmpty ? nil : $0 } },
            write: { value in
                let address = value as? String ?? ""
                guard address.isEmpty || allows(address) else { return }
                defaults.set(address, forKey: localKey)
                changed()
            }
        )
    }

    /// Each device has its own id for a dashboard, so a page's goes by address.
    private func quietSpacesSlot(_ defaults: UserDefaults) -> SyncedPreferenceSlot {
        let registry = savedDashboardRegistry
        return SyncedPreferenceSlot(
            key: "quiet.spaces",
            read: {
                guard let data = defaults.data(forKey: QuietSpaces.key),
                      let spaces = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
                return spaces.map { space in
                    guard let id = (space["dashboard"] as? String).flatMap(UUID.init(uuidString:)),
                          let saved = registry.dashboards.first(where: { $0.id == id }) else { return space }
                    return space.merging(["dashboard": saved.normalizedURL]) { $1 }
                }
            },
            write: { value in
                let spaces = (value as? [[String: Any]] ?? []).map { space in
                    guard let address = space["dashboard"] as? String,
                          let saved = registry.dashboard(claiming: address) else { return space }
                    return space.merging(["dashboard": saved.id.uuidString]) { $1 }
                }
                guard let data = try? JSONSerialization.data(withJSONObject: spaces),
                      (try? JSONDecoder().decode([QuietSpace].self, from: data)) != nil else { return }
                defaults.set(data, forKey: QuietSpaces.key)
                NotificationCenter.default.post(name: QuietSpaces.arrived, object: nil)
            }
        )
    }

    func quietSyncSettings(onlyIfChanged: Bool = false) async {
        guard syncedPreferences.isEnabled, isConnected, supportsSyncedPreferences,
              let dashboard = activeDashboardID, let bridge = dashboardTicketBridge else { return }
        let took = await QuietSettingsSync.shared.sync(
            quietSettingSlots, with: dashboard.uuidString, onlyIfChanged: onlyIfChanged
        ) { [weak self] changes in
            let answer = try await bridge.requestJSON(path: SyncedPreferencesEngine.path, method: "PUT", body: [
                "installation_id": self?.agentSettings.installationID ?? "",
                "device": SyncedPreferencesController.deviceName,
                "changes": changes,
            ])
            // Another Hermes, or turned off, by the time it answered.
            guard let self, bridge === self.dashboardTicketBridge, self.syncedPreferences.isEnabled else { throw CancellationError() }
            return SyncedPreferencesEngine.hostValues(answer)
        }
        if took { objectWillChange.send() }
    }

    /// Another device shares its settings through this Hermes already.
    func quietHostSharesSettings() async -> Bool? {
        guard supportsSyncedPreferences, let bridge = dashboardTicketBridge else { return nil }
        if await hostHasSyncedPreferences() == true { return true }
        guard let answer = try? await bridge.requestJSON(path: SyncedPreferencesEngine.path) else { return nil }
        return SyncedPreferencesEngine.hostValues(answer).map { $0[QuietSettingsSync.markKey] != nil }
    }

    func quietSetSync(_ on: Bool) async {
        if let dashboard = activeDashboardID { QuietPreferenceSync.settle(dashboard) }
        await setSyncedPreferencesEnabled(on, start: .useHost)
        if on { await quietSyncSettings() } else { QuietSettingsSync.shared.turnedOff() }
    }
}

/// The switch for it, in Quiet's settings.
struct QuietSyncSection: View {
    @ObservedObject var controller: SyncedPreferencesController
    var sync = QuietSettingsSync.shared

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { controller.isEnabled }, set: { on in Task { await appState.quietSetSync(on) } })) {
                Label { Text("Sync between devices") } icon: {
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(QuietTheme.textPrimary)
                }
            }
            .disabled(!appState.supportsSyncedPreferences && !controller.isEnabled)
            if controller.isEnabled, let line {
                HStack {
                    Text(verbatim: line).foregroundStyle(QuietTheme.textSecondary)
                    Spacer()
                    if sync.state == .syncing {
                        ProgressView()
                    } else {
                        Button("Sync now") { Task { await appState.quietSyncSettings() } }.disabled(!appState.isConnected)
                    }
                }
                .font(.subheadline)
            }
        } footer: {
            Text(footer)
        }
    }

    private var line: String? {
        switch sync.state {
        case .idle: nil
        case .syncing: String(localized: "Syncing")
        case .synced(let date):
            String(localized: "Synced at \(date.formatted(date: .omitted, time: .shortened))")
        case .failed: String(localized: "Couldn't sync.")
        }
    }

    private var footer: LocalizedStringKey {
        appState.supportsSyncedPreferences || controller.isEnabled
            ? "Your look, spaces, goals, addresses and voice settings, on every device that uses this Hermes. The browser's password goes through iCloud Keychain."
            : appState.isConnected ? "Needs a newer Conduit plugin on your Hermes." : "Connect to your Hermes first."
    }
}
