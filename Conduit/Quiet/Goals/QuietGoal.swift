import SwiftUI

/// Something the agent keeps at for the person: a longer piece of work, a goal
/// given to a chat, or a scheduled job the person counts as one.
struct QuietGoal: Identifiable, Equatable {
    enum Origin {
        case job(CronJob)
        case work(BotWorkItem)
        case chat(QuietChatGoal)
    }

    struct Step: Identifiable, Equatable {
        let id: Int
        let text: String
        let isDone: Bool
    }

    let id: String
    let origin: Origin
    let title: String
    let status: String
    /// Ticked: a paused or finished job, work that is resolved or done.
    let isTicked: Bool
    /// Whether the box does anything.
    let canTick: Bool
    let steps: [Step]

    /// The chat it goes on in.
    var chat: String? {
        switch origin {
        case .job: nil
        case .work(let item): item.sessionID.isEmpty ? nil : item.sessionID
        case .chat(let goal): goal.chat
        }
    }

    static func == (left: QuietGoal, right: QuietGoal) -> Bool {
        left.id == right.id && left.title == right.title && left.status == right.status
            && left.isTicked == right.isTicked && left.canTick == right.canTick && left.steps == right.steps
    }

    // MARK: Adapters

    init(_ job: CronJob, now: Date = Date()) {
        id = "job|\(job.id)"
        origin = .job(job)
        title = QuietBackgroundJob.placeRule(job) ?? job.displayName
        status = Self.status(of: job, now: now)
        isTicked = !job.isActive
        canTick = !job.isFinished
        steps = []
    }

    init(_ item: BotWorkItem) {
        id = "work|\(item.ref)"
        origin = .work(item)
        title = item.shownTitle
        status = Self.status(of: item)
        isTicked = item.isClosed || !item.isActive
        canTick = item.filing != nil
        steps = item.checklist.map { Step(id: $0.index, text: $0.text, isDone: $0.state == .done) }
    }

    init(_ goal: QuietChatGoal) {
        id = "chat|\(goal.chat)"
        origin = .chat(goal)
        title = goal.title
        status = Self.status(of: goal)
        isTicked = goal.isDone
        // Hermes judges it; the chat is where to pause or end it.
        canTick = false
        steps = goal.steps.enumerated().map { Step(id: $0.offset, text: $0.element, isDone: goal.isDone) }
    }

    static func status(of goal: QuietChatGoal) -> String {
        if goal.isDone { return String(localized: "Done.") }
        let reason = goal.reason.map { String($0.prefix(240)) }
        if goal.isPaused { return [String(localized: "Paused."), reason].compactMap(\.self).joined(separator: " ") }
        if let reason { return reason }
        return goal.maxTurns > 0 ? String(localized: "Working on it: \(goal.turnsUsed) of \(goal.maxTurns) turns.")
            : String(localized: "Working on it.")
    }

    /// Written here from what Hermes says of the job.
    static func status(of job: CronJob, now: Date = Date()) -> String {
        func when(_ raw: String?) -> (Date, String)? {
            raw.flatMap { CronScheduleText.parseDate($0) }.map { ($0, CronScheduleText.runTimeText($0, now: now)) }
        }
        let last = when(job.lastRunAt)?.1
        if job.isFinished { return last.map { String(localized: "Finished \($0).") } ?? String(localized: "Finished.") }
        let failed = job.lastError?.isEmpty == false
        let before = last.map {
            failed ? String(localized: "Last run, \($0), didn't work.") : String(localized: "Last checked \($0).")
        } ?? String(localized: "Hasn't run yet.")
        guard job.isActive else { return "\(String(localized: "Paused.")) \(before)" }
        if QuietBackgroundJob.placeRule(job) != nil {
            let waits = String(localized: "Runs when you arrive at or leave a place.")
            return last == nil ? waits : "\(waits) \(before)"
        }
        guard let next = when(job.nextRunAt), next.0 > now else { return before }
        return "\(before) \(String(localized: "Next: \(next.1)."))"
    }

    /// What it is on, what came of it, or where it stands.
    static func status(of item: BotWorkItem) -> String {
        if item.needsYou { return String(localized: "Needs you.") }
        if let doing = item.doing { return doing }
        let result = (item.error.isEmpty ? item.result : item.error)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return result.isEmpty ? item.statusText : String(result.prefix(240))
    }

