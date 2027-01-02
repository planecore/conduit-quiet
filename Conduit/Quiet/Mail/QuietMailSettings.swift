import SwiftUI

/// Settings > Mail: the account this device sends the person's email with.
struct QuietMailSettings: View {
    private enum Outcome: Equatable { case works, failed(String) }

    @EnvironmentObject private var appState: AppState
    @ObservedObject private var identity = QuietMailIdentity.shared
    @AppStorage(QuietMailIdentity.asksKey) private var asks = false
    @State private var name = ""
    @State private var address = ""
    @State private var signIn = ""
    @State private var others = ""
    @State private var password = ""
    @State private var hasPassword = false
    @State private var isChecking = false
    @State private var outcome: Outcome?
    @State private var asksToRemove = false
    @State private var places: QuietMailPlaces?

    private var manage: QuietHostPlugin.Manage? { appState.quietPluginManager(profile: appState.activeProfile) }

    private static let passwordPage = URL(string: "https://account.apple.com")!

    /// Nil while something is missing or isn't an address.
    private var typed: QuietMailAccount? {
        guard let main = QuietMailAddress(address), main.name.isEmpty, let others = QuietMailAddress.list(others) else { return nil }
        let signIn = signIn.trimmingCharacters(in: .whitespaces)
        guard signIn.isEmpty || QuietMailAddress(signIn) != nil else { return nil }
        let new = QuietMailAccount.password(from: password)
        guard let secret = new.isEmpty ? identity.keychain.load()?.password : new, !secret.isEmpty else { return nil }
        return QuietMailAccount(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines), address: main, others: others.filter { !$0.isSame(main) },
            signIn: signIn.isEmpty ? nil : signIn, password: secret
        )
    }

    var body: some View {
        Form {
            Section {
                row("Name", "person") { TextField("Name", text: $name).textContentType(.name) }
                row("Address", "envelope") { email("name@icloud.com", $address) }
                row("Password", "key") {
                    SecureField(
                        "Password", text: $password, prompt: hasPassword ? Text("Saved") : Text(verbatim: "xxxx-xxxx-xxxx-xxxx")
                    )
                    // Not the Apple Account's own, which AutoFill would offer.
                    .textContentType(.oneTimeCode)
                }
                Link(destination: Self.passwordPage) { QuietSettingLabel(title: "Make an app-specific password", symbol: "arrow.up.forward.square") }
            } footer: {
                Text("Your bot writes emails, and only you send them, from this device. iCloud Mail needs a password made for this app: open Sign-In and Security, then App-Specific Passwords. Make one for this app alone, so you can take it back alone.\n\nIt stays in this device's Keychain. Your other devices and your Hermes never get it, so set up Mail on each device you send from. It stays until you remove it below, also when you sign out of your Hermes.")
            }
            Section {
                row("Other addresses", "at") { email("me@example.com", $others) }
                row("Sign in with", "person.badge.key") { email("name@icloud.com", $signIn) }
            } footer: {
                Text("Aliases or your own domain's addresses, with commas between them. Sign in with your iCloud Mail address when the one above is another.")
            }
            Section {
                Button { check() } label: {
                    HStack {
                        hasPassword ? Text("Save and check connection") : Text("Check connection")
                        Spacer()
                        if isChecking { ProgressView() }
                    }
                }
                .disabled(typed == nil || isChecking)
            } footer: {
                switch outcome {
                case .works: Text("It works. Nothing was sent.")
                case .failed(let why): Text(verbatim: why).foregroundStyle(QuietTheme.negative)
                case nil: Text("Signs in to your mail server and sends nothing.")
                }
            }
            if BiometricAuth.isAvailable || asks {
                Section {
                    Toggle(isOn: Binding(get: { asks }, set: setAsks)) {
                        let isTouch = BiometricAuth.status.kind == .touchID
                        QuietSettingLabel(title: isTouch ? "Touch ID before Send" : "Face ID before Send", symbol: isTouch ? "touchid" : "faceid")
                    }
                }
            }
            QuietMailPluginSection(places: places, manage: manage) { places?.agent = .on }
            if !identity.isMissing {
                Section {
                    Button("Remove from this device", role: .destructive) { asksToRemove = true }
                        .confirmationDialog("Remove your mail account from this device?", isPresented: $asksToRemove, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) {
                                identity.remove()
                                fill()
                                outcome = nil
                            }
                        } message: {
                            Text("The password stays valid until you also remove it at account.apple.com.")
                        }
                }
            }
        }
        .listSectionSpacing(.compact)
        .quietFormBackground()
        .tint(QuietTheme.accent)
        .navigationTitle("Mail")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            identity.refresh()
            fill()
        }
        // Opened while the device was locked, or set up in another window.
        .onChange(of: identity.senders) { if !hasPassword { fill() } }
        .task {
            places = await appState.quietMailPlaces(profile: appState.activeProfile)
        }
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, @ViewBuilder _ field: () -> some View) -> some View {
        LabeledContent {
            field().multilineTextAlignment(.trailing)
        } label: {
            QuietSettingLabel(title: title, symbol: symbol)
        }
    }

    private func email(_ sample: String, _ value: Binding<String>) -> some View {
        TextField("Address", text: value, prompt: Text(verbatim: sample))
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private func fill() {
        let account = identity.keychain.load()
        name = account?.name ?? ""
        address = account?.address.address ?? ""
        signIn = account?.signIn ?? ""
        others = (account?.others ?? []).map(\.address).joined(separator: ", ")
        hasPassword = account != nil
        password = ""
    }

    /// Signs in to both servers. What works is kept; what doesn't is kept
    /// only when it couldn't be tried.
    private func check() {
        guard let account = typed else { return }
        isChecking = true
        outcome = nil
        Task {
            defer { isChecking = false }
            do {
                try await QuietMailCheck.run(account)
                outcome = keep(account) ? .works : .failed(String(localized: "This device's Keychain didn't take it."))
            } catch {
                let failure = error as? QuietMailFailure ?? .dropped
                outcome = .failed(failure.checkWords)
            }
        }
    }

    private func keep(_ account: QuietMailAccount) -> Bool {
        guard identity.save(account) else { return false }
        fill()
        return true
    }

    /// Turned off only by who it asks for.
    private func setAsks(_ on: Bool) {
        guard !on else { return asks = true }
        Task { if await BiometricAuth.authenticate(reason: String(localized: "Stop asking before Send")) { asks = false } }
    }
}

