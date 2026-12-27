import Foundation

/// The one quiet line under the agent's name, written on the phone from what
/// Hermes reports.
enum QuietStatusLine: Equatable {
    case idle
    case needsYou(Int)
    case working(Int)
    /// Jobs wrote something the person hasn't read.
    case answered(Int)

    /// What waits on the person comes before what runs by itself. A new
    /// answer does too, or a work of many days would hide it.
    static func resolve(waiting: Int, chatIsBusy: Bool, workstreams: Int, answers: Int = 0) -> QuietStatusLine {
        if waiting > 0 { return .needsYou(waiting) }
        if answers > 0, !chatIsBusy { return .answered(answers) }
        let running = workstreams + (chatIsBusy ? 1 : 0)
        return running > 0 ? .working(running) : .idle
    }

    var text: String? {
        switch self {
        case .idle: nil
        case .needsYou(1): String(localized: "1 thing needs you")
        case .needsYou(let count): String(localized: "\(count) things need you")
        case .working(1): String(localized: "Working…")
        case .working(let count): String(localized: "Working on \(count) things…")
        case .answered(1): String(localized: "1 new answer")
        case .answered(let count): String(localized: "\(count) new answers")
        }
    }
}

extension AppState {
    var quietStatusLine: QuietStatusLine {
        let work = chatBotWork.snapshot(chatBotChatProfile ?? activeProfile)
        let approvals = QuietActivity.approvals(messages: messages, work: work?.items ?? [])
        let waits = QuietActivity.waits(quietWaits, beside: approvals, openChat: activeSessionId)
        return .resolve(
            waiting: approvals.count + waits.count,
            chatIsBusy: chatOnScreenIsBusy,
            workstreams: work?.workingCount ?? 0,
            answers: QuietNews.shared.unseen.answers.count
        )
    }

    /// Everything waiting on the person in the profile in use.
    var quietWaits: [NeedsYouItem] {
        needsYou.items.filter { Self.profilesMatch($0.profile, activeProfile) && $0.roomID == nil }
    }
}