    /// Every goal: what goes on first, the newest work above the chats' and the jobs.
    static func all(jobs: [CronJob], work: [BotWorkItem], chats: [QuietChatGoal] = [], now: Date = Date()) -> [QuietGoal] {
        let work = work.filter { $0.kind == .workstream }.sorted { $0.updatedAt > $1.updatedAt }.map(QuietGoal.init)
        // Feed and Ideas show their own.
        let jobs = jobs.filter { QuietDigestKind.of($0) == nil }.map { QuietGoal($0, now: now) }
        let goals = work + chats.map(QuietGoal.init) + jobs
        return goals.filter { !$0.isTicked } + goals.filter(\.isTicked)
    }

    static let shownLimit = 8

    /// The rows before "Show more". `kept`: just ticked here, so it stays
    /// where it was and can be taken back.
    static func shown(_ goals: [QuietGoal], kept: Set<String>, showsAll: Bool) -> (rows: [QuietGoal], hidden: Int) {
        guard !showsAll else { return (goals, 0) }
        let open = goals.filter { !$0.isTicked || kept.contains($0.id) }
        let rows = Array(open.prefix(shownLimit))
        return (rows, goals.count - rows.count)
    }
}

/// What a new goal can be about, and how to begin asking for it.
enum QuietGoalTopic: String, CaseIterable, Identifiable {
    case health, money, learning, home, work, travel

    var id: String { rawValue }

    var emoji: String {
        switch self {
        case .health: "🌿"
        case .money: "🪙"
        case .learning: "📖"
        case .home: "🏠"
        case .work: "💼"
        case .travel: "🧭"
        }
    }

    /// Behind its tile on a Mac.
    var cover: Color {
        switch self {
        case .health: Color("Quiet/coverLeaf")
        case .money: Color("Quiet/coverSun")
        case .learning: Color("Quiet/coverSky")
        case .home: Color("Quiet/coverClay")
        case .work: Color("Quiet/coverSea")
        case .travel: Color("Quiet/coverPlum")
        }
    }

    var title: String {
        switch self {
        case .health: String(localized: "Health")
        case .money: String(localized: "Money")
        case .learning: String(localized: "Learning")
        case .home: String(localized: "Home")
        case .work: String(localized: "Work")
        case .travel: String(localized: "Travel")
        }
    }

    var starter: String {
        switch self {
        case .health: String(localized: "Help me set a health goal, and keep it as a workstream with steps. I'd like to ")
        case .money: String(localized: "Help me set a money goal, and keep it as a workstream with steps. I'd like to ")
        case .learning: String(localized: "Help me learn something, and keep it as a workstream with steps. I'd like to learn ")
        case .home: String(localized: "Help me get something done at home, and keep it as a workstream with steps. I'd like to ")
        case .work: String(localized: "Help me set a goal at work, and keep it as a workstream with steps. I'd like to ")
        case .travel: String(localized: "Help me plan a trip, and keep it as a workstream with steps. I'd like to go to ")
        }
    }
}

extension AppState {
    var quietGoals: [QuietGoal] {
        let moved = QuietBackgroundJob.moved()
        return QuietGoal.all(jobs: cronJobs.filter { !QuietBackgroundJob.holds($0, moved: moved) },
                             work: botWork.snapshot(activeProfile)?.items ?? [], chats: QuietChatGoals.shared.goals(in: quietScope))
    }

    func quietLoadGoals() async {
        async let jobs: Void = loadCronJobs()
        async let work: Void = refreshBotWork(profile: activeProfile)
        async let chats: Void = quietLoadChatGoals()
        _ = await (jobs, work, chats)
    }

    /// Ticks a goal, or takes the tick back: a job pauses and resumes, work
    /// is resolved and reopened.
    func quietToggle(_ goal: QuietGoal) async -> Bool {
        switch goal.origin {
        case .job(let job): return await performCronAction(job.isActive ? .pause : .resume, for: job)
        case .work(let item):
            guard let filing = item.filing else { return false }
            return await actOnWorkstream(item, profile: activeProfile, action: filing)
        case .chat: return false
        }
    }
}