enum QuietMailCheck {
    static func run(_ account: QuietMailAccount) async throws {
        #if DEBUG
        if QuietSampleMail.isOn { return try await Task.sleep(for: .seconds(1)) }
        #endif
        let smtp = try await QuietMailSMTP(account.smtp, login: .init(username: account.username, password: account.password))
        await smtp.quit()
        let imap = try await QuietMailIMAP(account.imap, usernames: account.mailboxNames, password: account.password)
        await imap.close()
    }
}

/// The mail plugin has to be in two places. Hermes loads a bot's plugins from
/// its own profile, and the dashboard's, with the routes the app reads drafts
/// from, from the main folder as the dashboard starts.
struct QuietMailPlaces: Equatable {
    /// With the bot, which writes the drafts.
    var agent: QuietHostPlugin.State
    /// With the dashboard; nil when it couldn't be asked.
    var dashboard: Bool?
    var profile = "default"

    /// Whose folder and settings are Hermes' main ones.
    private var isMain: Bool { ["", "default"].contains(profile.lowercased()) }
    var isWhole: Bool { agent == .on && dashboard != false }
    /// In place for the bot, and the dashboard only has to start again.
    var onlyNeedsRestart: Bool { agent == .on && isMain }

    /// What puts it where it's missing, on the host. The dashboard's restart
    /// has no one command: it may be a service.
    func commands(_ plugin: QuietHostPlugin = .mail) -> [String] {
        func put(in home: String, _ flag: String) -> [String] {
            let enable = "hermes \(flag)plugins enable \(plugin.name)"
            guard !plugin.isOffered else {
                return ["hermes \(flag)plugins install \(plugin.source) \(plugin.commit.map { "--ref \($0) " } ?? "")--enable"]
            }
            return ["mkdir -p \(home)/plugins", "cp -R \(plugin.name) \(home)/plugins/", enable]
        }
        let flag = isMain ? "" : "-p \(profile) "
        var all: [String] = []
        // Asked for by name: another profile may be the one in use there.
        if !isMain, dashboard == false || dashboard == nil && agent == .missing { all += put(in: "~/.hermes", "-p default ") }
        switch agent {
        case .on: break
        case .off: all.append("hermes \(flag)plugins enable \(plugin.name)")
        case .missing: all += put(in: isMain ? "~/.hermes" : "~/.hermes/profiles/\(profile)", flag)
        }
        return agent == .on ? all : all + ["hermes \(flag)gateway restart"]
    }
}

