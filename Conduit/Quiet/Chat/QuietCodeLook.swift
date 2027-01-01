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

/// A reply that is still being written can end in a table's first line, or
/// in that and a piece of the rule under it. Drawn then, it showed as the
/// words `| Route | Distance |` for a moment and turned into a table. The
/// lines wait out of sight until they are a table, or are more than a
/// table's start could be.
enum QuietStreamedTable {
    static func withoutUnfinishedHead(_ source: String) -> String {
        guard source.contains("|") else { return source }
        var lines = source.components(separatedBy: "\n")
        func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).isEmpty }
        func opensTable(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).hasPrefix("|") }
        // The line being written may not have begun.
        var end = lines.count
        while end > 0, isBlank(lines[end - 1]) { end -= 1 }
        // One blank line at most: after more, the line was no table's start.
        guard lines.count - end <= 1 else { return source }
        // The lines at the end that could be a table's start.
        var start = end
        while start > 0, opensTable(lines[start - 1]) { start -= 1 }
        let run = end - start
        guard run == 1 || run == 2 else { return source }
        // The rule is there: a table.
        if TranscriptDirectives.isTableHeader(Array(lines[..<end]), at: start) { return source }
        // Two lines with a second that is no rule's beginning: words.
        if run == 2, lines[start + 1].contains(where: { !"|-: \t".contains($0) }) { return source }
        // In a fence the lines are the fence's own.
        let fences = lines[..<start].filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.count
        guard fences % 2 == 0 else { return source }
        lines.removeSubrange(start...)
        return lines.joined(separator: "\n")
    }
}

/// Where a table's Copy button stands while a pointer is over the table.
/// Upstream puts it on the table's top corner, over the last heading
/// ("Hours" read "H"). With room in the column it stands just past the
/// corner instead.
enum QuietTableCopy {
    /// The button, with its padding.
    static let room: CGFloat = 40

    /// The width of the frame whose trailing edge the button is laid against.
    static func width(table: CGFloat, column: CGFloat, isQuiet: Bool = QuietPreference.isOn) -> CGFloat {
        let drawn = min(table, column)
        return isQuiet && column - drawn >= room ? drawn + room : drawn
    }
}
