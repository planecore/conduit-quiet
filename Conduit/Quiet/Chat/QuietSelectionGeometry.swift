import UIKit

/// Where a selection dragged across a message starts and ends, asked of the
/// text view itself. Asking its `layoutManager` moves the view to TextKit 1,
/// which lays right-to-left lists out another way, under the pointer.
@MainActor
enum QuietSelectionGeometry {
    /// The place between two characters nearest `point`; nil to ask Conduit.
    static func offset(at point: CGPoint, in textView: UITextView) -> Int? {
        guard QuietPreference.isOn, textView.textLayoutManager != nil,
              let position = textView.closestPosition(to: point) else { return nil }
        return textView.offset(from: textView.beginningOfDocument, to: position)
    }

    /// The caret after `offset` characters, in the view's own space.
    static func caret(at offset: Int, in textView: UITextView) -> CGRect? {
        guard QuietPreference.isOn, textView.textLayoutManager != nil,
              let position = textView.position(from: textView.beginningOfDocument, offset: offset) else { return nil }
        var caret = textView.caretRect(for: position)
        // At a wrapped line's end the caret may show on the next one: it belongs
        // beside the last character it takes in.
        if offset > 0, let before = textView.position(from: position, offset: -1),
           let range = textView.textRange(from: before, to: position), textView.text(in: range) != "\n" {
            let last = textView.firstRect(for: range)
            if last.height > 0, caret.midY > last.maxY {
                let isRightToLeft = textView.baseWritingDirection(for: before, in: .forward) == .rightToLeft
                caret = CGRect(x: isRightToLeft ? last.minX : last.maxX, y: last.minY, width: 2, height: last.height)
            }
        }
        guard !caret.isNull, !caret.isInfinite else { return nil }
        caret.size.width = 2
        return caret
    }
}
