import UIKit

/// Which taps on a chat's rows put the keyboard away. Where a row's words
/// can be selected (an open Duo) their text view takes the tap, so the row
/// never heard it and the keyboard stayed. Those taps alone are heard here:
/// a field in a row, its buttons, its menus and its links keep their own,
/// and the keyboard with them. A question's field lost the keyboard to the
/// second tap in it, the one that moves the cursor.
@MainActor
enum QuietRowTap {
    static func isOnWords(_ touched: UIView?) -> Bool {
        var view = touched
        while let here = view {
            if here is UIControl { return false }
            if let text = here as? UITextView {
                // A selection's handles and menu are its own, and it has the focus already.
                return !text.isEditable && !(text.isFirstResponder && text.selectedRange.length > 0)
            }
            if here is UICollectionView { return false }
            view = here.superview
        }
        return false
    }

    /// Whether a row may be pressed at `y` of the list's `height`: not under
    /// the bars, nor in the gaps round the message field and the tabs. The
    /// rows show there, but blurred: Allow under the tabs took a press
    /// nobody could have meant.
    static func isInTheOpen(y: CGFloat, height: CGFloat, top: CGFloat, bottom: CGFloat) -> Bool {
        y >= top && y <= height - bottom
    }
}
