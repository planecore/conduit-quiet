import Foundation

/// What the activity sheet lists: what waits on the person, what runs now,
/// what comes next and what finished. All of it as Hermes reports it.
struct QuietActivity: Equatable {
    struct Approval: Identifiable, Equatable {
        enum Source: Equatable {
            /// A card in the open chat.
            case message(id: String, shown: ApprovalActivity)
            /// A piece of background work's own request.
            case work(BotWorkItem, BotWorkItem.Approval)
        }
        let id: String
        let title: String
        let command: String
        let canAllow: Bool
        let canDeny: Bool
        let isSending: Bool
        /// Why the last answer didn't go through.
        var error: String?
        let source: Source
    }

    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        var detail: String?
        /// The chat this row opens; nil when there is none.
        var chatID: String?
    }

    var approvals: [Approval] = []
    var waits: [NeedsYouItem] = []
    var chatIsWorking = false
    var now: [Row] = []
    var next: [Row] = []
    var done: [Row] = []
    /// Upkeep the agent does by itself, apart from the rest.
    var background: [QuietGoal] = []
    /// What jobs wrote: with a notification not opened yet, then the last of each.
    var newAnswers: [QuietJobAnswer] = []
    var answers: [QuietJobAnswer] = []

    /// Whether there is nothing to say but the upkeep.
    var isEmpty: Bool {
        approvals.isEmpty && waits.isEmpty && !chatIsWorking && now.isEmpty && next.isEmpty && done.isEmpty
            && newAnswers.isEmpty && answers.isEmpty
    }

    static let nextLimit = 5
    static let doneLimit = 5
    static let answersLimit = 5

    // MARK: Adapters

    /// The question a row in the chat still asks; nil once it is answered.
    static func approval(_ message: ChatMessage) -> Approval? {
        guard let shown = message.approval,
              [.pending, .submitting, .error].contains(shown.status) else { return nil }
        let choices = shown.choices ?? ["once", "deny"]
        return Approval(
            id: shown.requestId ?? message.id,
            title: ApprovalDisplayText.revealingHidden(HermesApprovalText.description(shown.description)),
            command: ApprovalDisplayText.revealingHidden(HermesApprovalText.command(shown.command)),
            canAllow: choices.contains("once"),
            canDeny: choices.contains("deny"),
            isSending: shown.status == .submitting,
            error: shown.error,
            source: .message(id: message.id, shown: shown)
        )
    }

    static func approvals(messages: [ChatMessage], work: [BotWorkItem]) -> [Approval] {
        let inChat = messages.compactMap(approval)
        let listed = Set(inChat.map(\.id))
        let inWork = work.compactMap { item -> Approval? in
            guard let asked = item.approval, !item.isClosed, !listed.contains(asked.requestID) else { return nil }
            return Approval(
                id: asked.requestID,
                title: ApprovalDisplayText.revealingHidden(HermesApprovalText.description(asked.description)),
                command: ApprovalDisplayText.revealingHidden(HermesApprovalText.command(asked.command)),
                canAllow: asked.isApprovable && item.actions.contains(.approve),
                canDeny: item.actions.contains(.deny),
                isSending: false,
                source: .work(item, asked)
            )
        }
        return inChat + inWork
    }

    /// The waits no approval above already answers.
    static func waits(_ waits: [NeedsYouItem], beside approvals: [Approval], openChat: String?) -> [NeedsYouItem] {
        let answered = Set(approvals.compactMap { approval -> String? in
            if case .work(let item, _) = approval.source { return item.ref }
            return nil
        })
        let hasChatApproval = approvals.contains { if case .message = $0.source { true } else { false } }
        return waits.filter { wait in
            if let ref = wait.work, answered.contains(ref) { return false }
            if hasChatApproval, wait.kind == .approval, let openChat, wait.sessionIDs.contains(openChat) { return false }
            return true
        }
    }

    static func now(_ work: [BotWorkItem]) -> [Row] {
        work.filter { $0.isWorking || $0.isHeldUp }.map(row)
    }

    static func done(_ work: [BotWorkItem]) -> [Row] {
        work.filter { !$0.isActive || $0.status == "ready" }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(doneLimit)
            .map(row)
    }

    static func next(_ jobs: [CronJob], after moment: Date) -> [Row] {
        jobs.compactMap { job -> (Date, CronJob)? in
            guard job.isActive, QuietDigestKind.of(job) == nil, let raw = job.nextRunAt, let date = CronScheduleText.parseDate(raw),
                  date > moment else { return nil }
            return (date, job)
        }
        .sorted { $0.0 < $1.0 }
        .prefix(nextLimit)
        .map { Row(id: $0.1.id, title: $0.1.displayName, detail: CronScheduleText.runTimeText($0.0)) }
    }

    /// Each job's last answer, newest first, without the Feed's and the
    /// ideas' own jobs and what is listed as new.
    static func answers(_ runs: [SessionSummary], jobs: [CronJob], new: [QuietJobAnswer],
                        isDigest: (_ jobID: String) -> Bool = { _ in false }) -> [QuietJobAnswer] {
        let digests = Set(jobs.filter { QuietDigestKind.of($0) != nil }.map(\.id))
        let names = Dictionary(jobs.map { ($0.id, $0.displayName) }) { first, _ in first }
        var known = Set(new.map { $0.jobID ?? $0.id })
        return runs
            .filter { !$0.isArchived && $0.id.hasPrefix("cron_") }
            .sorted { ($0.lastActivityAt ?? 0) > ($1.lastActivityAt ?? 0) }
            .compactMap { run -> QuietJobAnswer? in
                let job = QuietJobAnswer.jobID(run: run.id)
                if let job, digests.contains(job) || isDigest(job) { return nil }
                guard known.insert(job ?? run.id).inserted else { return nil }
                return QuietJobAnswer(id: run.id, profile: run.profile, title: job.flatMap { names[$0] } ?? title(run),
                                      date: run.lastActivityAt.map(Date.init(timeIntervalSince1970:)))
            }
            .prefix(answersLimit).map { $0 }
    }

    /// Nil for a run Hermes gave no name but its own.
    static func title(_ run: SessionSummary) -> String? {
        let title = run.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title.hasPrefix("cron_") ? nil : title
    }

    private static func row(_ item: BotWorkItem) -> Row {
        Row(
            id: item.ref,
            title: item.shownTitle,
            detail: item.doing ?? item.statusText,
            chatID: item.sessionID.isEmpty ? nil : item.sessionID
        )
    }
}

