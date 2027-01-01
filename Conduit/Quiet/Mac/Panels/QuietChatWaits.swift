#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// What a chat waits on the person for, by its id. Upstream draws a question
/// or an approval in the open chat alone; a chat a panel shows beside it
/// gets the same events, and there they were dropped.
@MainActor
final class QuietChatWaits: ObservableObject {
    static let shared = QuietChatWaits()

    enum Wait: Equatable {
        /// Something to allow, in Hermes' words for it.
        case approval(String)
        case question(String)
        /// A password, a code or a sign-in.
        case entry
    }

    @Published private(set) var waits: [String: Wait] = [:]

    func wait(in sessions: Set<String>) -> Wait? { sessions.lazy.compactMap { self.waits[$0] }.first }

    func note(_ event: StreamEvent) {
        switch event {
        case .approval(let id, let activity) where activity.status == .pending:
            waits[id] = .approval(activity.description)
        case .clarify(let id, let activity) where !activity.isExpired:
            waits[id] = .question(activity.questions.first?.question ?? "")
        case .inputPrompt(let id, _):
            waits[id] = .entry
        // Answered, here or anywhere: the turn goes on, or is over.
        case .approvalWithdrawn(let id, _, _), .clarifyExpire(let id, _, _), .inputPromptExpire(let id, _, _),
             .messageStart(let id), .messageDelta(let id, _), .reasoningDelta(let id, _), .messageInterim(let id, _, _),
             .messageComplete(let id, _, _, _, _), .messageError(let id, _), .messageInterrupted(let id),
             .toolComplete(let id, _, _, _), .sessionBusy(let id, false):
            forget(id)
        default: break
        }
    }

    private func forget(_ id: String) {
        // Asked for each word of every reply.
        guard !waits.isEmpty, waits[id] != nil else { return }
        waits[id] = nil
    }

    func forgetAll() { if !waits.isEmpty { waits = [:] } }
}
#endif
