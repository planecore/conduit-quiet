import SwiftUI

/// What a model is called. Hermes sends a name for few of them, so for the
/// rest it is read off the id, which always stands beside it.
enum QuietModelName {
    static func title(_ model: ModelInfo) -> String {
        guard let label = model.label?.trimmingCharacters(in: .whitespaces), !label.isEmpty else { return title(id: model.id) }
        return label
    }

    /// "Claude Opus 4.5" for "anthropic/claude-opus-4-5-20251101".
    static func title(id: String) -> String {
        let name = id.split(separator: "/").last.map(String.init) ?? id
        let parts = name.split(separator: ":", maxSplits: 1).map(String.init)
        guard let base = parts.first else { return id }
        var words: [String] = []
        var lastIsNumber = false
        for part in withoutDate(base.split(whereSeparator: { "-_ ".contains($0) }).map(String.init)) {
            let isNumber = part.count <= 2 && part.allSatisfy(\.isNumber)
            if isNumber, lastIsNumber, let last = words.popLast() {
                words.append(last + "." + part)
                lastIsNumber = false
                continue
            }
            lastIsNumber = isNumber
            // The way its maker writes it: GPT-5, GLM-4.6.
            if part.first?.isNumber == true, words.count == 1, ["GPT", "GLM"].contains(words[0]) {
                words[0] += "-" + word(part)
            } else {
                words.append(word(part))
            }
        }
        guard !words.isEmpty else { return name }
        return words.joined(separator: " ") + (parts.count > 1 ? " (\(parts[1]))" : "")
    }

    /// Hermes' id, unless it is all the name says already.
    static func detail(id: String, title: String) -> String? { id.isEmpty || id == title ? nil : id }

    private static let known = [
        "gpt": "GPT", "glm": "GLM", "oss": "OSS", "ai": "AI", "vl": "VL", "deepseek": "DeepSeek", "chatgpt": "ChatGPT",
        "minimax": "MiniMax", "openai": "OpenAI"
    ]

    private static func word(_ part: String) -> String {
        if let known = known[part.lowercased()] { return known }
        // OpenAI's o3 and o4; sizes such as 70b, but 4o.
        if part.first == "o", part.dropFirst().first?.isNumber == true { return part }
        if part.first?.isNumber == true { return part.hasSuffix("o") ? part : part.uppercased() }
        return part.prefix(1).uppercased() + part.dropFirst()
    }

    /// The day a version came out: 20251101, or 2025-11-01.
    private static func withoutDate(_ parts: [String]) -> [String] {
        func isYear(_ part: String) -> Bool { part.count == 4 && part.hasPrefix("20") && part.allSatisfy(\.isNumber) }
        func isPair(_ part: String) -> Bool { part.count == 2 && part.allSatisfy(\.isNumber) }
        var kept: [String] = []
        var index = 0
        while index < parts.count {
            let part = parts[index]
            if index > 0, part.count == 8, part.hasPrefix("20"), part.allSatisfy(\.isNumber) {
                index += 1
            } else if index > 0, isYear(part), index + 2 < parts.count, isPair(parts[index + 1]), isPair(parts[index + 2]) {
                index += 3
            } else {
                kept.append(part)
                index += 1
            }
        }
        return kept
    }
}

/// A model's name over its id.
struct QuietModelTitle: View {
    let id: String
    var label: String?
    /// Whose it is, where that isn't said beside it.
    var provider: String?

    var body: some View {
        let title = QuietModelName.title(ModelInfo(id: id, label: label, reasoningCapable: false))
        let detail = [provider, QuietModelName.detail(id: id, title: title)].compactMap(\.self).filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.body)
            if !detail.isEmpty {
                Text(verbatim: detail.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
    }
}
