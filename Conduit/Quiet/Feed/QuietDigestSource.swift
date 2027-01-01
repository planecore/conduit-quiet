import Foundation

/// Where the agent's lists come from. The host may grow routes of its own
/// for them (docs/quiet/HOST_CONTRACT.md); until then they are jobs.
@MainActor
protocol QuietDigestSource: AnyObject {
    /// The brief behind `kind`'s list; nil when it was never started.
    func brief(_ kind: QuietDigestKind) async throws -> QuietDigestBrief?
    /// What is kept on the phone, shown until `runs` answers.
    func keptRuns(_ kind: QuietDigestKind) -> [QuietDigestRun]
    /// Newest first. Runs with no answer yet are left out.
    func runs(_ kind: QuietDigestKind) async throws -> [QuietDigestRun]
    /// Keeps the brief, starting the list when there was none.
    func save(_ brief: QuietDigestBrief, _ kind: QuietDigestKind) async throws
    /// Writes a new list now.
    func generate(_ kind: QuietDigestKind) async throws
}

/// The lists as Hermes scheduled jobs, each one job for all the agents. It
/// lives with Hermes' own first agent: on a host with several, only that one
/// may read the others' chats.
@MainActor
final class QuietJobDigestSource: QuietDigestSource {
    private unowned let appState: AppState
    /// How far back a list goes.
    private nonisolated static let runLimit = 7
    /// Jobs whose prompt was brought up to date since the app opened.
    private static var refreshed: Set<String> = []

    typealias Request = @MainActor (_ path: String, _ method: String, _ body: [String: Any]?) async throws -> [String: Any]
    /// Stands in for Hermes in tests.
    private let hermes: Request?
    private let defaults: UserDefaults

    init(appState: AppState, defaults: UserDefaults = .standard, hermes: Request? = nil) {
        self.appState = appState
        self.defaults = defaults
        self.hermes = hermes
    }

    private struct Place {
        let profile: String
        let job: CronJob?
    }

    /// The dashboard one piece of work is for. It asks Hermes several things
    /// in turn, and each took whatever dashboard was open by then: after a
    /// switch in between, the rest went to the other one, which could be
    /// given this one's list.
    @TaskLocal private static var work: Work?

    private struct Work: Sendable { let dashboard: UUID? }

    private func onThisDashboard<Result: Sendable>(_ work: @MainActor () async throws -> Result) async throws -> Result {
        try await Self.$work.withValue(Self.work ?? Work(dashboard: appState.activeDashboardID)) { try await work() }
    }

    private func bridge() throws -> DashboardTicketBridge {
        guard appState.isConnected, let bridge = appState.dashboardTicketBridge else {
            throw DashboardTicketBridgeError.notReady
        }
        return bridge
    }

    private func send(_ path: String, _ profile: String, method: String = "GET", body: [String: Any]? = nil,
                      timeout: Int = 20_000) async throws -> [String: Any] {
        if let work = Self.work, work.dashboard != appState.activeDashboardID { throw DashboardTicketBridgeError.notReady }
        let path = DashboardPath.withExplicitProfile("/api/cron/jobs" + path, profile: profile)
        if let hermes { return try await hermes(path, method, body) }
        return try await bridge().requestJSON(path: path, method: method, body: body, timeoutMilliseconds: timeout)
    }

    private static func path(_ job: CronJob) -> String {
        "/" + (job.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? job.id)
    }

    // MARK: Where the job lives

    private func homeKey(_ kind: QuietDigestKind) -> String {
        "quiet.digests.home.\(kind.rawValue).\(appState.activeDashboardID?.uuidString ?? "none")"
    }

    private func jobs(_ kind: QuietDigestKind, in profile: String) async throws -> CronJob? {
        let answer = try await send("", profile)
        return (answer["_array"] as? [Any] ?? answer["jobs"] as? [Any] ?? []).lazy.compactMap { value in
            (try? JSONSerialization.data(withJSONObject: value)).flatMap { try? JSONDecoder().decode(CronJob.self, from: $0) }
        }
        .first { QuietDigestKind.of($0) == kind }
    }

    /// One search at a time for each list: two could each make a job.
    private static var searches: [String: Task<Place, Error>] = [:]

    private func place(_ kind: QuietDigestKind) async throws -> Place {
        let key = homeKey(kind)
        if let running = Self.searches[key] { return try await running.value }
        let search = Task { try await onThisDashboard { try await find(kind) } }
        Self.searches[key] = search
        defer { Self.searches[key] = nil }
        return try await search.value
    }

