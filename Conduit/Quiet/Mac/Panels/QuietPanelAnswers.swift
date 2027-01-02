#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// Answers given in a panel go to the panel's own chat, on its session and
/// its bot, whatever the main window shows. `AppState` answers for the open
/// chat alone: here the same checks are made for the chat beside it.
extension AppState {
    /// Every id a panel's chat goes by.
    func quietPanelIDs(_ chat: BackgroundChat) -> Set<String> {
        chat.sessionIDs.union(keptChatSendTarget(chat).map { [$0] } ?? [])
    }

    /// The one thing the chat waits on now. Answered in the main window,
    /// which nobody tells the panel, it is over here too.
    func quietPanelAsk(_ chat: BackgroundChat) -> (session: String, wait: QuietChatWaits.Wait)? {
        // A turn that is over waits for nobody.
        guard chat.isRunning else { return nil }
        let ids = quietPanelIDs(chat)
        return QuietChatWaits.shared.all(in: ids).lazy.compactMap { asked in
            guard let row = self.quietOpenRow(of: asked.wait, in: ids) else { return asked }
            return Self.quietWait(row).map { (asked.session, $0) }
        }.first
    }

    /// The main window's row for the same request, when it has this very chat.
    private func quietOpenRow(of wait: QuietChatWaits.Wait, in ids: Set<String>) -> ChatMessage? {
        guard farChat == nil, activeRoomSurface == nil, offlineChatPresentation == nil, let open = activeSessionId,
              !followedSessionIDs(forChatOpenAs: open).union([open]).isDisjoint(with: ids) else { return nil }
        return switch wait {
        case .approval(let asked): asked.requestId.flatMap { id in messages.last { $0.approval?.requestId == id } }
        case .question(let asked): messages.last { $0.clarify?.requestId == asked.requestId }
        case .entry, .connection: nil
        }
    }

    /// What a row still waits for; nil once it is settled.
    nonisolated static func quietWait(_ row: ChatMessage) -> QuietChatWaits.Wait? {
        if let asked = row.approval { return [.pending, .submitting, .error].contains(asked.status) ? .approval(asked) : nil }
        if let asked = row.clarify { return asked.hasPendingDecision ? .question(asked) : nil }
        if let asked = row.inputPrompt { return asked.isAnswerable || asked.status == .submitting ? .entry(asked.requestId) : nil }
        if let asked = row.connection { return asked.isOpen ? .connection(asked.opID) : nil }
        return nil
    }

    /// The card a panel draws for it; nil for what is answered in the main
    /// window alone: a password or a sign-in, a form, an old Hermes' approval
    /// that names no request, and a question asked through the relay.
    static func quietCard(for wait: QuietChatWaits.Wait) -> ChatMessage? {
        let id = "quiet-ask \(wait.id)"
        switch wait {
        case .approval(let asked):
            guard asked.requestId != nil, asked.choices?.contains(where: ["once", "deny"].contains) ?? true else { return nil }
            return ChatMessage(id: id, role: .approval, content: "", timestamp: "", approval: asked)
        case .question(let asked):
            guard quietPanelAnswers(asked) else { return nil }
            return ChatMessage(id: id, role: .clarify, content: "", timestamp: "", clarify: asked)
        case .entry, .connection: return nil
        }
    }

    // MARK: An OK

