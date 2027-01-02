import UIKit
import UserNotifications

/// What came with a notification and wasn't seen yet, in the places that
/// aren't chats. The number on the app's icon counts the same, so whatever
/// it counts has a dot or a line here that leads to it.
@MainActor
final class QuietNews: ObservableObject {
    static let shared = QuietNews()

    struct Unseen: Equatable {
        var answers: [QuietJobAnswer] = []
        var feed = false
        var ideas = false
        /// Bots with something new outside their main chat.
        var agents: Set<String> = []
    }

    @Published private(set) var unseen = Unseen()

    private let defaults: UserDefaults
    private static let key = "quiet.answers.seen"
    private static let remembered = 200

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func note(_ next: Unseen) { if unseen != next { unseen = next } }

    func hasSeen(_ run: String) -> Bool { defaults.stringArray(forKey: Self.key)?.contains(run) == true }

    func see(_ runs: Set<String>) {
        let seen = defaults.stringArray(forKey: Self.key) ?? []
        let new = runs.subtracting(seen)
        if !new.isEmpty { defaults.set(Array((seen + new.sorted()).suffix(Self.remembered)), forKey: Self.key) }
        unseen.answers.removeAll { runs.contains($0.id) }
    }

    // MARK: Other bots

    private static let visitsKey = "quiet.bots.visited"
    private lazy var visits = defaults.dictionary(forKey: Self.visitsKey) as? [String: Double] ?? [:]

    /// One name for a bot, however a push and the list write it.
    private static func key(_ bot: String) -> String { bot.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// The bot is on screen: its own sidebar shows what it has from here on,
    /// and its dot goes at once. It was left to the next count of the
    /// notifications, which waits for the app to be still: a look at the bot
    /// shorter than that was never noted, and the dot stayed.
    func visit(_ bot: String, at now: Date = .now) {
        let called = unseen.agents.filter { Self.key($0) == Self.key(bot) }
        if !called.isEmpty { unseen.agents.subtract(called) }
        let bot = Self.key(bot)
        let last = visits[bot] ?? 0
        visits[bot] = max(last, now.timeIntervalSince1970)
        // Not at every pass: a change to the settings wakes their sync.
        let saved = (defaults.dictionary(forKey: Self.visitsKey) as? [String: Double])?[bot] ?? 0
        if now.timeIntervalSince1970 - saved > 30 { defaults.set(visits, forKey: Self.visitsKey) }
    }

    func hasVisited(_ bot: String, since date: Date) -> Bool { visits[Self.key(bot)].map { $0 > date.timeIntervalSince1970 } ?? false }

    func seeFeed() { if unseen.feed { unseen.feed = false } }

    func seeIdeas() { if unseen.ideas { unseen.ideas = false } }
}

extension AppState {
    // MARK: The number on the icon

    /// The chats Quiet shows as unread, and what waits on the person: a
    /// scheduled run or a channel's chat has no dot to clear in Quiet.
    func quietBadgeChats(mode: AppIconBadge.Mode) -> [AppIconBadge.Chat] {
        var chats = needsYou.items.filter { $0.roomID == nil }.map { AppIconBadge.Chat(ids: $0.sessionIDs, waits: true) }
        guard mode == .chats else { return chats }
        let unread = Set(quietSidebarContent.sideChats.filter(\.isUnread).map(\.id))
        chats += chatListRows.sessions.filter { unread.contains($0.id) }.map {
            AppIconBadge.Chat(ids: [$0.id, $0.storedSessionId, $0.lineageRootId].compactMap { $0 }, waits: false)
        }
        chats += shownBotRoster.filter { isBotChatUnread($0) }.map {
            AppIconBadge.Chat(ids: Array(botChatReadIDs($0, dashboardID: nil)), waits: false)
        }
        return chats.filter { !$0.ids.isEmpty }
    }

