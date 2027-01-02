import SwiftUI

/// Which way a text reads, by its first letter with a direction of its own.
/// Hebrew titles stand on their own side in an English interface, as they do
/// in the chat.
enum QuietTextDirection {
    static func isRightToLeft(_ text: String) -> Bool? {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            default: return false
            }
        }
        return nil
    }
}

private struct QuietNaturalSide: ViewModifier {
    let text: String
    let title: String?
    @Environment(\.layoutDirection) private var layoutDirection

    private func direction(of words: String) -> LayoutDirection {
        QuietTextDirection.isRightToLeft(words).map { $0 ? .rightToLeft : .leftToRight } ?? layoutDirection
    }

    func body(content: Content) -> some View {
        let own = direction(of: text)
        let side = title.map(direction) ?? own
        return content
            .multilineTextAlignment(own == side ? .leading : .trailing)
            .frame(maxWidth: .infinity, alignment: own == side ? .leading : .trailing)
            .environment(\.layoutDirection, own)
    }
}

/// A job's report folded to its first words, on the side they read from, as
/// it is once it's open.
struct QuietReportSide: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        if QuietPreference.isOn { content.quietNaturalSide(of: text) } else { content }
    }
}

extension View {
    /// Fills the width with `text`'s view on the side the text reads from.
    /// Under a title of another direction it keeps to the title's side.
    func quietNaturalSide(of text: String, under title: String? = nil) -> some View {
        modifier(QuietNaturalSide(text: text, title: title))
    }
}
