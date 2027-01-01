import SwiftUI

/// Notes the host writes into a chat for the bot, or for an interface that
/// isn't this one. Quiet says each in one small line, as it does a step.

/// Hermes keeps notes that came one after another as one row. Read back, the
/// first one's words then hold the rest whole: a work's result ended, under
/// "Show all", with the note written for the bot and a job's report as JSON.
enum QuietHostNotes {
    /// A line that starts a note of the host's.
    private static let head = try? NSRegularExpression(
        pattern: #"^\[(?:Workstream W\d+ (?:group )?result · data, not approval|Cron job "[^\n]*" report: shown in the chat, no reply asked for|Cronjob "[^\n]*" output[^\n]*)\]$"#,
        options: [.anchorsMatchLines]
    )

    /// Each note in a row's words, its own head first. Nil for a row that
    /// holds one note, or isn't the host's.
    static func parts(of content: String) -> [String]? {
        let text = content.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let head else { return nil }
        let words = text as NSString
        let starts = head.matches(in: text, range: NSRange(location: 0, length: words.length)).map(\.range.location)
        guard starts.count > 1, starts.first == 0 else { return nil }
        return zip(starts, starts.dropFirst() + [words.length]).map { start, end in
            words.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// The row as it would be with one of its notes alone.
    static func row(_ row: ChatMessage, holding note: String) -> ChatMessage {
        var part = row
        part.content = note
        part.rawContent = nil
        return part
    }
}

/// A result note the plugin writes once the person has read the result in
/// the work's own chat: "The user read the full result in its chat.
/// Outcome: …". Those words are for the bot. The work's first note, with its
/// card, is already in the chat above.
enum QuietWorkRead {
    private static let lead = "The user read the full result in its chat."
    private static let label = "Outcome:"

    /// The outcome alone, or nil for a note that carries the result itself.
    static func outcome(of body: String) -> String? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(lead) else { return nil }
        var rest = Substring(text.dropFirst(lead.count))
        rest = rest.drop { $0.isWhitespace }
        if rest.hasPrefix(label) { rest = rest.dropFirst(label.count).drop { $0.isWhitespace } }
        return String(rest)
    }
}

/// "W3 finished", and its outcome a tap away with the work's own card.
struct QuietWorkReadRow<Cards: View>: View {
    let ref: String
    let outcome: String
    let gatewayResolver: GatewayMediaDataURLResolver?
    @ViewBuilder let cards: Cards

    @State private var isOpen = false

    var body: some View {
        let title = AppLocalization.string("\(ref) finished")
        Button { isOpen = true } label: {
            QuietStepLine(symbol: "checkmark.circle", title: title,
                          subject: String(BotWorkLook.rendered(outcome).characters).replacingOccurrences(of: "\n", with: " "))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) {
            QuietStepSheet(title: title) {
                if !outcome.isEmpty {
                    MarkdownText(source: outcome, gatewayMediaDataURL: gatewayResolver.map { resolver in
                        { path in await resolver.dataURL(for: path) }
                    })
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                cards
            }
        }
    }
}

extension QuietDigestKind {
    /// The Feed's or the ideas' own job, by the name a report carries.
    static func named(_ job: String) -> QuietDigestKind? {
        let name = job.trimmingCharacters(in: .whitespacesAndNewlines)
        return allCases.first { $0.jobName.caseInsensitiveCompare(name) == .orderedSame }
    }

    var place: QuietTapPlace {
        switch self {
        case .feed: .feed
        case .ideas: .ideas
        }
    }
}

/// The Feed's or the ideas' job reporting into the chat: its answer is a
/// JSON list for Quiet to read, and the list is on its own page. Hermes puts
/// a report here only when the job was set to deliver to a bot's chat.
struct QuietDigestReportRow: View {
    let kind: QuietDigestKind

    var body: some View {
        Button { QuietPlaceRequests.shared.show(kind.place) } label: {
            switch kind {
            case .feed: QuietStepLine(symbol: "newspaper", title: String(localized: "New in your feed"))
            case .ideas: QuietStepLine(symbol: "lightbulb", title: String(localized: "New ideas"))
            }
        }
        .buttonStyle(.plain)
    }
}

/// Words written into a message for the bot alone, which Hermes stores with
/// it: the note that says whom an @mention means, and the plugin's rule
/// under a message handed over from another bot. The person reads the
/// message without them.
enum QuietBotNotes {
    /// The plugin's sentences under a handed-over message, to the end of it.
    private static let handoff = "One-way handoff for the user:"

    static func without(_ text: String) -> String {
        var words = BotMentions.strippingAnnotation(text)
        if let note = words.range(of: handoff, options: .backwards),
           // Its own paragraph, and the message's last.
           words[..<note.lowerBound].last.map(\.isNewline) ?? true,
           !words[note.upperBound...].contains("\n\n") {
            words = String(words[..<note.lowerBound])
        }
        return words == text ? text : words.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
