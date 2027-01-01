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
    @State private var plugin: QuietHostPlugin.State?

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
            QuietMailPluginSection(state: plugin, manage: manage) { plugin = .on }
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
            guard let manage else { return }
            plugin = try? await QuietHostPlugin.mail.state(manage)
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

/// What the bot needs to write an email: the plugin on the host.
struct QuietMailPluginSection: View {
    let state: QuietHostPlugin.State?
    /// Nil while there is no Hermes to ask.
    let manage: QuietHostPlugin.Manage?
    let installed: () -> Void

    @State private var isInstalling = false
    @State private var failure: String?

    var body: some View {
        if let state, state != .on {
            Section {
                if state == .missing, !QuietHostPlugin.mail.isPublished {
                    QuietSettingLabel(title: "Your Hermes needs the mail plugin", symbol: "puzzlepiece.extension")
                } else {
                    Button { install() } label: {
                        HStack {
                            state == .off ? Text("Turn on the mail plugin") : Text("Add the mail plugin to your Hermes")
                            Spacer()
                            if isInstalling { ProgressView() }
                        }
                    }
                    .disabled(isInstalling || manage == nil)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let failure { Text(verbatim: failure).foregroundStyle(QuietTheme.negative) }
                    if state == .missing, !QuietHostPlugin.mail.isPublished {
                        Text("With it your bot can write drafts, and not send them. Copy the folder host/\(QuietHostPlugin.mail.name) of this app's source to where your Hermes is, run this beside it, and then restart the dashboard:")
                    } else {
                        Text("With it your bot can write drafts, and not send them. Hermes and its dashboard need a restart after. You can also run this where your Hermes is:")
                    }
                    Text(verbatim: Self.commands(state).joined(separator: "\n"))
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    /// What does the same on the host.
    static func commands(_ state: QuietHostPlugin.State, _ plugin: QuietHostPlugin = .mail) -> [String] {
        let enable = "hermes plugins enable \(plugin.name)", restart = "hermes gateway restart"
        switch state {
        case .on: return []
        case .off: return [enable, restart]
        case .missing:
            return plugin.isPublished
                ? ["hermes plugins install \(plugin.source) --enable", restart]
                : ["cp -R \(plugin.name) ~/.hermes/plugins/", enable, restart]
        }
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
