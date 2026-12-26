import UIKit

/// Starts each nested marker right where its parent's words start, whatever
/// the parent's own marker: under the first letter, on the side it reads from.
enum QuietListIndent {
    /// How deep the item stands, on its marker.
    static let depth = NSAttributedString.Key("QuietListDepth")

    private struct Item {
        let paragraph: NSRange
        let depth: Int
        let markerWidth: CGFloat
    }

    static func align(_ text: NSMutableAttributedString) {
        let items = items(in: text)
        guard items.contains(where: { $0.depth > 0 }) else { return }
        // Where the words of the latest item at each depth start.
        var starts: [Int: CGFloat] = [:]
        for (index, item) in items.enumerated() {
            if index > 0, NSMaxRange(items[index - 1].paragraph) != item.paragraph.location { starts = [:] }
            starts = starts.filter { $0.key <= item.depth }
            guard let style = text.attribute(.paragraphStyle, at: item.paragraph.location, effectiveRange: nil) as? NSParagraphStyle else { continue }
            guard item.depth > 0, let parent = starts.filter({ $0.key < item.depth }).max(by: { $0.key < $1.key })?.value else {
                starts[item.depth] = style.headIndent
                continue
            }
            // Numbers of one list keep their words in line: "9." and "10.".
            let words = parent + widest(from: index, in: items) + MarkdownProseRun.Spacing.listMarkerToText
            let moved = style.mutableCopy() as! NSMutableParagraphStyle
            moved.firstLineHeadIndent = parent
            moved.headIndent = words
            moved.tabStops = [NSTextTab(textAlignment: .natural, location: words, options: [:])]
            moved.defaultTabInterval = words
            text.addAttribute(.paragraphStyle, value: moved, range: item.paragraph)
            starts[item.depth] = words
        }
    }

    /// The widest marker of the list the item at `index` belongs to: its
    /// neighbours at the same depth, with only deeper ones between them.
    private static func widest(from index: Int, in items: [Item]) -> CGFloat {
        let depth = items[index].depth
        let after = items[index...].prefix { $0.depth >= depth }
        let before = items[..<index].reversed().prefix { $0.depth >= depth }
        return (Array(after) + Array(before)).filter { $0.depth == depth }.map(\.markerWidth).max() ?? items[index].markerWidth
    }

    private static func items(in text: NSAttributedString) -> [Item] {
        var items: [Item] = []
        text.enumerateAttribute(depth, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let depth = value as? Int else { return }
            let words = text.string as NSString
            var paragraph = words.paragraphRange(for: range)
            // The lines written under it, up to the next marker.
            while NSMaxRange(paragraph) < text.length, text.attribute(Self.depth, at: NSMaxRange(paragraph), effectiveRange: nil) == nil,
                  let style = text.attribute(.paragraphStyle, at: NSMaxRange(paragraph), effectiveRange: nil) as? NSParagraphStyle, style.headIndent > 0 {
                paragraph.length += words.paragraphRange(for: NSRange(location: NSMaxRange(paragraph), length: 0)).length
            }
            items.append(Item(
                paragraph: paragraph,
                depth: depth,
                markerWidth: ceil(text.attributedSubstring(from: range).size().width)
            ))
        }
        return items
    }
}
