import Foundation

/// What was said last in a chat on the Watch and isn't in it yet as Hermes
/// has it: on its way, gone, or not gone. One at a time.
struct QuietWatchOutbox: Equatable {
    private enum State {
        /// The Watch is giving it to the iPhone.
        case handingOver
        /// The iPhone has it: how it went is asked with the chat.
        case taken
        /// Hermes has it. The chat hasn't been read since.
        case gone
        /// The iPhone was given it and never said what became of it.
        case unsure
        /// The iPhone took it and can't ever say: asked again, it says the
        /// same, and it won't send that id a second time.
        case untold
        case failed
    }

    private(set) var message: QuietWatchWire.Message?
    private var state = State.failed
    /// The iPhone may have it from an earlier try.
    private var wasGiven = false
    /// The chat's newest of the person's own when it was said.
    private var lastMine: String?

    var pending: QuietWatchWire.Message? { unsent == nil ? message : nil }
    /// Until the next try: gone from sight, it read as sent.
    var unsent: QuietWatchWire.Message? { state == .failed || mayHaveGone ? message : nil }
    /// "Not sent" would be a guess.
    var mayHaveGone: Bool { message != nil && (state == .unsure || state == .untold) }
    var isTaken: Bool { message != nil && state == .taken }
    /// Nobody has said yet what became of it.
    var isUndecided: Bool { message != nil && (state == .handingOver || state == .taken || state == .unsure) }
    /// The message the iPhone is asked about with the chat.
    var asked: String? { isTaken || state == .unsure ? message?.id : nil }

    /// `text` is empty for a recording. `earlier` is the last one of this
    /// chat that is undecided: the same words said again are that message
    /// under its own id, which the iPhone sends once however often it
    /// comes. Under a new one they were in the chat twice.
    mutating func begin(_ text: String, lastMine: String?, earlier: Self?) -> String {
        if !text.isEmpty, let earlier, earlier.isUndecided, let message = earlier.message, message.text == text {
            self = earlier
            state = .handingOver
            wasGiven = true
            return message.id
        }
        let id = UUID().uuidString
        self = .init()
        message = .init(id: id, isMine: true, text: text)
        state = .handingOver
        self.lastMine = lastMine
        return id
    }

    mutating func ended(_ delivery: QuietWatchDelivery) {
        switch delivery {
        case .taken: state = .taken
        case .nothing: state = wasGiven ? .unsure : .failed
        case .unknown: state = .unsure
        case .answered(let sending, let heard, let mayHaveGone):
            state = .taken
            settle(sending, heard: heard, mayHaveGone: mayHaveGone)
        }
    }

    /// The iPhone's word on `asked`.
    mutating func settle(_ sending: QuietWatchWire.Sending, heard: String?, mayHaveGone: Bool = false) {
        guard asked != nil else { return }
        switch sending {
        case .working: state = .taken
        case .sent(let words):
            if let words { message?.text = words }
            state = .gone
        case .failed:
            // What it heard tells a recording from any other message.
            if let heard, message?.text.isEmpty == true { message?.text = heard }
            state = mayHaveGone ? .untold : .failed
        }
    }

    /// The chat as Hermes has it now. True when what stood as not sent is
    /// in it after all.
    mutating func read(_ messages: [QuietWatchWire.Message]) -> Bool {
        if let unsent {
            guard QuietWatchRules.went(unsent, since: lastMine, in: messages) else { return false }
            message = nil
            return true
        }
        if state == .gone, messages.last(where: \.isMine)?.id != lastMine { message = nil }
        return false
    }
}

/// What came of asking the iPhone something.
enum QuietWatchReply: Equatable {
    case answer(QuietWatchWire.Answer)
    /// It was sent, and no answer came: the iPhone may have it.
    case lost
    /// It never left the Watch.
    case outOfReach

    var answer: QuietWatchWire.Answer? {
        if case .answer(let answer) = self { return answer }
        return nil
    }
}

/// How giving a message to the iPhone ended.
enum QuietWatchDelivery: Equatable {
    case taken
    /// The iPhone can't have the whole of it.
    case nothing
    /// Given to it, and it says nothing.
    case unknown
    /// Its answers were lost, and then it said how the message went.
    case answered(QuietWatchWire.Sending, heard: String?, mayHaveGone: Bool = false)

    /// Gives the iPhone each part, twice if no answer comes: it takes the
    /// same one twice as once. `question` asks after the message; where both
    /// answers were lost it decides, since the iPhone may be sending it:
    /// "Nothing was sent" had the person send it again.
    static func deliver(
        _ parts: [QuietWatchWire.Request], question: QuietWatchWire.Request,
        ask: (QuietWatchWire.Request) async -> QuietWatchReply
    ) async -> Self {
        for (index, part) in parts.enumerated() {
            let first = await ask(part)
            if first.answer != nil { continue }
            let second = await ask(part)
            if second.answer != nil { continue }
            // Without the last part the iPhone holds a piece, and sends nothing.
            guard index == parts.count - 1, first == .lost || second == .lost else { return .nothing }
            guard let answer = await ask(question).answer, let sending = answer.sending else { return .unknown }
            return .answered(sending, heard: answer.heard, mayHaveGone: answer.mayHaveGone == true)
        }
        return .taken
    }
}
