import Foundation

/// A reply that ends by asking something shows the question under a hairline,
/// so what needs an answer stands apart from what was said.
enum QuietClosingQuestion {
    /// The reply's words and its closing question; nil when it doesn't end
    /// in one, or is nothing but one.
    static func split(_ text: String) -> (body: String, question: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, last == "?" || last == "؟",
              let gap = trimmed.range(of: "\n\n", options: .backwards) else { return nil }
        let question = trimmed[gap.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed[..<gap.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        // One plain paragraph: not a list's last item, a quote or a table,
        // and not the tail of a code block.
        guard !body.isEmpty, !question.contains("\n"),
              let first = question.first, !"-*+>|#`".contains(first),
              question.range(of: #"^\d+[.)]\s"#, options: .regularExpression) == nil,
              body.components(separatedBy: "```").count % 2 == 1 else { return nil }
        return (body, question)
    }
}