    /// The person's word on `shown`, as the panel drew it at the tap. `chat`
    /// is the one it was drawn for: another bot picked since changes nothing.
    func quietAnswer(_ shown: ApprovalActivity, allow: Bool, inPanel chat: BackgroundChat) async {
        let waits = QuietChatWaits.shared
        guard let (session, wait) = quietPanelAsk(chat), case .approval(var asked) = wait, asked.asksSameAs(shown),
              asked.status == .pending || asked.status == .error, let request = asked.requestId,
              waits.mayBeAnswered(wait, in: session) else { return }
        let choice = allow ? "once" : "deny"
        let row = quietOpenRow(of: wait, in: quietPanelIDs(chat))
        let asker = keptChatConversationProfile(chat)
        asked.status = .submitting
        asked.choice = choice
        asked.error = nil
        waits.change(.approval(asked), in: session)
        if let row {
            // The chat is open there too, and its card is the same request's:
            // answered as a tap on it would be, so the two never differ.
            await respondToApproval(messageId: row.id, choice: choice, shown: shown)
            if let after = messages.first(where: { $0.id == row.id })?.approval, after.requestId == request {
                asked = after
            } else {
                // Another chat was opened there meanwhile. The request is known
                // by its id, so asking again can't answer another.
                asked.status = .pending
            }
        } else if isConnected, let client {
            do {
                let outcome: HermesClient.ApprovalResponseOutcome
                if let respond = chatResumeLifecycleOperations.respondToApproval {
                    outcome = try await respond(client, asked.sessionId, request, choice, asker) ? .accepted : .noLongerWaiting
                } else {
                    outcome = try await client.respondToApprovalOutcome(sessionId: asked.sessionId, requestId: request, choice: choice, profile: asker)
                }
                asked = Self.quietSettled(asked, outcome)
            } catch {
                asked = Self.quietFailed(asked, error)
            }
        } else {
            asked.status = .error
            asked.error = AppLocalization.string("Gateway connection is unavailable.")
        }
        guard [.approved, .rejected, .expired].contains(asked.status) else {
            asked.choice = nil
            return waits.change(.approval(asked), in: session)
        }
        waits.settle(wait, in: session)
        let receipt = ChatMessage(id: "quiet-approval-\(request)", role: .approval, content: asked.description,
                                  timestamp: Self.localTimestamp(), approval: asked)
        chat.state.keepQuietReceipt(receipt) { $0.approval?.requestId == request }
        besideChatLive.moved(chat)
    }

    /// As `respondToApproval` reads the same outcomes.
    static func quietSettled(_ asked: ApprovalActivity, _ outcome: HermesClient.ApprovalResponseOutcome) -> ApprovalActivity {
        var asked = asked
        if outcome == .accepted {
            asked.status = asked.choice == "deny" ? .rejected : .approved
            return asked
        }
        asked.status = .expired
        asked.choice = nil
        asked.error = switch outcome {
        case .answeredElsewhere: AppLocalization.string("This approval was answered elsewhere.")
        case .noLongerWaiting: AppLocalization.string("This approval is no longer active — Hermes timed it out and continued.")
        default: AppLocalization.string("This approval is no longer active.")
        }
        return asked
    }

    static func quietFailed(_ asked: ApprovalActivity, _ error: any Error) -> ApprovalActivity {
        if isExpiredPromptError(error) { return quietSettled(asked, .noLongerWaiting) }
        // The chat's turn is gone, and nothing waits on this any more.
        if HermesClient.isSessionNotFoundError(error) { return quietSettled(asked, .ended) }
        var asked = asked
        asked.status = .error
        asked.error = (error as? HermesClient.AnswerNotSent).map { UserFacingError.message(for: $0.underlying) }
            ?? AppLocalization.string("Hermes did not accept that decision.")
        return asked
    }

    // MARK: A question

    /// Whether a panel can answer it itself: one question, with one answer,
    /// that Hermes asked over this connection.
    static func quietPanelAnswers(_ asked: ClarifyActivity) -> Bool { QuietQuestionMessage.draws(asked) && asked.isTheAuthoritys }

