import Foundation

/// A job's name as words. Hermes and the bots name jobs as files are named
/// ("evening-news-digest", "pocket-device-0a1b2c3d4e5f678 · Jan 5 10:00"):
/// a list of them read as a folder listing. A name already written as words
/// is left as it is.
enum QuietJobName {
    static func readable(_ name: String) -> String {
        // What follows " · " is a time, already words.
        let parts = name.components(separatedBy: " · ")
        guard let head = parts.first, isSlug(head) else { return name }
        let words = head.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init).filter { !isMachineID($0) }
        guard let first = words.first else { return name }
        let sentence = ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
        return ([sentence] + parts.dropFirst()).joined(separator: " · ")
    }

    /// One run of letters, digits, hyphens and underscores, with a hyphen or underscore in it.
    static func isSlug(_ text: String) -> Bool {
        guard !text.isEmpty, text.contains(where: { $0 == "-" || $0 == "_" }) else { return false }
        return text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    /// A device's or a run's id: eight or more hex digits, letters and
    /// numbers among them. Numbers alone are a date: without it the reports
    /// of two days had one name.
    static func isMachineID(_ word: String) -> Bool {
        word.count >= 8 && word.allSatisfy(\.isHexDigit) && word.contains(where: \.isNumber) && word.contains(where: \.isLetter)
    }
}
