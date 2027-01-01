import SwiftUI

/// Notes the host writes into a chat for the bot, or for an interface that
/// isn't this one. Quiet says each in one small line, as it does a step.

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