    /// Whether the person is through with a notification that is still in
    /// Notification Center: they saw it, or nothing in Quiet is unread by it.
    /// Nil leaves it to the chats' own read state, which says nothing sure of
    /// Pulse's chat and a job's run: nobody opens those.
    func quietIsThrough(_ chat: AppIconBadge.Chat, target: ConduitNotificationTarget, deliveredAt: Date?) -> Bool? {
        if quietIsPulse(target) {
            // Read here or on another device since it came.
            guard let read = pulseFeedAppliedAt, read.dashboard == activeDashboardID, let deliveredAt else { return false }
            return pulseUnseen == 0 && read.at > deliveredAt
        }
        if let run = target.quietRunID {
            // Read on another device: Hermes keeps when.
            return QuietNews.shared.hasSeen(run) || cronSessions.contains {
                guard let read = $0.readWatermark, read > 0, $0.nestingIDs.contains(run) else { return false }
                return read + ChatReadState.activityClockSlack >= $0.lastActivityAt ?? 0
            }
        }
        // Another bot's chats aren't listed here to tell. It was opened since,
        // with this one's dot in its own sidebar: its notification, which can
        // lie in Notification Center for days, no longer calls to it.
        if target.roomID == nil, AppIconBadge.replyTypes.contains(target.type ?? ""), let deliveredAt,
           let bot = target.profile, !profilesMatch(bot, activeProfile),
           QuietNews.shared.hasVisited(bot, since: deliveredAt) { return true }
        // A room has no dot.
        guard target.roomID == nil, target.profile.map({ profilesMatch($0, activeProfile) }) ?? true,
              // The lists are here, and had the time to hear of it.
              quietListsAreCurrent, let deliveredAt, deliveredAt < Date(timeIntervalSinceNow: -60) else { return nil }
        return quietBadgeChats(mode: .chats).contains { chat.shares($0.ids) } ? nil : true
    }

    private var quietListsAreCurrent: Bool {
        isConnected && !isRefreshingSessionCatalog && quietMainBot != nil
            && UIApplication.shared.applicationState == .active
    }

    /// Notes which notifications of the ones still counted have a place in Quiet.
    func quietNote(_ delivered: [UNNotification], records: [E2EKeyRecord]) {
        guard QuietPreference.isOn else { return }
        #if DEBUG
        guard !QuietUITestFixture.hasNews else { return }
        #endif
        if UIApplication.shared.applicationState == .active { QuietNews.shared.visit(activeProfile) }
        var unseen = QuietNews.Unseen()
        for notification in delivered.sorted(by: { $0.date > $1.date }) {
            let content = notification.request.content
            guard let target = PushNotificationService.readChatTarget(from: content.userInfo, records: records),
                  quietOwns(target) else { continue }
            switch quietPlace(of: target) {
            case .feed: unseen.feed = true
            case .ideas: unseen.ideas = true
            case .answer(var answer):
                guard !unseen.answers.contains(where: { $0.id == answer.id }) else { continue }
                answer.title = quietJobTitle(answer) ?? content.title
                answer.date = notification.date
                answer.opening = content.body
                unseen.answers.append(answer)
            case nil:
                if target.roomID == nil, let profile = target.profile, !profilesMatch(profile, activeProfile) {
                    unseen.agents.insert(profile)
                }
            }
        }
        QuietNews.shared.note(unseen)
    }

    // MARK: Seen

    /// The Feed was opened with Pulse's news in it.
    func quietSawFeed() {
        pulseUnseen = 0
        QuietNews.shared.seeFeed()
        quietTellRead([pulseHomeChat].compactMap { $0 }, profile: pulseHomeProfile)
        Task { await quietClearNotifications { $0.quietPlaceIsFeed(in: self) } }
    }

    /// The Ideas were opened. Their job's notification gave the Feed a dot
    /// that reading the Feed didn't take away.
    func quietSawIdeas() {
        QuietNews.shared.seeIdeas()
        Task { await quietClearNotifications { self.quietPlace(of: $0) == .ideas } }
    }

    /// The main chat shows a report whose notification is still out: read
    /// there, it is no new answer anymore.
    func quietSeeReportsInChat() {
        let news = QuietNews.shared.unseen.answers
        guard !news.isEmpty, quietMainChatIsOpen, chatShownOnScreen != nil, !shownChatIsCovered, !showsOfflineChatCopy,
              UIApplication.shared.applicationState == .active else { return }
        let mine = news.filter { profilesMatch($0.profile ?? activeProfile, activeProfile) }
        guard !mine.isEmpty else { return }
        let reports = QuietChatReport.all(in: messages)
        for answer in mine where reports.contains(where: { $0.tells(answer, job: quietJobTitle(answer)) }) { quietSaw(answer) }
    }

