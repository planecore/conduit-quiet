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

/// The lists as Hermes scheduled jobs, through upstream's own calls.
@MainActor
final class QuietJobDigestSource: QuietDigestSource {
    private unowned let appState: AppState
    /// How far back a list goes.
    private static let runLimit = 7

    init(appState: AppState) { self.appState = appState }

    private func job(_ kind: QuietDigestKind) async throws -> CronJob? {
        guard appState.isConnected else { throw DashboardTicketBridgeError.notReady }
        await appState.loadCronJobs()
        guard !appState.quietJobsFailed else { throw DashboardTicketBridgeError.notReady }
        return appState.cronJobs.first { QuietDigestKind.of($0) == kind }
    }

    func brief(_ kind: QuietDigestKind) async throws -> QuietDigestBrief? {
        try await job(kind).map { QuietDigestBrief(prompt: $0.prompt ?? "") }
    }

    func save(_ brief: QuietDigestBrief, _ kind: QuietDigestKind) async throws {
        let prompt = brief.prompt(for: kind)
        if let job = try await job(kind) {
            if job.prompt != prompt { try await appState.updateCronJob(job, updates: ["prompt": prompt]) }
        } else {
            _ = try await appState.createCronJob([
                "name": kind.jobName, "prompt": prompt, "schedule": kind.schedule, "deliver": "local",
            ])
        }
    }

    func generate(_ kind: QuietDigestKind) async throws {
        guard let job = try await job(kind), await appState.performCronAction(.trigger, for: job) else {
            throw DashboardTicketBridgeError.notReady
        }
    }

    // MARK: Runs

    private var store: QuietRunStore {
        QuietRunStore(scope: "\(appState.activeDashboardID?.uuidString ?? "none")|\(appState.activeProfile)")
    }

    func keptRuns(_ kind: QuietDigestKind) -> [QuietDigestRun] { store.runs(kind) }

    func runs(_ kind: QuietDigestKind) async throws -> [QuietDigestRun] {
        guard let job = try await job(kind), let bridge = appState.dashboardTicketBridge else { return [] }
        let profile = appState.activeProfile, store = store
        let id = job.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? job.id
        let answer = try await bridge.requestJSON(
            path: DashboardPath.withExplicitProfile("/api/cron/jobs/\(id)/runs?limit=\(Self.runLimit)", profile: profile)
        )
        let listed = QuietRunRow.rows(in: answer)
        let kept = Dictionary(store.runs(kind).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var runs: [QuietDigestRun] = []
        for row in listed {
            // A finished run never changes, so its chat is read once.
            if let known = kept[row.id] {
                runs.append(known)
                continue
            }
            guard case .hydrated(let transcript) = await appState.persistedTranscriptOutcome(
                sessionId: row.id, profile: profile, using: bridge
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