    /// An answer to the question `shown`; nil leaves it blank.
    func quietAnswer(_ shown: ClarifyActivity, with answer: String?, inPanel chat: BackgroundChat) async {
        let waits = QuietChatWaits.shared
        let words = answer?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words?.isEmpty != true, let (session, wait) = quietPanelAsk(chat), case .question(var asked) = wait,
              asked.requestId == shown.requestId, Self.quietPanelAnswers(asked), let question = asked.questions.first,
              question.question == shown.questions.first?.question, question.isAnswerable,
              words != nil || asked.mayLeaveBlank(question), waits.mayBeAnswered(wait, in: session) else { return }
        let row = quietOpenRow(of: wait, in: quietPanelIDs(chat))
        let asker = keptChatConversationProfile(chat)
        asked.questions[0].status = .submitting
        asked.questions[0].error = nil
        waits.change(.question(asked), in: session)
        if let row {
            await respondToClarify(requestId: asked.requestId, questionId: question.id, answer: words)
            if let after = messages.first(where: { $0.id == row.id })?.clarify, after.requestId == asked.requestId {
                asked = after
            } else {
                asked.questions[0].status = .pending
            }
        } else if isConnected, let client {
            let id = question.isSyntheticID ? nil : question.id
            do {
                let outcome: HermesClient.ClarifyResponseOutcome
                if let respond = chatResumeLifecycleOperations.respondToClarification {
                    outcome = try await respond(client, asked.requestId, words ?? "", id, session, asker)
                } else {
                    outcome = try await client.respondToClarification(
                        requestId: asked.requestId, answer: words ?? "", questionId: id, sessionId: session, profile: asker
                    )
                }
                asked = Self.quietSettled(asked, outcome, answer: words ?? "")
            } catch {
                asked = Self.quietFailed(asked, error)
            }
        } else {
            asked.questions[0].status = .error
            asked.questions[0].error = AppLocalization.string("Gateway connection is unavailable.")
        }
        guard !asked.hasPendingDecision else { return waits.change(.question(asked), in: session) }
        waits.settle(wait, in: session)
        let request = asked.requestId
        let receipt = ChatMessage(id: "quiet-question-\(request)", role: .clarify, content: asked.displayQuestion,
                                  timestamp: Self.localTimestamp(), clarify: asked)
        chat.state.keepQuietReceipt(receipt) { $0.clarify?.requestId == request }
        besideChatLive.moved(chat)
    }

    /// As `applyClarifyResponseOutcome` reads the same outcomes.
    static func quietSettled(_ asked: ClarifyActivity, _ outcome: HermesClient.ClarifyResponseOutcome, answer: String = "") -> ClarifyActivity {
        var asked = asked
        switch outcome {
        case .accepted:
            asked.questions[0].status = .answered
            asked.questions[0].answer = answer
            return asked
        case .expired: asked.error = AppLocalization.string("This question is no longer active — Hermes timed it out and continued.")
        case .answeredElsewhere: asked.error = AppLocalization.string("This question was answered elsewhere.")
        case .ended: asked.error = AppLocalization.string("This question is no longer active.")
        }
        asked.isExpired = true
        asked.questions[0].status = .expired
        return asked
    }

    static func quietFailed(_ asked: ClarifyActivity, _ error: any Error) -> ClarifyActivity {
        if isExpiredPromptError(error) { return quietSettled(asked, .expired) }
        if HermesClient.isSessionNotFoundError(error) { return quietSettled(asked, .ended) }
        var asked = asked
        asked.questions[0].status = .error
        asked.questions[0].error = (error as? HermesClient.AnswerNotSent).map { UserFacingError.message(for: $0.underlying) }
            ?? AppLocalization.string("Hermes did not accept that answer.")
        return asked
    }
}

private extension ChatState {
    /// What was answered here, in its chat's copy. Hermes' own rows take its
    /// place the next time the chat is read.
    func keepQuietReceipt(_ receipt: ChatMessage, insteadOf isSame: (ChatMessage) -> Bool) {
        // A chat taken over from the main window came with that row, waiting.
        if let at = messages.lastIndex(where: isSame) {
            messages[at].approval = receipt.approval
            messages[at].clarify = receipt.clarify
        } else {
            messages.append(receipt)
        }
    }
}
#endif