    private func find(_ kind: QuietDigestKind) async throws -> Place {
        // Who the list is for goes into its prompt.
        await appState.quietWaitForAgents()
        let key = homeKey(kind)
        if let home = defaults.string(forKey: key), let job = try? await jobs(kind, in: home) {
            Self.keep(job.id, as: kind, dashboard: appState.activeDashboardID, in: defaults)
            return Place(profile: home, job: job)
        }
        let first = appState.quietFirstAgent
        var found: [Place] = [], refusal: Error?
        for profile in Self.searchOrder(appState.quietTeam.map(\.id), first: first) {
            do {
                if let job = try await jobs(kind, in: profile) { found.append(Place(profile: profile, job: job)) }
            } catch {
                refusal = error
            }
        }
        // One that couldn't be read may have it: a second is never made.
        if found.isEmpty, let refusal { throw refusal }
        let running = found.filter { $0.job?.enabled == true }
        let home: Place
        switch running.count {
        // All paused, by the person: they stay so.
        case 0: home = found.first ?? Place(profile: first, job: nil)
        case 1 where running[0].profile == first: home = running[0]
        default: home = try await gather(kind, running, in: first, over: found.first { $0.profile == first }?.job)
        }
        guard key == homeKey(kind) else { throw DashboardTicketBridgeError.notReady }
        // With one unread, the others are looked through again next time.
        if home.job != nil, refusal == nil { defaults.set(home.profile, forKey: key) }
        if let job = home.job { Self.keep(job.id, as: kind, dashboard: appState.activeDashboardID, in: defaults) }
        return home
    }

    // MARK: Which jobs are the lists'

    private nonisolated static func idsKey(_ dashboard: UUID?) -> String { "quiet.digests.jobs.\(dashboard?.uuidString ?? "none")" }

    /// The job's id, kept on the device: a run is known as the Feed's or the
    /// ideas' by it before Hermes' list of jobs is read, and whichever bot
    /// is in use. That list is one bot's, loaded seconds after a launch.
    nonisolated static func keep(_ jobID: String, as kind: QuietDigestKind, dashboard: UUID?, in defaults: UserDefaults) {
        var kept = defaults.dictionary(forKey: idsKey(dashboard)) as? [String: String] ?? [:]
        guard kept[jobID] != kind.rawValue else { return }
        kept[jobID] = kind.rawValue
        defaults.set(kept, forKey: idsKey(dashboard))
    }

    /// The job is no longer a list's: renamed, or given other work.
    nonisolated static func forget(jobID: String, dashboard: UUID?, in defaults: UserDefaults = .standard) {
        guard var kept = defaults.dictionary(forKey: idsKey(dashboard)) as? [String: String], kept[jobID] != nil else { return }
        kept[jobID] = nil
        defaults.set(kept, forKey: idsKey(dashboard))
    }

    nonisolated static func keptKind(jobID: String, dashboard: UUID?, in defaults: UserDefaults = .standard) -> QuietDigestKind? {
        (defaults.dictionary(forKey: idsKey(dashboard)) as? [String: String])?[jobID].flatMap(QuietDigestKind.init(rawValue:))
    }

    /// From when each agent had a list of its own: one job with all they
    /// held, and what they wrote. The others are paused, so nothing is lost.
    private func gather(_ kind: QuietDigestKind, _ running: [Place], in first: String, over job: CronJob?) async throws -> Place {
        let brief = QuietDigestBrief.merged(running.map { QuietDigestBrief(prompt: $0.job?.prompt ?? "") })
        // What its person wrote into the first one's job goes along.
        let base = running[0].job?.prompt ?? ""
        var written: [QuietDigestRun] = []
        for place in running { written += (try? await read(kind, place, kept: [])) ?? [] }
        if let job {
            try await write(brief, kind, over: job, in: first, from: base)
            if !job.enabled { try await act("resume", on: job, in: first) }
        } else {
            try await make(brief, kind, in: first, from: base)
        }
        guard let made = try await jobs(kind, in: first) else { throw DashboardTicketBridgeError.notReady }
        for extra in running where extra.profile != first {
            if let job = extra.job { try await act("pause", on: job, in: extra.profile) }
        }
        let store = store(kind)
        store.keep(Self.newest(store.runs(kind) + written), kind)
        return Place(profile: first, job: made)
    }

    private func act(_ action: String, on job: CronJob, in profile: String) async throws {
        _ = try await send(Self.path(job) + "/" + action, profile, method: "POST", body: ["profile": profile])
    }

    nonisolated static func searchOrder(_ profiles: [String], first: String) -> [String] {
        [first] + profiles.filter { $0 != first }
    }

    // MARK: The brief

