#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// What a chat waits on the person for, by its id. Upstream draws a question
/// or an approval in the open chat alone; a chat a panel shows beside it
/// gets the same events, and there they were dropped.
@MainActor
final class QuietChatWaits: ObservableObject {
    static let shared = QuietChatWaits()

    enum Wait: Equatable {
        /// Something to allow, as Hermes asked it.
        case approval(ApprovalActivity)
        case question(ClarifyActivity)
        /// A password or a code, typed in the chat alone.
        case entry(String)
        /// Something to sign in to or set up.
        case connection(String)

        /// The request it is, which another can't be taken for.
        var id: String {
            switch self {
            case .approval(let asked): "approval \(asked.requestId ?? "")"
            case .question(let asked): "question \(asked.requestId)"
            case .entry(let id): "entry \(id)"
            case .connection(let id): "connection \(id)"
            }
        }

        var isSending: Bool {
            switch self {
            case .approval(let asked): asked.status == .submitting
            case .question(let asked): asked.questions.contains { $0.status == .submitting }
            case .entry, .connection: false
            }
        }
    }

    /// One after another: Hermes can hold several for one chat, and a panel
    /// shows the oldest.
    @Published private(set) var waits: [String: [Wait]] = [:]
    /// When each chat's oldest came to be that.
    private var since: [String: (id: String, at: Date)] = [:]
    /// When something a chat waited on was last settled from a panel.
    private var settled: [String: Date] = [:]

    /// Another ask takes the place of one answered: a second tap this soon
    /// was meant for the first.
    var glance: TimeInterval = 0.7

    func all(in sessions: Set<String>) -> [(session: String, wait: Wait)] {
        guard !waits.isEmpty else { return [] }
        return sessions.sorted().flatMap { id in (waits[id] ?? []).map { (id, $0) } }
    }

    func wait(in sessions: Set<String>) -> Wait? { all(in: sessions).first?.wait }

    func mayBeAnswered(_ wait: Wait, in session: String, at now: Date = Date()) -> Bool {
        guard waits[session]?.first?.id == wait.id, let since = since[session], since.id == wait.id else { return false }
        return now.timeIntervalSince(since.at) >= glance
    }

    func note(_ event: StreamEvent) {
        switch event {
        case .approval(let id, let activity) where activity.status == .pending: ask(.approval(activity), in: id)
        case .clarify(let id, let activity) where activity.hasPendingDecision: ask(.question(activity), in: id)
        case .inputPrompt(let id, let activity): ask(.entry(activity.requestId), in: id)
        case .connection(let id, let activity):
            let wait = Wait.connection(activity.opID)
            if activity.isOpen { ask(wait, in: id) } else { forget(wait.id, in: id) }
        case .approvalWithdrawn(let id, let request, _): withdraw("approval \(request)", in: id)
        case .clarifyExpire(let id, let request, _): withdraw("question \(request)", in: id)
        case .inputPromptExpire(let id, let request, _): withdraw("entry \(request)", in: id)
        // Answered, here or anywhere: the turn goes on, or is over.
        case .messageStart(let id), .messageDelta(let id, _), .reasoningDelta(let id, _), .messageInterim(let id, _, _),
             .messageComplete(let id, _, _, _, _), .messageError(let id, _), .messageInterrupted(let id),
             .sessionBusy(let id, false):
            forget([id])
        case .toolComplete(let id, _, _, _):
            // One that ran beside the tools still waiting for their OK.
            guard let list = waits[id] else { break }
            set(list.filter { if case .approval = $0 { true } else { false } }, in: id)
        default: break
        }
    }

    /// As it came first, in its place: told again, it is the same request,
    /// and an answer on its way stays so.
    private func ask(_ wait: Wait, in session: String) {
        var list = waits[session] ?? []
        if let at = list.firstIndex(where: { $0.id == wait.id }) {
            guard !list[at].isSending else { return }
            list[at] = wait
        } else {
            list.append(wait)
        }
        set(list, in: session)
    }

    /// Hermes takes one back, answered elsewhere or timed out. An answer on
    /// its way from here hears itself how it went.
    private func withdraw(_ id: String, in session: String) {
        guard waits[session]?.contains(where: { $0.id == id && $0.isSending }) != true else { return }
        forget(id, in: session)
    }

    /// The same request, further on. Nothing if it isn't waited on any more.
    func change(_ wait: Wait, in session: String) {
        guard var list = waits[session], let at = list.firstIndex(where: { $0.id == wait.id }) else { return }
        list[at] = wait
        set(list, in: session)
    }

    func settle(_ wait: Wait, in session: String) {
        settled[session] = Date()
        forget(wait.id, in: session)
    }

    /// The app's own list of who waits hears of it a little later.
    func wasJustSettled(in sessions: Set<String>, at now: Date = Date()) -> Bool {
        sessions.contains { settled[$0].map { now.timeIntervalSince($0) < 20 } ?? false }
    }

    private func forget(_ id: String, in session: String) {
        guard let list = waits[session], list.contains(where: { $0.id == id }) else { return }
        set(list.filter { $0.id != id }, in: session)
    }

    private func set(_ list: [Wait], in session: String) {
        guard waits[session] ?? [] != list else { return }
        if list.first?.id != since[session]?.id { since[session] = list.first.map { ($0.id, Date()) } }
        waits[session] = list.isEmpty ? nil : list
    }

    /// Before its chat is read again, which says what it waits on now.
    func forget(_ ids: Set<String>) {
        // Asked for each word of every reply.
        guard !waits.isEmpty else { return }
        for id in ids { set([], in: id) }
    }

    /// The connection went: what was answered meanwhile, here or on another
    /// device, is told nobody.
    func forgetAll() {
        since = [:]
        settled = [:]
        if !waits.isEmpty { waits = [:] }
    }
}
#endif
