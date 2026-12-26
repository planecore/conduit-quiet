import Foundation

/// Which of the agent's scheduled jobs the person counts as goals (none until
/// they say so), and which are only upkeep, such as a check every few minutes.
enum QuietBackgroundJob {
    static let key = "quiet.jobs.background"

    /// Where the person put a job, by its id: false for Goals.
    static func moved(_ defaults: UserDefaults = .standard) -> [String: Bool] {
        defaults.dictionary(forKey: key) as? [String: Bool] ?? [:]
    }

    static func move(_ job: CronJob, toBackground: Bool, _ defaults: UserDefaults = .standard) {
        var moved = moved(defaults)
        moved[job.id] = toBackground ? nil : false
        defaults.set(moved, forKey: key)
    }

    static func holds(_ job: CronJob, moved: [String: Bool] = moved()) -> Bool {
        moved[job.id] ?? true
    }

    /// A script without the agent, anything more often than once an hour, or
    /// a place rule.
    static func isUpkeep(_ job: CronJob) -> Bool { job.noAgent == true || isFrequent(job) || placeRule(job) != nil }

    private static let placeRulePrefix = "Place rule: "

    /// What a place rule does, for the job Conduit's plugin keeps for one. It
    /// waits for the person to arrive somewhere or leave; its schedule, a
    /// leap day, is only there because a job must have one.
    static func placeRule(_ job: CronJob) -> String? {
        guard let name = job.name, name.hasPrefix(placeRulePrefix) else { return nil }
        let what = name.dropFirst(placeRulePrefix.count).trimmingCharacters(in: .whitespaces)
        return what.isEmpty ? nil : what
    }

    static func isFrequent(_ job: CronJob) -> Bool {
        if let minutes = job.schedule?.minutes, minutes > 0 { return minutes < 60 }
        for words in [job.schedule?.expr, job.schedule?.display, job.scheduleDisplay].compactMap({ $0 }) {
            if let runs = runsAnHour(words) { return runs > 1 }
            if let found = words.lowercased().firstMatch(of: /every\s+(\d+)\s*m(in|ins|inutes?)?\b/),
               let minutes = Int(found.output.1) { return minutes < 60 }
        }
        return false
    }

    /// How often a cron expression runs in an hour it runs in; nil for
    /// anything else.
    static func runsAnHour(_ expression: String) -> Int? {
        let fields = expression.split(whereSeparator: \.isWhitespace)
        guard fields.count == 5 else { return nil }
        var minutes = Set<Int>()
        for part in fields[0].split(separator: ",") {
            let pieces = part.split(separator: "/", maxSplits: 1)
            guard let span = pieces.first else { return nil }
            let step = pieces.count == 2 ? Int(pieces[1]) : 1
            guard let step, step > 0 else { return nil }
            let ends = span == "*" ? [0, 59] : span.split(separator: "-").compactMap { Int($0) }
            guard let first = ends.first, ends.count <= 2, span == "*" || ends.count == span.split(separator: "-").count
            else { return nil }
            // "5/10" goes on to the end of the hour.
            let last = ends.count == 2 ? ends[1] : pieces.count == 2 ? 59 : first
            guard first <= last, (0...59).contains(first), last <= 59 else { return nil }
            minutes.formUnion(stride(from: first, through: last, by: step))
        }
        return minutes.count
    }
}

extension AppState {
    /// The jobs worth a word before they run: not the upkeep.
    var quietJobs: [CronJob] {
        let moved = QuietBackgroundJob.moved()
        return cronJobs.filter { !QuietBackgroundJob.isUpkeep($0) || !QuietBackgroundJob.holds($0, moved: moved) }
    }

    var quietBackgroundJobs: [QuietGoal] {
        let moved = QuietBackgroundJob.moved()
        return cronJobs.filter { QuietDigestKind.of($0) == nil && QuietBackgroundJob.holds($0, moved: moved) }
            .map { QuietGoal($0) }
    }

    func quietMove(_ job: CronJob, toBackground: Bool) {
        objectWillChange.send()
        QuietBackgroundJob.move(job, toBackground: toBackground)
    }
}