    func brief(_ kind: QuietDigestKind) async throws -> QuietDigestBrief? {
        let place = try await place(kind)
        guard let job = place.job else { return nil }
        let brief = QuietDigestBrief(prompt: job.prompt ?? "")
        await silence(job, in: place.profile)
        await keepLocal(job, in: place.profile)
        // Written by an older version, or for other agents. Not before Hermes
        // has said who they are, and never over words that are the person's.
        if !brief.isOwn, !appState.quietTeam.isEmpty, Self.refreshed.insert(job.id).inserted {
            try? await write(brief, kind, over: job, in: place.profile)
        }
        return brief
    }

    func save(_ brief: QuietDigestBrief, _ kind: QuietDigestKind) async throws {
        // One at a time for each list: two saves that both found no job
        // (a double tap on the first request) each made one.
        let key = homeKey(kind)
        while let running = Self.saves[key] { _ = await running.result }
        let save = Task { try await onThisDashboard { try await saveNow(brief, kind) } }
        Self.saves[key] = save
        defer { Self.saves[key] = nil }
        try await save.value
    }

    private static var saves: [String: Task<Void, Error>] = [:]

    private func saveNow(_ brief: QuietDigestBrief, _ kind: QuietDigestKind) async throws {
        let place = try await place(kind)
        if let job = place.job { return try await write(brief, kind, over: job, in: place.profile) }
        try await make(brief, kind, in: place.profile)
        defaults.set(place.profile, forKey: homeKey(kind))
    }

    private func make(_ brief: QuietDigestBrief, _ kind: QuietDigestKind, in profile: String, from base: String = "") async throws {
        do {
            _ = try await send("", profile, method: "POST", body: [
                "name": kind.jobName, "prompt": QuietDigestPrompt.updated(base, with: brief, for: kind, team: appState.quietTeam),
                "schedule": kind.schedule, "deliver": "local",
            ])
        } catch {
            // Its answer can be lost on the way with the job made.
            guard DashboardTicketBridgeError.isTransient(error), try await jobs(kind, in: profile) != nil else {
                throw error
            }
        }
        // Before its first run, which would notify.
        if let made = try? await jobs(kind, in: profile) { await silence(made, in: profile) }
    }

    private func write(_ brief: QuietDigestBrief, _ kind: QuietDigestKind, over job: CronJob,
                       in profile: String, from base: String? = nil) async throws {
        let prompt = QuietDigestPrompt.updated(base ?? job.prompt ?? "", with: brief, for: kind, team: appState.quietTeam)
        guard job.prompt != prompt else { return }
        _ = try await send(Self.path(job), profile, method: "PUT", body: ["updates": ["prompt": prompt]])
    }

    func generate(_ kind: QuietDigestKind) async throws {
        let place = try await place(kind)
        guard let job = place.job else { throw DashboardTicketBridgeError.notReady }
        do {
            _ = try await send(Self.path(job) + "/trigger", place.profile, method: "POST",
                               body: ["profile": place.profile], timeout: 60_000)
        } catch where DashboardTicketBridgeError.isTransient(error) {
            // No answer in time says nothing about the run: it shows up, or not.
        }
    }

    /// The list says what is new; its runs don't need to notify too. Asked
    /// once for each job, so turning it back on in Hermes' jobs stays.
    private func silence(_ job: CronJob, in profile: String) async {
        let key = "quiet.digests.silenced"
        let id = "quiet.ideas.home.\(appState.activeDashboardID?.uuidString ?? "none")|\(profile)|\(job.id)"
        var done = defaults.stringArray(forKey: key) ?? []
        guard appState.supportsCronNotifications, !done.contains(id),
              (try? await appState.cronNotificationsClient.setNotify(false, jobID: job.id, profile: profile)) != nil
        else { return }
        // Read again: the other list's job may have been noted meanwhile.
        done = defaults.stringArray(forKey: key) ?? []
        done.append(id)
        defaults.set(done, forKey: key)
        if profile == appState.activeProfile { await appState.refreshCronNotifications() }
    }

    /// The list is read from the job's runs. Set to deliver to a bot's chat,
    /// by Hermes' own job editor or the bot's cron tool, each run also put
    /// its JSON into that chat. Taken out once for each job, so a delivery
    /// the person sets after that stays.
    private func keepLocal(_ job: CronJob, in profile: String) async {
        let key = "quiet.digests.local"
        let id = "\(appState.activeDashboardID?.uuidString ?? "none")|\(profile)|\(job.id)"
        var done = defaults.stringArray(forKey: key) ?? []
        guard !done.contains(id), let deliver = Self.deliverOutOfChat(job.deliver) else { return }
        guard (try? await send(Self.path(job), profile, method: "PUT", body: ["updates": ["deliver": deliver]])) != nil else { return }
        done = defaults.stringArray(forKey: key) ?? []
        done.append(id)
        defaults.set(done, forKey: key)
    }

