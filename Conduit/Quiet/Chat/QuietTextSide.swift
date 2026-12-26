import UIKit

/// Puts each paragraph on the side it reads from. Left to itself, a
/// right-to-left one keeps its indents on the left, so every level of a list
/// starts at the same place.
enum QuietTextSide {
    static func settle(_ text: NSMutableAttributedString) {
        let words = text.string as NSString
        words.enumerateSubstrings(in: NSRange(location: 0, length: words.length), options: [.byParagraphs]) { paragraph, _, range, _ in
            guard range.length > 0, let paragraph, QuietTextDirection.isRightToLeft(paragraph) == true else { return }
            text.enumerateAttribute(.paragraphStyle, in: range) { value, part, _ in
                let style = value as? NSParagraphStyle ?? .default
                guard style.alignment == .natural, style.baseWritingDirection == .natural,
                      let sided = style.mutableCopy() as? NSMutableParagraphStyle else { return }
                sided.baseWritingDirection = .rightToLeft
                sided.alignment = .right
                // From the right a tab is measured from the line's start,
                // not from the edge.
                let start = style.firstLineHeadIndent
                sided.tabStops = style.tabStops.map {
                    $0.location > start ? NSTextTab(textAlignment: $0.alignment, location: $0.location - start, options: $0.options) : $0
                }
                text.addAttribute(.paragraphStyle, value: sided, range: part)
            }
        }
    }
}
