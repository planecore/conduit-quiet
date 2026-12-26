import SwiftUI
import UIKit

/// A link in a message reads as the words around it, over a dotted line.
enum QuietLinkStyle {
    static let line = Text.LineStyle(pattern: .dot, color: .secondary)

    /// The same, for words SwiftUI draws.
    static func styled(_ text: AttributedString) -> AttributedString {
        var text = text
        for run in text.runs where run.link != nil {
            text[run.range].swiftUI.underlineStyle = line
            text[run.range].swiftUI.foregroundColor = QuietTheme.textPrimary
        }
        return text
    }

    /// The words' color in place of the system's blue; a color picked for a
    /// surface, such as white, stays.
    static func color(_ color: UIColor) -> UIColor {
        QuietPreference.isOn && color == .link ? .label : color
    }

    /// Nil in Conduit's own interface.
    static func attributes(_ linkColor: UIColor) -> [NSAttributedString.Key: Any]? {
        guard QuietPreference.isOn else { return nil }
        let color = color(linkColor)
        return [
            .foregroundColor: color,
            .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue,
            .underlineColor: color.withAlphaComponent(0.6),
        ]
    }
}
