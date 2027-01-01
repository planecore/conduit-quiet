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

/// A picture let go over the field comes with its file's name; one copied
/// from a page comes with none. Both were called "pasted-image".
enum QuietDroppedName {
    /// `given` with the extension `standIn` has, or `standIn` without one.
    static func name(_ given: String?, standingIn standIn: String) -> String {
        guard let given = given?.trimmingCharacters(in: .whitespacesAndNewlines), !given.isEmpty,
              !given.contains("/") else { return standIn }
        let wanted = (standIn as NSString).pathExtension
        let has = (given as NSString).pathExtension
        if wanted.isEmpty || has.caseInsensitiveCompare(wanted) == .orderedSame { return given }
        // "photo.heic" that was turned into a PNG on the way is "photo.png".
        let stem = UTTypeNames.isPictureExtension(has) ? (given as NSString).deletingPathExtension : given
        return stem + "." + wanted
    }
}

private enum UTTypeNames {
    static func isPictureExtension(_ ext: String) -> Bool {
        ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp"].contains(ext.lowercased())
    }
}