extension AppState {
    var quietActivity: QuietActivity {
        let work = chatBotWork.snapshot(chatBotChatProfile ?? activeProfile)?.items ?? []
        let approvals = QuietActivity.approvals(messages: messages, work: work)
        // The same waits the status line counts.
        return QuietActivity(
            approvals: approvals,
            waits: QuietActivity.waits(quietWaits, beside: approvals, openChat: activeSessionId),
            chatIsWorking: chatOnScreenIsBusy,
            now: QuietActivity.now(work),
            next: QuietActivity.next(quietJobs, after: Date()),
            done: QuietActivity.done(work),
            background: quietBackgroundJobs,
            newAnswers: QuietNews.shared.unseen.answers,
            answers: QuietActivity.answers(cronSessions, jobs: cronJobs, new: QuietNews.shared.unseen.answers,
                                           isDigest: { self.quietDigestKind(jobID: $0) != nil })
        )
    }

    /// `inPanel`: the chat it was drawn for, when that isn't the open one.
    func quietAnswer(_ approval: QuietActivity.Approval, allow: Bool, inPanel chat: BackgroundChat? = nil) async {
        switch approval.source {
        case .message(let id, let shown):
            if let chat {
                #if targetEnvironment(macCatalyst) || DEBUG
                await quietAnswer(shown, allow: allow, inPanel: chat)
                #endif
                return
            }
            await respondToApproval(messageId: id, choice: allow ? "once" : "deny", shown: shown)
        case .work(let item, let asked):
            await answerWorkstreamApproval(asked, item: item, profile: chatBotChatProfile ?? activeProfile, approve: allow)
        }
    }
}