    /// A job's answer was opened: the job's earlier ones go with it.
    func quietSaw(_ answer: QuietJobAnswer) {
        let earlier = QuietNews.shared.unseen.answers.filter {
            $0.jobID != nil && $0.jobID == answer.jobID && ($0.date ?? .distantPast) <= (answer.date ?? .distantFuture)
        }
        let runs = Set([answer.id] + earlier.map(\.id))
        QuietNews.shared.see(runs)
        // Hermes' own mark, for the person's other devices.
        markSessionNestRead(cronSessions.filter { !runs.isDisjoint(with: $0.nestingIDs) })
        quietTellRead(runs.sorted(), profile: answer.profile ?? activeProfile)
        Task { await quietClearNotifications { $0.quietRunID.map(runs.contains) == true } }
    }

    /// Reads whether Pulse has news, which only its own page asks upstream.
    func quietReadPulse() async {
        guard isConnected, showsPulseScreen else { return }
        let started = Date()
        // Suggestions are in Ideas, and don't count here.
        guard let page = try? await pulseClient.feed(proposals: false, looks: false) else { return }
        applyPulseFeed(page)
        if page.unseen == 0 { await quietClearNotifications(before: started) { $0.quietPlaceIsFeed(in: self) } }
        scheduleAppIconBadgeRefresh()
    }

    private func quietTellRead(_ chats: [String], profile: String) {
        guard let dashboard = activeDashboardID, !chats.isEmpty else { return }
        sendNotificationClearReport(
            dashboardID: dashboard,
            path: DashboardPath.withProfile(NotificationClear.reportPath, profile: profile),
            body: NotificationClear.chatReadReportBody(sessionIDs: chats),
            key: NotificationClear.chatReportKey(dashboardID: dashboard, profile: profile, sessionIDs: chats)
        )
    }

    private func quietClearNotifications(before: Date = .now, where isSeen: (ConduitNotificationTarget) -> Bool) async {
        let center = UNUserNotificationCenter.current()
        let records = PushNotificationService.e2eKeyStore.records()
        let seen = await center.deliveredNotifications().filter { notification in
            guard notification.date <= before,
                  let target = PushNotificationService.readChatTarget(from: notification.request.content.userInfo, records: records),
                  AppIconBadge.replyTypes.contains(target.type ?? "") else { return false }
            return quietOwns(target) && isSeen(target)
        }
        if !seen.isEmpty { center.removeDeliveredNotifications(withIdentifiers: seen.map(\.request.identifier)) }
        scheduleAppIconBadgeRefresh()
    }

    // MARK: Answers

    /// The job's name, else what Hermes calls the run.
    func quietJobTitle(_ answer: QuietJobAnswer) -> String? {
        if let job = answer.jobID, let name = cronJobs.first(where: { $0.id == job })?.displayName { return name }
        return cronSessions.first { $0.nestingIDs.contains(answer.id) }.flatMap(QuietActivity.title)
    }
}

/// A job's report as the chat has it.
struct QuietChatReport: Equatable {
    let job: String
    let date: Date

    /// A chat is long, and a report that is news is near its end.
    private static let looksAt = 200

    static func all(in messages: [ChatMessage]) -> [QuietChatReport] {
        messages.suffix(looksAt).flatMap { message -> [QuietChatReport] in
            guard message.content.hasPrefix("["), let date = MessageTimestampFormatter.date(from: message.timestamp) else { return [] }
            return (QuietHostNotes.parts(of: message.content) ?? [message.content]).compactMap {
                CronBotChatReport.parse($0).map { QuietChatReport(job: $0.job, date: date) }
            }
        }
    }

    /// Whether this is what the notification was about. The run writes its
    /// report and notifies in one go, by two clocks.
    func tells(_ answer: QuietJobAnswer, job name: String?) -> Bool {
        guard let came = answer.date, abs(came.timeIntervalSince(date)) < 10 * 60 else { return false }
        return [name, answer.title].compactMap { $0 }.contains { Self.same($0, job) }
    }

    private static func same(_ one: String, _ other: String) -> Bool {
        QuietJobName.readable(one).caseInsensitiveCompare(QuietJobName.readable(other)) == .orderedSame
    }
}

private extension ConduitNotificationTarget {
    @MainActor func quietPlaceIsFeed(in appState: AppState) -> Bool { appState.quietPlace(of: self) == .feed }
}
