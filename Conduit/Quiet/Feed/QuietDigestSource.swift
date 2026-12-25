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

/// The lists as Hermes scheduled jobs. The Feed's belongs to the agent in
/// use. Ideas' is one job for all the agents: it lives with whichever has it,
/// or with Hermes' own first agent.
@MainActor
final class QuietJobDigestSource: QuietDigestSource {
    private unowned let appState: AppState
    /// How far back a list goes.
    private static let runLimit = 7
    /// Jobs whose prompt was brought up to date since the app opened.
    private static var refreshed: Set<String> = []

    init(appState: AppState) { self.appState = appState }

    private struct Place {
        let profile: String
        let job: CronJob?
    }

    private func bridge() throws -> DashboardTicketBridge {
        guard appState.isConnected, let bridge = appState.dashboardTicketBridge else {
            throw DashboardTicketBridgeError.notReady
        }
        return bridge
    }

    private func send(_ path: String, _ profile: String, method: String = "GET", body: [String: Any]? = nil,
                      timeout: Int = 20_000) async throws -> [String: Any] {
        try await bridge().requestJSON(
            path: DashboardPath.withExplicitProfile("/api/cron/jobs" + path, profile: profile),
            method: method, body: body, timeoutMilliseconds: timeout
        )
    }

    private static func path(_ job: CronJob) -> String {
        "/" + (job.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? job.id)
    }

    // MARK: Where the job lives

    private var homeKey: String { "quiet.ideas.home.\(appState.activeDashboardID?.uuidString ?? "none")" }

    private func jobs(_ kind: QuietDigestKind, in profile: String) async throws -> CronJob? {
        let answer = try await send("", profile)
        return (answer["_array"] as? [Any] ?? answer["jobs"] as? [Any] ?? []).lazy.compactMap { value in
            (try? JSONSerialization.data(withJSONObject: value)).flatMap { try? JSONDecoder().decode(CronJob.self, from: $0) }
        }
        .first { QuietDigestKind.of($0) == kind }
    }

    private func place(_ kind: QuietDigestKind) async throws -> Place {
        guard kind.isShared else {
            let profile = appState.activeProfile
            return try await Place(profile: profile, job: jobs(kind, in: profile))
        }
        let defaults = UserDefaults.standard, key = homeKey
        if let home = defaults.string(forKey: key), let job = try? await jobs(kind, in: home) {
            return Place(profile: home, job: job)
        }
        await appState.quietWaitForAgents()
        let profiles = Self.searchOrder(appState.quietTeam.map(\.id), first: appState.quietFirstAgent)
        var found: [Place] = [], refusal: Error?
        for profile in profiles {
            do {
                if let job = try await jobs(kind, in: profile) { found.append(Place(profile: profile, job: job)) }
            } catch {
                refusal = error
            }
        }
        // One that couldn't be read may have it: a second is never made.
        guard let home = found.first else {
            if let refusal { throw refusal }
            return Place(profile: profiles[0], job: nil)
        }
        guard key == homeKey else { throw DashboardTicketBridgeError.notReady }
        defaults.set(home.profile, forKey: key)
        // From when each agent had its own. Paused, so nothing is lost.
        for extra in found.dropFirst() {
            guard let job = extra.job, job.enabled else { continue }
            _ = try? await send(Self.path(job) + "/pause", extra.profile, method: "POST", body: ["profile": extra.profile])
        }
        return home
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
        // Written by an older version, or for other agents.
        if Self.refreshed.insert(job.id).inserted { try? await write(brief, kind, over: job, in: place.profile) }
        return brief
    }

    func save(_ brief: QuietDigestBrief, _ kind: QuietDigestKind) async throws {
        let place = try await place(kind)
        if let job = place.job { return try await write(brief, kind, over: job, in: place.profile) }
        do {
            _ = try await send("", place.profile, method: "POST", body: [
                "name": kind.jobName, "prompt": brief.prompt(for: kind, team: appState.quietTeam),
                "schedule": kind.schedule, "deliver": "local",
            ])
        } catch {
            // Its answer can be lost on the way with the job made.
            guard DashboardTicketBridgeError.isTransient(error), try await jobs(kind, in: place.profile) != nil else {
                throw error
            }
        }
        if kind.isShared { UserDefaults.standard.set(place.profile, forKey: homeKey) }
        // Before its first run, which would notify.
        if let made = try? await jobs(kind, in: place.profile) { await silence(made, in: place.profile) }
    }

    private func write(_ brief: QuietDigestBrief, _ kind: QuietDigestKind, over job: CronJob,
                       in profile: String) async throws {
        let prompt = brief.prompt(for: kind, team: appState.quietTeam)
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
        let key = "quiet.digests.silenced", defaults = UserDefaults.standard
        let id = "\(homeKey)|\(profile)|\(job.id)"
        var done = defaults.stringArray(forKey: key) ?? []
        guard appState.supportsCronNotifications, !done.contains(id),
              (try? await appState.cronNotificationsClient.setNotify(false, jobID: job.id, profile: profile)) != nil
        else { return }
        done.append(id)
        defaults.set(done, forKey: key)
        if profile == appState.activeProfile { await appState.refreshCronNotifications() }
    }

    // MARK: Runs

    private func store(_ kind: QuietDigestKind) -> QuietRunStore {
        QuietRunStore(scope: kind.isShared ? appState.quietTeamScope : appState.quietScope)
    }

    func keptRuns(_ kind: QuietDigestKind) -> [QuietDigestRun] { store(kind).runs(kind) }

    func runs(_ kind: QuietDigestKind) async throws -> [QuietDigestRun] {
        let place = try await place(kind)
        guard let job = place.job else { return [] }
        let bridge = try bridge(), store = store(kind)
        let listed = QuietRunRow.rows(in: try await send(Self.path(job) + "/runs?limit=\(Self.runLimit)", place.profile))
        let kept = Dictionary(store.runs(kind).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var runs: [QuietDigestRun] = []
        for row in listed {
            // A finished run never changes, so its chat is read once.
            if let known = kept[row.id] {
                runs.append(known)
                continue
            }
            guard case .hydrated(let transcript) = await appState.persistedTranscriptOutcome(
                sessionId: row.id, profile: place.profile, using: bridge
            ), let answer = transcript.messages.last(where: \.isAssistantReply)?.content else { continue }
            if let items = QuietDigestReader.items(in: answer, run: row.id, date: row.date) {
                runs.append(QuietDigestRun(id: row.id, date: row.date, items: items))
            }
        }
        runs.sort { $0.date > $1.date }
        store.keep(runs, kind)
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
