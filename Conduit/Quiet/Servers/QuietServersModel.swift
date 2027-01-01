import Foundation

/// What the servers page needs from the app. Reads and switches go through
/// upstream's own store for each agent, and the rest through its calls.
@MainActor
struct QuietServersLink {
    var store: (_ agent: String) -> CapabilitiesStore
    var add: (_ agent: String, _ name: String, _ entry: [String: Any], _ token: String?) async throws -> Void
    var setKey: (_ agent: String, _ server: String, _ key: String, _ value: String) async throws -> Void
    /// The servers waiting for a sign-in; nil where Hermes doesn't say.
    var waiting: (_ agent: String) async -> Set<String>?
}

/// Every agent's MCP servers as one list. Hermes keeps them for each agent
/// apart, so "all agents" is the same change made for each.
@MainActor
@Observable
final class QuietServersModel {
    /// How one agent stands with one server.
    enum Status: Equatable {
        case absent, off, checking, needsSignIn
        /// Its tools are counted once it was tested.
        case on(tools: Int?)
        case failed(String)

        var isOn: Bool { self != .absent && self != .off }
    }

    struct Failure: Identifiable, Equatable {
        let agent: String
        let reason: String
        var id: String { agent }
    }

    /// Keys an agent needs of its own before it can have the server.
    struct NeedsKeys: Error, Equatable { let names: [String] }

    private(set) var agents: [QuietTeammate] = []
    private(set) var isLoaded = false
    /// Being changed now, as "agent|server".
    private(set) var changing: Set<String> = []
    private var stores: [String: CapabilitiesStore] = [:]
    private var waiting: [String: Set<String>] = [:]
    @ObservationIgnored private var link: QuietServersLink?

    // MARK: Reading

    /// Counts the lists followed: a read that was out for the last one
    /// doesn't mark this one as read, nor write its waits into it.
    @ObservationIgnored private var following = 0

    func follow(_ link: QuietServersLink, agents: [QuietTeammate]) async {
        following += 1
        self.link = link
        self.agents = agents
        stores = Dictionary(agents.map { ($0.id, link.store($0.id)) }, uniquingKeysWith: { first, _ in first })
        waiting = [:]
        isLoaded = false
        await load()
    }

    func load() async {
        let stores = stores, list = following
        await withTaskGroup(of: Void.self) { group in
            for (agent, store) in stores {
                group.addTask { await store.loadConnectors() }
                group.addTask { await self.readWaiting(agent, list: list) }
            }
        }
        if list == following { isLoaded = true }
    }

    private func readWaiting(_ agent: String, list: Int? = nil) async {
        let list = list ?? following
        guard let names = await link?.waiting(agent), list == following else { return }
        waiting[agent] = names
    }

    /// Agents whose list couldn't be read, with why.
    var unread: [Failure] {
        agents.compactMap { agent in stores[agent.id]?.connectorsError.map { Failure(agent: agent.name, reason: $0) } }
    }

