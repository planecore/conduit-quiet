import SwiftUI

/// An item's words: what it opens with, and what follows.
struct QuietFeedWords: Equatable {
    enum Part: Equatable {
        case heading(String)
        /// `time`: what a line of the day starts with, "19:00".
        case line(time: String?, AttributedString)
        case text(AttributedString)
    }

    var lead = AttributedString()
    var rest: [Part] = []

    init(lead: AttributedString, rest: [Part]) {
        self.lead = lead
        self.rest = rest
    }

    /// The first paragraph, then the others, lists and their headings.
    init(_ body: AttributedString) {
        var parts: [Part] = []
        for words in Self.lines(of: body) {
            let plain = String(words.characters)
            if let mark = plain.prefixMatch(of: /[-*•]\s+/) {
                parts.append(Self.line(Self.dropping(plain.distance(from: plain.startIndex, to: mark.range.upperBound), from: words)))
            } else if plain.count <= 48, plain.hasSuffix(":") {
                parts.append(.heading(String(plain.dropLast())))
            } else {
                parts.append(.text(words))
            }
        }
        if case .text(let first)? = parts.first {
            lead = first
            parts.removeFirst()
        }
        rest = parts
    }

    /// Pulse's brief in its own parts, less what was done or put off since.
    init(summary: String, today: [PulseBriefLine], open: [PulseBriefLine]) {
        lead = AttributedString(summary)
        for (title, lines) in [(String(localized: "Today"), today), (String(localized: "Still open"), open)] {
            let left = lines.filter { $0.mark == nil }
            guard !left.isEmpty else { continue }
            rest.append(.heading(title))
            rest += left.map { Self.line(QuietFeedItem.words($0.text)) }
        }
    }

    private static func line(_ words: AttributedString) -> Part {
        let plain = String(words.characters)
        guard let match = plain.prefixMatch(of: /(\d{1,2}:\d{2})(?:\s*[:–—-]\s*|\s+)(?=\S)/) else { return .line(time: nil, words) }
        let length = plain.distance(from: plain.startIndex, to: match.range.upperBound)
        return .line(time: String(match.output.1), dropping(length, from: words))
    }

    private static func dropping(_ count: Int, from words: AttributedString) -> AttributedString {
        AttributedString(words[words.characters.index(words.startIndex, offsetBy: count)...])
    }

    /// The lines with anything in them, their links kept.
    private static func lines(of body: AttributedString) -> [AttributedString] {
        body.characters.split(whereSeparator: \.isNewline).compactMap { line in
            guard let first = line.firstIndex(where: { !$0.isWhitespace }),
                  let last = line.lastIndex(where: { !$0.isWhitespace }) else { return nil }
            return AttributedString(body[first...last])
        }
    }
}

/// An item's words: what it opens with, then its lists and their headings.
/// A short one shows whole. A long one (a report, a morning's list) fades
/// out after a glance's worth, with More under it, so the feed stays a feed
/// and not a wall of text.
struct QuietFeedText: View {
    let words: QuietFeedWords
    /// Opens the chat it was written from, for one that has it.
    var showSource: (() -> Void)?

    @State private var isExpanded = false
    @State private var fullHeight: CGFloat = 0
    /// About eight lines: enough for a short item whole, and for a long
    /// one's opening and the start of its list. One a little taller stays
    /// whole: More for the sake of two lines hides more than it saves.
    @ScaledMetric(relativeTo: .body) private var glance: CGFloat = 190
    private static let fade: CGFloat = 44

    /// The writer cut its words short: they end in an ellipsis.
    private var endsCut: Bool {
        let last: AttributedString? = switch words.rest.last {
        case .line(_, let text)?, .text(let text)?: text
        case .heading?: nil
        case nil: words.lead
        }
        let end = String((last ?? AttributedString()).characters).trimmingCharacters(in: .whitespacesAndNewlines)
        return end.hasSuffix("...") || end.hasSuffix("…")
    }
    private var hasMore: Bool { fullHeight > glance * 1.25 }
    private var isCut: Bool { hasMore && !isExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if !words.lead.characters.isEmpty { paragraph(words.lead) }
                ForEach(Array(words.rest.enumerated()), id: \.offset) { _, part in row(part) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            .frame(height: isCut ? glance : nil, alignment: .top)
            .clipped()
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    if isCut {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: Self.fade)
                    }
                }
            }
            if hasMore {
                Button { isExpanded.toggle() } label: {
                    Text(isExpanded ? "Less" : "More")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(QuietTheme.textSecondary)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                // On the side the words read from.
                .quietNaturalSide(of: String(words.lead.characters))
            }
            // All there is here, and the rest is in the chat it came from.
            if let showSource, !isCut, endsCut {
                Button(action: showSource) {
                    Label("Show in chat", systemImage: "bubble.left")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(QuietTheme.textPrimary)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .quietNaturalSide(of: String(words.lead.characters))
            }
        }
        .font(.body)
        .tint(QuietTheme.accent)
    }

    private func paragraph(_ text: AttributedString) -> some View {
        Text(QuietLinkStyle.styled(text)).quietNaturalSide(of: String(text.characters))
    }

    @ViewBuilder
    private func row(_ part: QuietFeedWords.Part) -> some View {
        switch part {
        case .heading(let title):
            Text(verbatim: title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(QuietTheme.textSecondary)
                // A list's own language decides its side, also under an
                // English heading.
                .quietNaturalSide(of: String(words.lead.characters))
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
        case .line(let time, let text):
            let plain = String(text.characters)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let time {
                    Text(verbatim: time).font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Text(verbatim: "•").foregroundStyle(QuietTheme.textSecondary).accessibilityHidden(true)
                }
                Text(QuietLinkStyle.styled(text)).font(.subheadline).quietNaturalSide(of: plain)
            }
            .environment(\.layoutDirection, QuietTextDirection.isRightToLeft(plain) == true ? .rightToLeft : .leftToRight)
            .accessibilityElement(children: .combine)
        case .text(let text):
            paragraph(text)
        }
    }
}
