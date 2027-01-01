import SwiftUI

/// The MCP servers of all the agents, and who uses each.
struct QuietServersPage: View {
    @EnvironmentObject private var appState: AppState
    @State private var model = QuietServersModel()
    @State private var opened: String?
    @State private var adds = false

    private struct Place: Equatable {
        let agents: [QuietTeammate]
        let isConnected: Bool
        let dashboard: ObjectIdentifier?
    }

    private var place: Place {
        Place(agents: team, isConnected: appState.isConnected,
              dashboard: appState.dashboardTicketBridge.map { ObjectIdentifier($0) })
    }

    /// The agent in use at least, on a Hermes that lists none.
    private var team: [QuietTeammate] {
        let team = appState.quietTeam
        return team.isEmpty ? [QuietTeammate(id: appState.activeProfile, name: appState.quietAgentName, role: "")] : team
    }

    var body: some View {
        Form {
            let names = model.names
            if !names.isEmpty {
                Section {
                    ForEach(names, id: \.self) { name in
                        Button { opened = name } label: { row(name) }.buttonStyle(.plain)
                    }
                } footer: {
                    Text("Changes reach new chats.")
                }
            }
            ForEach(model.unread) { failure in
                Label {
                    Text("Couldn't read \(failure.agent)'s MCP servers. \(failure.reason)")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.footnote)
                .foregroundStyle(QuietTheme.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(QuietTheme.background)
        .overlay {
            if model.names.isEmpty, model.unread.isEmpty {
                if model.isLoaded {
                    ContentUnavailableView {
                        Label("No MCP servers yet", systemImage: "puzzlepiece.extension")
                    } description: {
                        Text("Add one to give your bots new tools.")
                    } actions: {
                        Button("Add an MCP server") { adds = true }
                    }
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("MCP servers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add an MCP server", systemImage: "plus") { adds = true }.disabled(!model.isLoaded).tint(nil)
            }
        }
        .navigationDestination(item: $opened) { QuietServerPage(name: $0, model: model) }
        .sheet(isPresented: $adds) {
            QuietAddServerSheet(model: model) { opened = $0 }.tint(QuietTheme.accent)
        }
        .refreshable { await model.load() }
        .task(id: place) { await model.follow(appState.quietServersLink, agents: team) }
    }

    private func row(_ name: String) -> some View {
        let users = model.users(of: name)
        return LabeledContent {
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                .foregroundStyle(QuietTheme.textSecondary)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).foregroundStyle(QuietTheme.textPrimary)
                Text(verbatim: QuietServerWords.who(users.map(\.name), of: model.agents.count))
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                if users.contains(where: { model.status(name, $0.id) == .needsSignIn }) {
                    Text("Needs a sign-in").font(.footnote).foregroundStyle(QuietTheme.accent)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

enum QuietServerWords {
    static func who(_ names: [String], of total: Int) -> String {
        if names.isEmpty { return String(localized: "Off") }
        if names.count == total { return total == 1 ? String(localized: "On") : String(localized: "All bots") }
        return names.formatted(.list(type: .and))
    }

    static func status(_ status: QuietServersModel.Status) -> String? {
        switch status {
        case .absent, .off: nil
        case .checking: String(localized: "Checking")
        case .needsSignIn: String(localized: "Needs a sign-in")
        case .on(nil): String(localized: "On")
        case .on(let tools?): String(localized: "\(tools) tools")
        case .failed(let reason): reason.isEmpty ? String(localized: "Didn't connect") : reason
        }
    }

    static func failures(_ failures: [QuietServersModel.Failure]) -> String {
        failures.map { "\($0.agent): \($0.reason)" }.joined(separator: "\n")
    }
}

/// One server: a switch for all the agents and one for each.
private struct QuietServerPage: View {
    let name: String
    let model: QuietServersModel

    private struct KeysAsk: Identifiable {
        let id = UUID()
        let names: [String]
        let agents: [String]
    }

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var keys: KeysAsk?
    @State private var failure: String?
    @State private var editing: QuietTeammate?
    @State private var confirmsRemove = false
    @State private var browser: BotMcpBrowserPage?
    @State private var signIn: Task<Void, Never>?

    private var changeable: [QuietTeammate] { model.agents.filter { model.canChange(name, $0.id) } }

    var body: some View {
        Form {
            Section {
                if changeable.count > 1 {
                    Toggle("All bots", isOn: Binding(
                        get: { changeable.allSatisfy { model.status(name, $0.id).isOn } },
                        set: { set($0, changeable.map(\.id)) }
                    ))
                    .disabled(changeable.contains { model.isChanging(name, $0.id) })
                }
                ForEach(model.agents) { agent in
                    agentRow(agent)
                    if model.status(name, agent.id) == .needsSignIn {
                        Button("Sign in for \(agent.name)") { startSignIn(agent) }.disabled(signIn != nil)
                    }
                }
            } footer: {
                Text("Changes reach new chats.")
            }
            if let server = model.agents.lazy.compactMap({ model.server(name, $0.id) }).first {
                Section("Connection") {
                    if let address = server.url ?? server.command.map({ ([$0] + server.args).joined(separator: " ") }) {
                        Text(verbatim: address)
                            .font(.footnote.monospaced())
                            .foregroundStyle(QuietTheme.textSecondary)
                            .textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    let owners = changeable.filter { model.server(name, $0.id) != nil }
                    if owners.count == 1 {
                        Button("Edit") { editing = owners[0] }
                    } else if !owners.isEmpty {
                        Menu("Edit") { ForEach(owners) { agent in Button(agent.name) { editing = agent } } }
                    }
                }
                if server.isFromPlugin {
                    Text("Comes with a plugin, and goes on and off with it.")
                        .font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                } else {
                    Button(model.agents.count > 1 ? "Remove from all bots" : "Remove", role: .destructive) {
                        confirmsRemove = true
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(QuietTheme.background)
        .navigationTitle(Text(verbatim: name))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.test(name) }
        .sheet(item: $keys) { ask in
            QuietServerKeysSheet(names: ask.names) { values in set(true, ask.agents, keys: values) }
                .tint(QuietTheme.accent)
        }
        .sheet(item: $editing) { agent in
            if let store = model.store(agent.id) {
                ConnectorEditSheet(name: name, auth: model.server(name, agent.id)?.auth, profileName: agent.name,
                                   store: store) { saved in if saved != name { dismiss() } }
            }
        }
        .fullScreenCover(item: $browser, onDismiss: stopSignIn) { page in
            BotMcpBrowserView(url: page.url, onDone: stopSignIn).ignoresSafeArea()
        }
        .confirmationDialog("Remove \(name)?", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    let failures = await model.remove(name)
                    if failures.isEmpty { dismiss() } else { failure = QuietServerWords.failures(failures) }
                }
            }
        } message: {
            Text("Your bots lose its tools. Its keys stay on your Hermes.")
        }
        .alert("Didn't work for everyone", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {} message: {
            Text(verbatim: failure ?? "")
        }
    }

    private func agentRow(_ agent: QuietTeammate) -> some View {
        let status = model.status(name, agent.id)
        return Toggle(isOn: Binding(get: { status.isOn }, set: { set($0, [agent.id]) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: agent.name).foregroundStyle(QuietTheme.textPrimary)
                if let words = QuietServerWords.status(status) {
                    Text(verbatim: words).font(.footnote).foregroundStyle(QuietTheme.textSecondary).lineLimit(3)
                }
            }
        }
        .disabled(!model.canChange(name, agent.id) || model.isChanging(name, agent.id))
    }

    private func set(_ on: Bool, _ agents: [String], keys values: [String: String]? = nil) {
        Haptics.selection()
        Task {
            do {
                let failures = try await model.set(name, on: on, for: agents, keys: values)
                if !failures.isEmpty { failure = QuietServerWords.failures(failures) }
            } catch let ask as QuietServersModel.NeedsKeys {
                keys = KeysAsk(names: ask.names, agents: agents)
            } catch {
                failure = UserFacingError.message(for: error)
            }
        }
    }

    private func startSignIn(_ agent: QuietTeammate) {
        signIn = Task {
            let outcome = await appState.signInBotMcpServer(profile: agent.id, name: name) { url in
                browser = BotMcpBrowserPage(url: url)
            }
            guard !Task.isCancelled else { return }
            signIn = nil
            browser = nil
            switch outcome {
            case .signedIn: await model.signedIn(name, agent.id)
            case .cancelled: break
            case .failed(let reason): failure = "\(agent.name): \(reason)"
            }
        }
    }

    private func stopSignIn() {
        signIn?.cancel()
        signIn = nil
        browser = nil
    }
}

/// Keys a server reads by name. Each agent keeps its own, so one that gets
/// the server from another needs them again.
private struct QuietServerKeysSheet: View {
    let names: [String]
    let save: ([String: String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(names, id: \.self) { name in
                        SecureField(name, text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } footer: {
                    Text("Each bot keeps its own keys on your Hermes. Leave one empty if it is already there.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(QuietTheme.background)
            .navigationTitle("Keys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        save(values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large]).quietGrabber()
    }
}

/// A new server: who gets it, then one of Hermes' own or an address.
private struct QuietAddServerSheet: View {
    let model: QuietServersModel
    let added: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var types = false
    @State private var installing: ConnectorCatalogEntry?
    @State private var busy: String?
    @State private var failure: String?
    /// Added for some, so the page still opens once the failure was read.
    @State private var opensAfter: String?
    @State private var search = ""

    private var agents: [String] { model.agents.map(\.id).filter(chosen.contains) }
    private var chosenNames: String {
        model.agents.filter { chosen.contains($0.id) }.map(\.name).formatted(.list(type: .and))
    }
    private var offered: [ConnectorCatalogEntry] {
        search.isEmpty ? model.catalog : model.catalog.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.description.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.agents.count > 1 {
                    Section("For") {
                        Toggle("All bots", isOn: Binding(
                            get: { chosen.count == model.agents.count },
                            set: { chosen = $0 ? Set(model.agents.map(\.id)) : [] }
                        ))
                        ForEach(model.agents) { agent in
                            Toggle(agent.name, isOn: Binding(
                                get: { chosen.contains(agent.id) },
                                set: { if $0 { chosen.insert(agent.id) } else { chosen.remove(agent.id) } }
                            ))
                        }
                    }
                }
                Section {
                    Button("Type an address or a command", systemImage: "link") { types = true }
                }
                .disabled(chosen.isEmpty)
                if !offered.isEmpty {
                    Section("From Hermes") {
                        ForEach(offered) { entry in catalogRow(entry) }
                    }
                    .disabled(chosen.isEmpty || busy != nil)
                }
            }
            .scrollContentBackground(.hidden)
            .background(QuietTheme.background)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic))
            .navigationTitle("Add an MCP server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .interactiveDismissDisabled(busy != nil)
        .onAppear { chosen = Set(model.agents.map(\.id)) }
        .sheet(isPresented: $types, onDismiss: finish) {
            ConnectorAddSheet(profileName: chosenNames) { name, entry, token in
                let failures = try await model.add(name, entry: entry, token: token, for: agents)
                if !failures.isEmpty { failure = QuietServerWords.failures(failures) }
            } onAdded: { opensAfter = $0 }
        }
        .sheet(item: $installing) { entry in
            ConnectorInstallSheet(entry: entry) { keys in install(entry, keys) }
        }
        .alert("Didn't work for everyone", isPresented: Binding(
            get: { failure != nil && !types }, set: { if !$0 { failure = nil; finish() } }
        )) {} message: {
            Text(verbatim: failure ?? "")
        }
    }

    private func catalogRow(_ entry: ConnectorCatalogEntry) -> some View {
        Button { installing = entry } label: {
            LabeledContent {
                if busy == entry.name { ProgressView() } else { Image(systemName: "plus").foregroundStyle(QuietTheme.accent) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.name).foregroundStyle(QuietTheme.textPrimary)
                    if !entry.description.isEmpty {
                        Text(verbatim: entry.description).font(.footnote).foregroundStyle(QuietTheme.textSecondary).lineLimit(2)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func install(_ entry: ConnectorCatalogEntry, _ keys: [String: String]) {
        busy = entry.name
        let agents = agents
        Task {
            let failures = await model.install(entry, keys: keys, for: agents)
            busy = nil
            if failures.count < agents.count { opensAfter = entry.name }
            if failures.isEmpty { finish() } else { failure = QuietServerWords.failures(failures) }
        }
    }

    private func finish() {
        guard failure == nil, let name = opensAfter else { return }
        dismiss()
        added(name)
    }
}
