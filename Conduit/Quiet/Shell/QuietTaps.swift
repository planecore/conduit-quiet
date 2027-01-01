import Foundation

/// What a scheduled job wrote in one run, known by the run's own chat.
struct QuietJobAnswer: Identifiable, Hashable {
    /// Hermes names a run's chat `cron_<job>_<day>_<time>`.
    let id: String
    let profile: String?
    var title: String?
    var date: Date?
    /// Its first words, where a notification brought them.
    var opening: String?

    var jobID: String? { Self.jobID(run: id) }

    static func jobID(run: String) -> String? {
        let parts = run.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 4, parts[0] == "cron",
              parts.suffix(2).allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let job = parts.dropFirst().dropLast(2).joined(separator: "_")
        return job.isEmpty ? nil : job
    }
}

/// Where a tapped notification goes when it isn't to a chat.
enum QuietTapPlace: Equatable {
    /// Pulse writes in a chat of its own that nobody opens: its news is in the Feed.
    case feed
    case ideas
    /// A job's run is a chat nobody lists: its answer is in the activity.
    case answer(QuietJobAnswer)

    /// Nil for one that opens its chat: a question, a call, a link, words
    /// sent back from the notification, a room's.
    static func of(_ target: ConduitNotificationTarget, isPulse: Bool,
                   digest: (_ jobID: String) -> QuietDigestKind?) -> QuietTapPlace? {
        guard target.decision == nil, target.call == nil, !target.isChatLink, target.reply == nil, target.roomID == nil,
              AppIconBadge.replyTypes.contains(target.type ?? "response.ready") else { return nil }
        if isPulse { return .feed }
        guard let run = target.quietRunID else { return nil }
        switch QuietJobAnswer.jobID(run: run).flatMap(digest) {
        case .feed: return .feed
        case .ideas: return .ideas
        case nil: return .answer(QuietJobAnswer(id: run, profile: target.profile))
        }
    }
}

extension ConduitNotificationTarget {
    /// The scheduled run's chat it is from.
    var quietRunID: String? {
        [durableSessionID, sessionId].lazy.compactMap { $0 }.first { $0.hasPrefix("cron_") }
    }
}

extension PushNotificationService {
    /// Whether a push is Pulse's by its own sealed words. Pulse's chat is
    /// known by its id too, but that one changes as Hermes shortens it.
    static func quietIsPulse(_ userInfo: [AnyHashable: Any], records: [E2EKeyRecord]) -> Bool {
        guard QuietPreference.isOn, userInfo[NotificationE2E.userInfoKey] != nil,
              case .verified(let push) = NotificationE2E.evaluate(
                  userInfo, records: records, knownGatewayIDs: NotificationSharedSettings.knownGatewayIDs,
                  keysProvisioned: NotificationSharedSettings.keysProvisioned
              ) else { return false }
        return PulseNotifications.isPulse(titleLabel: push.content["title_label"] as? String)
    }
}

extension AppState {
    func quietIsPulse(_ target: ConduitNotificationTarget) -> Bool {
        if target.isPulse { return true }
        guard target.type == "response.ready", let home = pulseHomeChat,
              home == target.sessionId || home == target.durableSessionID else { return false }
        return target.profile.map { profilesMatch($0, pulseHomeProfile) } ?? true
    }

    /// Whether a job is the Feed's or the ideas' own: by the list of jobs
    /// where it is loaded and the job is this bot's, else by what the lists
    /// noted of their jobs.
    func quietDigestKind(jobID id: String) -> QuietDigestKind? {
        guard let job = cronJobs.first(where: { $0.id == id }) else {
            return QuietJobDigestSource.keptKind(jobID: id, dashboard: activeDashboardID)
        }
        // The list has the job, and is what it is now: one renamed to do
        // other work was a list's for good by its id, its runs kept out of
        // Answers and its notification opening the list.
        let kind = QuietDigestKind.of(job)
        if kind == nil { QuietJobDigestSource.forget(jobID: id, dashboard: activeDashboardID) }
        return kind
    }

    func quietPlace(of target: ConduitNotificationTarget) -> QuietTapPlace? {
        guard QuietPreference.isOn else { return nil }
        return .of(target, isPulse: quietIsPulse(target), digest: quietDigestKind)
    }

    /// Goes there as the tap comes in, ahead of Hermes. False for one that opens a chat.
    func quietShowsEarly(_ target: ConduitNotificationTarget) -> Bool {
        guard let place = quietPlace(of: target) else { return false }
        QuietPlaceRequests.shared.show(place)
        QuietPlaceRequests.shared.shownEarly = target
        return true
    }

    /// The same once Hermes is there. The person may have moved on since the
    /// tap: then it only reads the Feed again.
    func quietOpens(_ target: ConduitNotificationTarget) -> Bool {
        guard let place = quietPlace(of: target) else { return false }
        let requests = QuietPlaceRequests.shared
        if requests.shownEarly == target { requests.feedVisits += 1 } else { requests.show(place) }
        requests.shownEarly = nil
        return true
    }

    /// Whether a notification is this Hermes' own.
    func quietOwns(_ target: ConduitNotificationTarget) -> Bool {
        NotificationDashboardOwnership.resolve(
            targetDashboardID: target.dashboardID,
            hasMalformedDashboardID: target.hasMalformedDashboardID,
            activeDashboardID: activeDashboardID,
            savedDashboardIDs: savedDashboardRegistry.dashboards.map(\.id),
            targetGatewayID: target.relayGatewayID,
            activeDashboardGatewayIDs: activeDashboardRelayGatewayIDs
        ) == .route
    }
}
