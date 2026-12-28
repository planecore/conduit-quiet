import SwiftUI

/// Upstream's own page for one connection, with everything about it.
enum QuietConnectionDetail: String, Identifiable, Hashable {
    case phone, health, location, shortcutInbox, servers, skills, feeds
    var id: String { rawValue }
}

/// What the agent may use from this iPhone and the web: one switch each.
/// The switches write upstream's preferences through its own calls, consent
/// sheets included, so its pages and the bridges see no difference.
struct QuietConnectionsForm: View {
    @ObservedObject var phone: PhoneSyncEngine
    @ObservedObject var health: HealthSyncEngine
    @ObservedObject var location: LocationSharingController
    /// The page's title as its first row, where no navigation bar shows it.
    var heading: LocalizedStringKey?
    @Binding var detail: QuietConnectionDetail?

    /// What waits for a yes, or for how to stop.
    private enum Ask: Identifiable {
        case phone(PhoneSyncPreferences), health, allHealth, location(LocationSharingController.Layer)

        var id: String {
            switch self {
            case .phone: "phone"
            case .health: "health"
            case .allHealth: "allHealth"
            case .location(.talking): "talking"
            case .location(.background): "background"
            }
        }
    }

    private enum Stop: Identifiable {
        case phone, health
        var id: Self { self }
    }

    @EnvironmentObject private var appState: AppState
    @State private var ask: Ask?
    /// Agreed to; iOS's own permission sheet can't show over this one.
    @State private var agreed: Ask?
    @State private var stop: Stop?
    /// Shown while iOS and the host are asked.
    @State private var pending: PhoneSyncPreferences?
    @State private var isWorking = false
    @State private var failure: String?
    @AppStorage(QuietBrowserAddress.key) private var browserAddress = ""
    @State private var forgotPassword = false
    /// The margins count from the window's edges, not the safe area's.
    @State private var sideInsets = EdgeInsets()
    @AppStorage(QuietEveryone.key) private var sharesEveryone = false
    @AppStorage(QuietEveryone.totalKey) private var contactTotal = 0
    @AppStorage(QuietArtifactSite.addressKey) private var siteAddress = ""
    @Environment(\.quietStandsBeside) private var standsBeside