/// What the bot needs to write an email: the plugin on the host.
struct QuietMailPluginSection: View {
    let places: QuietMailPlaces?
    /// Nil while there is no Hermes to ask.
    let manage: QuietHostPlugin.Manage?
    let installed: () -> Void

    @State private var isInstalling = false
    @State private var failure: String?

    var body: some View {
        if let places, !places.isWhole {
            let canInstall = places.agent == .off || places.agent == .missing && QuietHostPlugin.mail.isOffered
            Section {
                if canInstall {
                    Button { install() } label: {
                        HStack {
                            places.agent == .off ? Text("Turn on the mail plugin") : Text("Add the mail plugin to your Hermes")
                            Spacer()
                            if isInstalling { ProgressView() }
                        }
                    }
                    .disabled(isInstalling || manage == nil)
                } else {
                    QuietSettingLabel(
                        title: places.agent == .on ? "The dashboard needs the mail plugin" : places.dashboard == true ? "Your bot needs the mail plugin"
                            : "Your Hermes needs the mail plugin",
                        symbol: "puzzlepiece.extension"
                    )
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let failure { Text(verbatim: failure).foregroundStyle(QuietTheme.negative) }
                    explanation(places, canInstall: canInstall)
                    let commands = places.onlyNeedsRestart ? [] : places.commands()
                    if !commands.isEmpty {
                        Text(verbatim: commands.joined(separator: "\n"))
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                        Text("Then restart the dashboard. It takes new plugins in only as it starts.")
                    }
                }
            }
        }
    }

    private func explanation(_ places: QuietMailPlaces, canInstall: Bool) -> Text {
        if places.onlyNeedsRestart {
            return Text("Your bot can write drafts, but this app can't read them yet. Restart your Hermes' dashboard: it takes new plugins in only as it starts.")
        }
        if places.agent == .on, QuietHostPlugin.mail.isOffered {
            return Text("Your bot can write drafts, but this app can't read them yet: the dashboard looks for plugins in Hermes' main folder, not in this bot's. Run this where your Hermes is:")
        }
        if places.agent == .on {
            return Text("Your bot can write drafts, but this app can't read them yet: the dashboard looks for plugins in Hermes' main folder, not in this bot's. Copy the folder host/\(QuietHostPlugin.mail.name) of this app's source to where your Hermes is, and run this beside it:")
        }
        if canInstall {
            guard places.agent == .missing else {
                return Text("With it your bot can write drafts, and not send them. Hermes and its dashboard need a restart after. You can also run this where your Hermes is:")
            }
            return Text("This installs \(QuietHostPlugin.mail.name) from github.com/\(QuietHostPlugin.mail.source), the version this app was made with, and it runs with all of your Hermes' rights. With it your bot can write drafts, and not send them. Hermes and its dashboard need a restart after. You can also run this where your Hermes is:")
        }
        return Text("With it your bot can write drafts, and not send them. Copy the folder host/\(QuietHostPlugin.mail.name) of this app's source to where your Hermes is, and run this beside it:")
    }

    private func install() {
        guard let manage else { return }
        isInstalling = true
        failure = nil
        Task {
            do {
                try await QuietHostPlugin.mail.install(manage)
                installed()
            } catch {
                failure = (error as? QuietHostPlugin.Refused)?.errorDescription ?? String(localized: "Hermes didn't make the change.")
            }
            isInstalling = false
        }
    }
}

/// The same page over a chat, from a card that can't send yet.
struct QuietMailSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            QuietMailSettings()
                .quietSheetToolbar { ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { dismiss() } } }
        }
    }
}
