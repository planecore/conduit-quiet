import SwiftUI

/// How Quiet draws what a fence holds. Bots put more than code in one: a
/// message to copy, a list, a letter. Drawn as code, such words ran off the
/// block's edge on one line each, a right-to-left one started at the far
/// end of the widest line, out of sight, and the digits in it were colored
/// as numbers in a program.
enum QuietCodeLook {
    /// No language named on the fence: nothing to color by.
    static func isUnnamed(_ normalizedLanguage: String) -> Bool { normalizedLanguage == "plain" }

    /// Words to read, not a program: an unnamed fence with right-to-left
    /// writing in it. Its lines wrap, each on the side it reads from.
    static func isProse(_ source: String, normalizedLanguage: String) -> Bool {
        guard isUnnamed(normalizedLanguage) else { return false }
        return source.split(whereSeparator: \.isNewline).contains { QuietTextDirection.isRightToLeft(String($0)) == true }
    }
}

/// Shows a sideways scroller for a moment as its block comes on screen, so
/// a line that runs past the edge is seen to go on.
struct QuietFlashesScroller: ViewModifier {
    func body(content: Content) -> some View {
        if QuietPreference.isOn {
            content.scrollIndicatorsFlash(onAppear: true)
        } else {
            content
        }
    }
}