    /// Every server any agent has, by name.
    var names: [String] {
        Set(stores.values.flatMap { $0.servers.map(\.name) }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// What Hermes offers to install, less what every agent has.
    var catalog: [ConnectorCatalogEntry] {
        var seen: Set<String> = []
        return agents.flatMap { stores[$0.id]?.connectorCatalog ?? [] }.filter { entry in
            seen.insert(entry.name).inserted && agents.contains { !has(entry.name, $0.id) }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func has(_ name: String, _ agent: String) -> Bool { server(name, agent) != nil }

    func server(_ name: String, _ agent: String) -> ConnectorServer? {
        stores[agent]?.servers.first { $0.name == name }
    }

    func store(_ agent: String) -> CapabilitiesStore? { stores[agent] }

    func isChanging(_ name: String, _ agent: String) -> Bool { changing.contains("\(agent)|\(name)") }

    func status(_ name: String, _ agent: String) -> Status {
        guard let store = stores[agent], let server = server(name, agent) else { return .absent }
        switch ConnectorState.of(server, probe: store.probes[name], probing: store.probing.contains(name)) {
        case .off: return .off
        case .checking: return .checking
        case .unknown: return waiting[agent]?.contains(name) == true ? .needsSignIn : .on(tools: nil)
        case .on(let tools): return .on(tools: tools)
        case .needsSignIn: return .needsSignIn
        case .failed(let reason): return .failed(reason)
        }
    }

    /// The agents using it.
    func users(of name: String) -> [QuietTeammate] { agents.filter { status(name, $0.id).isOn } }

    /// A plugin's server follows its plugin.
    func canChange(_ name: String, _ agent: String) -> Bool { server(name, agent)?.isFromPlugin != true }

    /// Starts it for each agent using it, a few at a time, to see its tools.
    func test(_ name: String) async {
        for agent in users(of: name) {
            guard !Task.isCancelled else { return }
            await stores[agent.id]?.probe(name)
        }
    }

    // MARK: Changing

    /// Turns it on or off for each agent, adding it where it is missing.
    /// The answer says for whom it didn't work.
    func set(_ name: String, on: Bool, for agents: [String], keys: [String: String]? = nil) async throws -> [Failure] {
        if on, keys == nil {
            let missing = agents.filter { !has(name, $0) }
            if !missing.isEmpty {
                let names = try await Self.references(in: entry(name))
                if !names.isEmpty { throw NeedsKeys(names: names) }
            }
        }
        return await each(agents.filter { canChange(name, $0) }, name) { [self] agent in
            guard let store = stores[agent] else { return }
            if let server = server(name, agent) {
                if server.enabled != on { try await store.setServerEnabled(name, enabled: on) }
            } else if on {
                try await copy(name, to: agent, keys: keys ?? [:])
            }
        }
    }

    /// The entry as an agent that has it wrote it, read now: what is kept on
    /// the phone leaves out part of it.
    private func entry(_ name: String) async throws -> [String: Any] {
        var refusal: Error = ConnectorServerEdit.Problem.gone(name)
        for agent in agents where server(name, agent.id)?.isFromPlugin == false {
            do {
                if let entry = try await stores[agent.id]?.serverConfig(name) { return entry }
            } catch {
                refusal = error
            }
        }
        throw refusal
    }

    private func copy(_ name: String, to agent: String, keys: [String: String]) async throws {
        guard let store = stores[agent], let link else { throw CapabilitiesStoreError.notConnected }
        let generation = store.generation
        // Hermes builds some of its own for each agent that has them.
        if let offered = store.connectorCatalog.first(where: { $0.name == name }), offered.needsInstall, !offered.installed {
            return try await install(offered, keys: keys, for: agent)
        }
        var entry = try await entry(name)
        entry["enabled"] = true
        try await link.add(agent, name, entry, nil)
        for (key, value) in keys.sorted(by: { $0.key < $1.key }) where !value.isEmpty {
            try await link.setKey(agent, name, key, value)
        }
        await store.serverAdded(name, entry: entry, generation: generation)
        await readWaiting(agent)
    }

    /// A server typed in, for each agent.
    func add(_ name: String, entry: [String: Any], token: String?, for agents: [String]) async throws -> [Failure] {
        guard let link else { throw CapabilitiesStoreError.notConnected }
        let failures = await each(agents, name) { [self] agent in
            guard let store = stores[agent] else { return }
            let generation = store.generation
            try await link.add(agent, name, entry, token)
            await store.serverAdded(name, entry: entry, generation: generation)
            await readWaiting(agent)
        }
        // Nobody has it, so the form stays, with why.
        if failures.count == agents.count, let first = failures.first {
            throw CapabilitiesStoreError.declined(first.reason)
        }
        return failures
    }

    /// One of Hermes' own, for each agent.
    func install(_ entry: ConnectorCatalogEntry, keys: [String: String], for agents: [String]) async -> [Failure] {
        await each(agents, entry.name) { [self] agent in
            if has(entry.name, agent) {
                if server(entry.name, agent)?.enabled == false { try await stores[agent]?.setServerEnabled(entry.name, enabled: true) }
            } else {
                try await install(entry, keys: keys, for: agent)
            }
        }
    }

    private func install(_ entry: ConnectorCatalogEntry, keys: [String: String], for agent: String) async throws {
        guard let store = stores[agent] else { throw CapabilitiesStoreError.notConnected }
        guard await store.installConnector(entry, env: keys.filter { !$0.value.isEmpty }) else {
            if case .failed(let reason) = store.connectorInstalls[entry.name] {
                store.clearConnectorInstallFailure(entry.name)
                throw CapabilitiesStoreError.declined(reason)
            }
            throw CapabilitiesStoreError.notConnected
        }
        await readWaiting(agent)
    }

    func remove(_ name: String) async -> [Failure] {
        await each(agents.map(\.id).filter { has(name, $0) && canChange(name, $0) }, name) { [self] agent in
            try await stores[agent]?.removeServer(name)
        }
    }

    func signedIn(_ name: String, _ agent: String) async {
        waiting[agent]?.remove(name)
        await stores[agent]?.probe(name)
    }

    /// The same change for each agent at once; one that fails leaves the
    /// others.
    private func each(_ agents: [String], _ name: String,
                      _ change: @escaping @MainActor (String) async throws -> Void) async -> [Failure] {
        await withTaskGroup(of: (String, String)?.self) { group in
            for agent in agents {
                changing.insert("\(agent)|\(name)")
                group.addTask { @MainActor in
                    defer { self.changing.remove("\(agent)|\(name)") }
                    do {
                        try await change(agent)
                        return nil
                    } catch {
                        return (agent, UserFacingError.message(for: error))
                    }
                }
            }
            var reasons: [String: String] = [:]
            for await failure in group { if let failure { reasons[failure.0] = failure.1 } }
            return self.agents.compactMap { agent in reasons[agent.id].map { Failure(agent: agent.name, reason: $0) } }
        }
    }

    /// The keys an entry names instead of holding (`${GITHUB_TOKEN}`): each
    /// agent keeps its own.
    nonisolated static func references(in entry: [String: Any]) -> [String] {
        guard let data = try? JSONSerialization.data(withJSONObject: entry),
              let text = String(data: data, encoding: .utf8) else { return [] }
        let found = text.matches(of: /\$\{([A-Za-z_][A-Za-z0-9_]*)\}/).map { String($0.1) }
        return Set(found).subtracting(["HOME", "PATH", "USER", "HERMES_HOME"]).sorted()
    }
}

extension AppState {
    var quietServersLink: QuietServersLink {
        #if DEBUG
        if let sample = QuietUITestFixture.serversLink { return sample }
        #endif
        return QuietServersLink(
            store: { [unowned self] agent in
                let store = CapabilitiesStore()
                store.configure(
                    requester: dashboardTicketBridge, profile: agent, answers: screenAnswers(profile: agent),
                    dashboardAnswers: screenAnswers(profile: KeptRoute.everyProfile), plugins: pluginManager()
                )
                return store
            },
            add: { [weak self] agent, name, entry, token in
                guard let self else { return }
                _ = try await addCustomMcpServer(profile: agent, name: name, entry: entry, bearerToken: token)
            },
            setKey: { [weak self] agent, server, key, value in
                guard let client = self?.client else { throw CapabilitiesStoreError.notConnected }
                try await client.setBotMcpKey(profile: agent, name: server, envVar: key, value: value)
            },
            waiting: { [weak self] agent in
                guard let setup = await self?.loadBotMcpSetup(profile: agent) else { return nil }
                return Set(setup.servers.values.filter(\.needsSignIn).map(\.name))
            }
        )
    }
}