    var body: some View {
        Form {
            if let heading {
                Section {
                    Text(heading)
                        .font(.largeTitle.bold())
                        .foregroundStyle(QuietTheme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                .listSectionSpacing(.compact)
            }
            agentsSection
            phoneSection
            if !QuietMac.isMac || health.source.isAvailable { healthSection }
            locationSection
            webSection
        }
        .contentMargins(.leading, QuietTheme.pageMargin + sideInsets.leading, for: .scrollContent)
        .contentMargins(.trailing, QuietTheme.pageMargin + sideInsets.trailing, for: .scrollContent)
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { sideInsets = $0 }
        .scrollContentBackground(.hidden)
        // In Settings, as its other pages.
        .background(standsBeside ? QuietTheme.formBackground : QuietTheme.background)
        .disabled(isWorking)
        .task {
            location.readConfigIfNeeded()
            location.retryConfigSave()
            appState.activateLocationSharing()
            location.refreshAuthorization()
            location.clearExpiredPause()
            await appState.quietRefreshEveryone()
        }
        .sheet(item: $ask, onDismiss: turnOnAgreed) { consent($0) }
        .alert(Text(verbatim: failure ?? ""), isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog(
            "Stop sharing?",
            isPresented: Binding(get: { stop != nil }, set: { if !$0 { stop = nil } }),
            titleVisibility: .visible,
            presenting: stop
        ) { stop in
            Button("Stop and delete it from the host", role: .destructive) { turnOff(stop, delete: true) }
            Button("Stop, keep what's there") { turnOff(stop, delete: false) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(QuietMac.isMac
                ? "Your bot can't use it anymore. Deleting also removes what this Mac already sent."
                : "Your bot can't use it anymore. Deleting also removes what this iPhone already sent.")
        }
    }

    // MARK: Sections

    private var choices: PhoneSyncPreferences { pending ?? phone.preferences }

    private func isServed(_ capability: String) -> Bool { appState.notifierPlugin.reports(capability) }

    private var agentsSection: some View {
        Section {
            more("MCP servers", .servers, symbol: "point.3.connected.trianglepath.dotted")
            more("Skills, tools and plugins", .skills, symbol: "hammer")
            // Upstream makes a feed from its Inbox, which Quiet doesn't show.
            more("Feeds", .feeds, symbol: "tray.full")
        } header: {
            Text("Your bots")
        } footer: {
            if appState.quietTeam.count > 1 {
                Text("MCP servers are for all your bots or the ones you choose. The rest is \(appState.quietAgentName)'s own.")
            }
        }
    }

    private var phoneSection: some View {
        Section {
            ForEach(QuietPhoneShare.allCases.filter { share in
                if QuietMac.isMac, !share.isOnMac { return false }
                return share.isBasic || share.isOn(in: choices)
                    || isServed(share.capability) && (share != .alarms || phone.alarmSource.isSupported)
            }) { share in
                row(share.title, detail: share.detail, symbol: share.symbol, isOn: Binding(
                    get: { share.isOn(in: choices) },
                    set: { set(share, $0) }
                ))
                .disabled(!share.isOn(in: choices) && !isServed(share.capability))
                if share == .contacts, share.isOn(in: phone.preferences) { people }
            }
            // Off until chosen, and only while there is something it covers.
            if phone.preferences.isOn, choices.takesPlainChanges {
                row(String(localized: "Change without asking"),
                    detail: String(localized: "Events, reminders and alarms: added, changed and deleted with no card to approve"),
                    symbol: "bolt", isOn: Binding(
                        get: { choices.changesWithoutAsking },
                        set: { setChangesWithoutAsking($0) }
                    ))
            }
            // Off, upstream's page shows a draft with switches already on.
            if phone.preferences.isOn { more("Details", .phone, symbol: "ellipsis.circle") }
            more("Shortcuts inbox", .shortcutInbox, symbol: "tray")
        } header: {
            Text(QuietMac.isMac ? "This Mac" : "This iPhone")
        } footer: {
            if !isServed(AppState.phoneSyncCapability) {
                Text(verbatim: missing)
            } else {
                Text("Goes only to your Hermes. Your bot asks before it changes anything, unless you choose otherwise.")
            }
        }
    }

    /// Who of the contacts goes: those picked in "Details", or everyone.
    private var people: some View {
        Picker(selection: Binding(
            get: { sharesEveryone },
            set: { everyone in
                Haptics.selection()
                run { try await appState.quietShareEveryone(everyone) } describe: { _ in
                    QuietMac.isMac
                        ? String(localized: "Allow contacts for this app in System Settings, then try again.")
                        : String(localized: "Allow all contacts for this app in iOS Settings, then try again.")
                }
            }
        )) {
            Text("People I pick").tag(false)
            Text("Everyone").tag(true)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Who").foregroundStyle(QuietTheme.textPrimary)
                    Text(verbatim: peopleCount).font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                }
            } icon: {
                Image(systemName: "person.2").foregroundStyle(QuietTheme.textPrimary)
            }
        }
        .pickerStyle(.menu)
        .tint(QuietTheme.textSecondary)
    }

    private var peopleCount: String {
        let count = phone.people.count
        guard sharesEveryone, contactTotal > PhonePerson.maximum else {
            return count == 0 ? String(localized: "Add people in Details") : String(localized: "\(count) people")
        }
        return String(localized: "\(count) of \(contactTotal). Your Hermes keeps \(PhonePerson.maximum): the fullest cards, and anyone your messages name.")
    }

    private var healthSection: some View {
        let isOn = appState.healthSyncPreferences.isOn
        let canShare = isOn || (health.source.isAvailable && isServed(AppState.healthSyncCapability))
        return Section {
            row(String(localized: "Health"), detail: nil, symbol: "heart", isOn: Binding(
                get: { isOn },
                set: { on in
                    Haptics.selection()
                    if on { ask = .health } else { stop = .health }
                }
            ))
            .disabled(!canShare)
            if QuietHealthShare.isEverything(appState.healthSyncPreferences) {
                more("Everything is shared", .health, symbol: "checkmark.circle")
            } else {
                Button("Allow all") {
                    Haptics.selection()
                    if isOn { shareAllHealth() } else { ask = .allHealth }
                }
                .disabled(!canShare)
                if isOn { more("Details", .health, symbol: "ellipsis.circle") }
            }
        } footer: {
            if !health.source.isAvailable {
                Text("Apple Health isn't available on this device.")
            } else if !QuietHealthShare.isEverything(appState.healthSyncPreferences) {
                Text("Allow all shares every kind of health data, each reading, and all of your history.")
            }
        }
    }

    private var locationSection: some View {
        Section {
            layerRow(.talking, title: String(localized: "While you talk"), symbol: "location")
            // Nothing wakes a Mac app when the Mac moves.
            if !QuietMac.isMac || location.settings.background {
                layerRow(.background, title: String(localized: "In the background"), symbol: "location.circle")
            }
            more("Places and details", .location, symbol: "mappin.and.ellipse")
        } header: {
            Text("Location")
        }
    }

    private func layerRow(_ layer: LocationSharingController.Layer, title: String, symbol: String) -> some View {
        let isOn = layer == .talking ? location.settings.talking : location.settings.background
        return row(title, detail: nil, symbol: symbol, isOn: Binding(
            get: { isOn },
            set: { on in
                Haptics.selection()
                if on { ask = .location(layer) } else { Task { await location.turnOff(layer) } }
            }
        ))
        .disabled(!isOn && !(isServed(LocationSharingController.capability) && appState.locationDestination != nil))
    }

    private var webSection: some View {
        Group {
            Section {
                address($siteAddress)
            } header: {
                Text("Artifacts site")
            } footer: {
                if siteAddress.isEmpty {
                    Text("Add your Artifacts site's address to see its apps in the Library.")
                } else if QuietArtifactSite.url(siteAddress) == nil {
                    Text("Needs an address that starts with https.")
                } else {
                    Text("Where the Library's apps come from.")
                }
            }
            Section {
                address($browserAddress)
                if let base = QuietBrowserAddress.url(browserAddress), !forgotPassword,
                   QuietBrowserAddress.password(base) != nil {
                    Button("Forget its password", role: .destructive) {
                        QuietBrowserAddress.keep(password: nil, for: base)
                        forgotPassword = true
                    }
                }
            } header: {
                Text("Bot's browser")
            } footer: {
                if browserAddress.isEmpty {
                    Text("Add the address of Camofox's viewer to watch your bot browse and take over.")
                } else if QuietBrowserAddress.url(browserAddress) == nil {
                    Text("Needs an address that starts with https.")
                } else {
                    Text("Anyone who can open this address can use the browser. Keep it behind a sign-in.")
                }
            }
        }
    }

    // MARK: Rows

    private func row(_ title: String, detail: String?, symbol: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).foregroundStyle(QuietTheme.textPrimary)
                    if let detail {
                        Text(verbatim: detail).font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                    }
                }
            } icon: {
                Image(systemName: symbol).foregroundStyle(QuietTheme.textPrimary)
            }
        }
        .tint(QuietTheme.accent)
    }

    private func more(_ title: LocalizedStringKey, _ page: QuietConnectionDetail, symbol: String) -> some View {
        QuietSettingRow(title, symbol: symbol) { detail = page }
    }

    private func address(_ text: Binding<String>) -> some View {
        TextField("Address", text: text)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private var missing: String {
        appState.isConnected
            ? PluginUpdateAsk.text(String(localized: "Update the Conduit plugin on your Hermes host to use these."))
            : String(localized: "Connect to your Hermes to use these.")
    }

    // MARK: Consent

    private var host: String {
        appState.connection.flatMap { URL(string: $0.baseUrl)?.host } ?? appState.connection?.baseUrl ?? ""
    }

    @ViewBuilder
    private func consent(_ ask: Ask) -> some View {
        let accept = {
            agreed = ask
            self.ask = nil
        }
        let cancel = { self.ask = nil }
        switch ask {
        case .phone:
            PhoneSharingConsentSheet(profile: appState.activeProfile, host: host, accept: accept, cancel: cancel)
        case .health, .allHealth:
            HealthSharingConsentSheet(profile: appState.activeProfile, host: host, accept: accept, cancel: cancel)
        case .location:
            LocationSharingConsentSheet(
                profile: appState.activeProfile, host: host,
                isHermesCloud: LocationSettingsText.isHermesCloud(host: host),
                otherProfiles: !location.settings.isOn && LocationSharingController.otherProfiles(
                    turningOn: location.settings, bound: location.binding,
                    to: appState.locationDestination, offered: offersProfiles
                ),
                accept: accept, cancel: cancel
            )
        }
    }

    private var offersProfiles: Bool { isServed(LocationSharingController.profilesCapability) }

    private func set(_ share: QuietPhoneShare, _ on: Bool) {
        Haptics.selection()
        let next = share.set(on, in: phone.preferences)
        guard phone.preferences.isOn else {
            if on { ask = .phone(share.set(true, in: PhoneSyncPreferences())) }
            return
        }
        // Nothing left to share is stopping, which has its own question.
        guard next.sharesAnything else { return stop = .phone }
        pending = next
        run { try await appState.updatePhoneSync(next) } describe: { PhoneSyncEngine.describe($0) }
    }

    private func setChangesWithoutAsking(_ on: Bool) {
        Haptics.selection()
        var next = phone.preferences
        next.changesWithoutAsking = on
        pending = next
        run { try await appState.updatePhoneSync(next) } describe: { PhoneSyncEngine.describe($0) }
    }

    private func turnOnAgreed() {
        guard let ask = agreed else { return }
        agreed = nil
        switch ask {
        case .phone(let choices):
            pending = choices
            run { try await appState.turnOnPhoneSync(choices) } describe: { PhoneSyncEngine.describe($0) }
        case .health:
            // What upstream's page starts with; its page narrows it.
            run {
                try await appState.turnOnHealthSync(
                    categories: [.activity, .heart, .sleep, .workouts], detailed: [], history: .default
                )
            } describe: { HealthSyncEngine.describe($0) }
        case .allHealth: shareAllHealth()
        case .location(let layer):
            guard let destination = appState.locationDestination else { return }
            run {
                try await location.turnOn(layer, destination: destination, otherProfiles: offersProfiles)
                await appState.locationHostConnected()
            } describe: { UserFacingError.message(for: $0) }
        }
    }

    private func shareAllHealth() {
        let isOn = appState.healthSyncPreferences.isOn
        run {
            let share = isOn ? appState.updateHealthSync : appState.turnOnHealthSync
            try await share(QuietHealthShare.categories, QuietHealthShare.detailed, QuietHealthShare.history)
        } describe: { HealthSyncEngine.describe($0) }
    }

    private func turnOff(_ stop: Stop, delete: Bool) {
        isWorking = true
        failure = nil
        Task {
            let done = switch stop {
            case .phone: await appState.turnOffPhoneSync(deleteFromHost: delete)
            case .health: await appState.turnOffHealthSync(deleteFromHost: delete)
            }
            if !done {
                failure = String(localized: "It's off. What was sent is deleted the next time your Hermes connects.")
            }
            isWorking = false
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void,
                     describe: @escaping @MainActor (Error) -> String?) {
        isWorking = true
        failure = nil
        Task {
            do { try await work() } catch {
                failure = describe(error)
                Haptics.error()
            }
            // What was saved: a no to iOS leaves that switch off.
            pending = nil
            isWorking = false
        }
    }
}

/// Upstream's page behind a "Details" row.
struct QuietConnectionDetailPage: View {
    let detail: QuietConnectionDetail
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            switch detail {
            case .phone: PhoneSettingsPage(engine: appState.phoneSync)
            case .health: HealthSettingsPage(engine: appState.healthSync)
            case .location:
                LocationSettingsPage(controller: .shared, engine: LocationSharingController.shared.engine)
            case .shortcutInbox: ShortcutInboxSettingsPage()
            case .servers: QuietServersPage()
            case .skills: CapabilitiesView()
            case .feeds: QuietFeedsPage()
            }
        }
        .readableSettingsColumn()
    }
}

/// Connectors, from the sidebar.
struct QuietConnectorsPage: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.quietUsesNavigationTitles) private var usesNavigationTitles
    @State private var detail: QuietConnectionDetail?

    var body: some View {
        QuietConnectionsForm(phone: appState.phoneSync, health: appState.healthSync, location: .shared,
                             heading: usesNavigationTitles ? nil : "Connectors", detail: $detail)
        .quietNavigationTitle(Text("Connectors"))
        .readableChatColumn()
        .sheet(item: $detail) { page in
            NavigationStack {
                QuietConnectionDetailPage(detail: page)
                    .navigationBarTitleDisplayMode(.inline)
                    .quietSheetToolbar {
                        ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { detail = nil } }
                    }
            }
            .tint(QuietTheme.accent)
        }
    }
}
