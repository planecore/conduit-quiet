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

    /// What a row kept as one holds: the host's notes, and the person's own
    /// message where Hermes joined it to the note before it. A voice message
    /// sent after a job's report was kept inside the report, so it showed in
    /// its card, and nowhere once the report was one line.
    enum Piece: Equatable { case note(String), said(String) }

    /// Nil for a row that holds one note, or isn't the host's.
    static func pieces(of content: String) -> [Piece]? {
        guard content.hasPrefix("[") else { return nil }
        let notes = parts(of: content) ?? [content]
        let pieces = notes.flatMap { note -> [Piece] in
            guard CronBotChatReport.parse(note) != nil, let split = ownWords(in: note) else { return [.note(note)] }
            return [.note(split.note), .said(split.words)]
        }
        return pieces.count > 1 ? pieces : nil
    }

    /// Lines that hold one file each, at the start of a line.
    private static let fileLine = try? NSRegularExpression(pattern: #"^@file:[^\n]+$"#, options: [.anchorsMatchLines])
    /// Under a message with a file Hermes writes what it read of it, and
    /// names the file there as the message does.
    private static let attached = try? NSRegularExpression(
        pattern: #"^--- (?:Attached Context|Context Warnings) ---[ \t]*$"#, options: [.anchorsMatchLines]
    )
    /// The line this app writes under a recording's file.
    private static let recording = try? NSRegularExpression(pattern: #"\A\s*\[Voice message, \d+:\d{2}"#)

    /// Where the person's words begin in a job's report: at the first file
    /// that only a sent message can have written. A job delivers a file as
    /// the same `@file:` line (`CronBotChatReport.shown`), so the line alone
    /// says nothing: what Hermes wrote under a sent message has to name the
    /// file, or the line this app writes for a recording has to follow.
    /// Anything else stays in the report. Words typed after one can't be
    /// told from the bot's, and the bot's are never shown as the person's.
    private static func ownWords(in note: String) -> (note: String, words: String)? {
        let text = note.replacingOccurrences(of: "\r\n", with: "\n")
        let words = text as NSString
        let everything = NSRange(location: 0, length: words.length)
        guard let lines = fileLine?.matches(in: text, range: everything).map(\.range), !lines.isEmpty else { return nil }
        let under = attached?.firstMatch(in: text, range: everything)?.range.location
        let read = under.map(words.substring(from:)) ?? ""
        let own = lines.first { line in
            guard line.location < under ?? .max else { return false }
            let file = words.substring(with: line).trimmingCharacters(in: .whitespaces)
            if names(file, in: read) { return true }
            let after = words.substring(from: NSMaxRange(line)) as NSString
            return recording?.firstMatch(in: after as String, range: NSRange(location: 0, length: after.length)) != nil
        }
        guard let own else { return nil }
        return (words.substring(to: own.location).trimmingCharacters(in: .whitespacesAndNewlines),
                words.substring(from: own.location).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// "📎 @file:notes.pdf (application/pdf, 20 KB)", or "- @file:notes.pdf: file not found".
    private static func names(_ file: String, in read: String) -> Bool {
        read.components(separatedBy: "\n").contains { line in
            guard let found = line.range(of: file), line[..<found.lowerBound].count <= 2 else { return false }
            return line[found.upperBound...].hasPrefix(" (") || line[found.upperBound...].hasPrefix(": ")
        }
    }

    /// What a digest's report says after its list. The list is on its own
    /// page; whoever wrote these words, they are shown as the report's.
    static func afterList(_ report: CronBotChatReport) -> CronBotChatReport? {
        guard let end = endOfList(in: "\n" + report.report) else { return nil }
        let rest = ("\n" + report.report)[end...].trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : CronBotChatReport(job: report.job, report: rest, acted: report.acted)
    }

    /// The end of a report that is one JSON value, its fence included.
    private static func endOfList(in text: String) -> String.Index? {
        guard let line = text.firstIndex(of: "\n") else { return nil }
        let body = text[line...]
        guard let open = body.firstIndex(of: "{"),
              ["", "json", "```json", "```"].contains(body[..<open].trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        var depth = 0, isInString = false, isEscaped = false
        var index = open
        while index < body.endIndex {
            let character = body[index]
            index = body.index(after: index)
            if isEscaped { isEscaped = false; continue }
            switch character {
            case "\\" where isInString: isEscaped = true
            case "\"": isInString.toggle()
            case "{" where !isInString: depth += 1
            case "}" where !isInString:
                depth -= 1
                guard depth == 0 else { continue }
                let rest = body[index...]
                let fence = rest.drop(while: \.isWhitespace)
                return fence.hasPrefix("```") ? fence.index(fence.startIndex, offsetBy: 3) : index
            default: break
            }
        }
        return nil
    }

    /// The person's own words as the message they sent, its files with it.
    static func message(_ row: ChatMessage, saying words: String) -> ChatMessage {
        var own = MessageNormalizer.normalizeMessages([
            .object(["id": .string(row.id + "#said"), "role": .string("user"), "content": .string(words)]),
        ]).first ?? row
        own.timestamp = row.timestamp
        return own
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

    @Environment(\.chatRowsKeptChat) private var keptChat

    var body: some View {
        Button {
            QuietMainWindow.show(from: keptChat) { QuietPlaceRequests.shared.show(kind.place) }
        } label: {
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

    /// "Conduit handoff from Garden", without the "one-way, no reply asked
    /// for" that tells the bot what to do with it.
    static func handoffTitle(_ title: String) -> String {
        let rule = " · one-way, no reply asked for"
        return title.hasSuffix(rule) ? String(title.dropLast(rule.count)) : title
    }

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