    /// `deliver` without what puts a run into a bot's chat (`bot-chat`,
    /// `bot-chat:<bot>`), or nil for one that has none and is left as it is.
    /// Hermes reads the value as a list (cron/scheduler_delivery.py): beside
    /// `local` or Telegram, `bot-chat` still writes into the chat, and what
    /// the person added besides is theirs.
    nonisolated static func deliverOutOfChat(_ deliver: String?) -> String? {
        let targets = (deliver ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let kept = targets.filter { target in
            let name = target.lowercased()
            return name != "bot-chat" && !name.hasPrefix("bot-chat:")
        }
        guard kept.count != targets.count else { return nil }
        return kept.isEmpty ? "local" : kept.joined(separator: ",")
    }

    // MARK: Runs

    private func store(_ kind: QuietDigestKind) -> QuietRunStore { QuietRunStore(scope: appState.quietTeamScope) }

    func keptRuns(_ kind: QuietDigestKind) -> [QuietDigestRun] { store(kind).runs(kind) }

    func runs(_ kind: QuietDigestKind) async throws -> [QuietDigestRun] {
        let place = try await place(kind)
        guard place.job != nil else { return [] }
        let store = store(kind), kept = store.runs(kind)
        // What is kept stays until newer ones take its place: it may be from
        // a job that was gathered into this one.
        let runs = Self.newest(try await read(kind, place, kept: kept) + kept)
        store.keep(runs, kind)
        return runs
    }

    nonisolated static func newest(_ runs: [QuietDigestRun]) -> [QuietDigestRun] {
        var seen = Set<String>()
        return Array(runs.filter { seen.insert($0.id).inserted }.sorted { $0.date > $1.date }.prefix(runLimit))
    }

    private func read(_ kind: QuietDigestKind, _ place: Place, kept: [QuietDigestRun]) async throws -> [QuietDigestRun] {
        guard let job = place.job else { return [] }
        let listed = QuietRunRow.rows(in: try await send(Self.path(job) + "/runs?limit=\(Self.runLimit)", place.profile))
        let known = Dictionary(kept.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var runs: [QuietDigestRun] = [], refusal: Error?
        for row in listed {
            // A finished run never changes, so its chat is read once.
            if let known = known[row.id] {
                runs.append(known)
                continue
            }
            let transcript: PersistedSessionTranscript
            switch await appState.persistedTranscriptOutcome(sessionId: row.id, profile: place.profile, using: appState.dashboardTicketBridge) {
            case .hydrated(let read): transcript = read
            case .failed(let error):
                refusal = error
                continue
            default: continue
            }
            guard let answer = transcript.messages.last(where: \.isAssistantReply)?.content,
                  let items = QuietDigestReader.items(in: answer, run: row.id, date: row.date) else { continue }
            runs.append(QuietDigestRun(id: row.id, date: row.date, items: items))
        }
        // Nothing to read and nothing read aren't the same.
        if runs.isEmpty, kept.isEmpty, let refusal { throw refusal }
        return runs
    }
}

/// A run in Hermes' list, as far as Quiet reads it.
struct QuietRunRow: Equatable {
    let id: String
    let date: Date

    static func rows(in answer: [String: Any]) -> [QuietRunRow] {
        let values = answer["runs"] as? [Any] ?? answer["items"] as? [Any] ?? answer["_array"] as? [Any]
            ?? answer["data"] as? [Any] ?? []
        return values.compactMap { value in
            guard let outer = value as? [String: Any] else { return nil }
            let row = outer["session"] as? [String: Any] ?? outer
            guard let id = row["id"] as? String ?? row["session_id"] as? String, !id.isEmpty,
                  // A script's run has no chat to read.
                  row["source"] as? String != "cron_output",
                  let started = AppState.integerValue(row["started_at"] ?? row["startedAt"]) else { return nil }
            return QuietRunRow(id: id, date: Date(timeIntervalSince1970: TimeInterval(started)))
        }
    }
}

/// The runs already read, on the phone, so a list opens at once and offline.
struct QuietRunStore {
    let scope: String

    private static let directory = URL.cachesDirectory.appending(path: "Quiet", directoryHint: .isDirectory)

    private func file(_ kind: QuietDigestKind) -> URL {
        let name = Data("\(kind.rawValue)|\(scope)".utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return Self.directory.appending(path: name + ".json")
    }

    func runs(_ kind: QuietDigestKind) -> [QuietDigestRun] {
        guard let data = try? Data(contentsOf: file(kind)) else { return [] }
        return (try? JSONDecoder().decode([QuietDigestRun].self, from: data)) ?? []
    }

    func keep(_ runs: [QuietDigestRun], _ kind: QuietDigestKind) {
        guard let data = try? JSONEncoder().encode(runs) else { return }
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try? data.write(to: file(kind), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
