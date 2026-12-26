import Foundation

/// Bullets under a numbered item, written without the indent Markdown asks
/// for ("1. Design:", then "- Colors"), as models often write them. Markdown
/// reads two lists side by side; a reader sees one inside the other.
struct QuietFlushSubList {
    /// The indent of the numbered list the bullets belong to.
    private var parent: Int?

    /// How deep the bullets at `index` stand.
    mutating func depth(_ written: Int, indent: Int, after previous: MarkdownBlock?, at index: Int, in lines: [String]) -> Int {
        guard QuietPreference.isOn else { return written }
        if previous?.listDepth == nil { parent = nil }
        if parent == nil, case .orderedList(let items, let start, let depth)? = previous, depth == written {
            let isTouching = index > 0 && !Self.isBlank(lines[index - 1])
            if isTouching || Self.introduces(items.last) || Self.goesOn(to: start + items.count, from: index, in: lines) {
                parent = indent
            }
        }
        return parent == nil ? written : written + 1
    }

    /// How deep the numbered list at `indent` stands: back at its own level,
    /// or somewhere under those bullets.
    mutating func numberedDepth(_ written: Int, indent: Int, after previous: MarkdownBlock?) -> Int {
        if previous?.listDepth == nil { parent = nil }
        guard let parent else { return written }
        if indent < parent + 2 {
            self.parent = nil
            return written
        }
        return written + 1
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    /// "**Design:**" leads into what comes under it.
    private static func introduces(_ item: String?) -> Bool {
        item?.trimmingCharacters(in: CharacterSet(charactersIn: "*_ ")).hasSuffix(":") == true
    }

    /// Whether the numbers go on after the bullets.
    private static func goesOn(to number: Int, from index: Int, in lines: [String]) -> Bool {
        for line in lines[index...] where !isBlank(line) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if MarkdownParser.orderedItem(trimmed) != nil, MarkdownParser.listIndent(line) < 2 {
                return MarkdownParser.orderedNumber(trimmed) == number
            }
            if MarkdownParser.unorderedItem(trimmed) == nil, MarkdownParser.listIndent(line) < 2 { return false }
        }
        return false
    }
}
