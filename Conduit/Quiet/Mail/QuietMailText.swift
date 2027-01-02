import Foundation

/// Text from a draft with nothing in it that can't be seen.
///
/// The plugin has the same lists and the same rule (drafts.py, `visible`), and
/// its tests/visible.json holds both to it: a change here is a change there.
/// This one is what counts, since the app sends what it shows.
enum QuietMailText {
    /// What a character is to `visible`.
    private struct Kinds: OptionSet {
        let rawValue: Int
        static let nothing = Kinds(rawValue: 1), sign = Kinds(rawValue: 1 << 1), emoji = Kinds(rawValue: 1 << 2), tone = Kinds(rawValue: 1 << 3)
        static let joined = Kinds(rawValue: 1 << 4), arabic = Kinds(rawValue: 1 << 5), mongolian = Kinds(rawValue: 1 << 6), han = Kinds(rawValue: 1 << 7)
        static let shaped = Kinds(rawValue: 1 << 8), right = Kinds(rawValue: 1 << 9), turn = Kinds(rawValue: 1 << 10), joiner = Kinds(rawValue: 1 << 11)
        static let selector = Kinds(rawValue: 1 << 12), letter = Kinds(rawValue: 1 << 13), mark = Kinds(rawValue: 1 << 14), blank = Kinds(rawValue: 1 << 15)
        /// None of these stands for itself.
        static let passing: Kinds = [.blank, .turn, .joiner, .selector, .nothing]

        static let ranges: [(Kinds, [ClosedRange<UInt32>])] = [
            // These draw nothing, wherever they are.
            (.nothing, [0x00AD...0x00AD, 0x034F...0x034F, 0x115F...0x1160, 0x17B4...0x17B5, 0x200B...0x200B, 0x202A...0x202E, 0x2060...0x206F,
                        0x2800...0x2800, 0x3164...0x3164, 0xFDD0...0xFDEF, 0xFEFF...0xFEFF, 0xFFA0...0xFFA0, 0xFFF0...0xFFFC, 0x13430...0x1345F,
                        0x16FE4...0x16FE4, 0x1BCA0...0x1BCA3, 0x1D159...0x1D159, 0x1D173...0x1D17A, 0xE0000...0xE0FFF]),
            // Signs of Arabic that Unicode counts as format characters.
            (.sign, [0x0600...0x0605, 0x06DD...0x06DD, 0x0890...0x0891, 0x08E2...0x08E2]),
            (.emoji, [0x00A9...0x00A9, 0x00AE...0x00AE, 0x203C...0x203C, 0x2049...0x2049, 0x2122...0x2122, 0x2139...0x2139, 0x2194...0x21AA,
                      0x231A...0x23FF, 0x24C2...0x24C2, 0x25AA...0x25FE, 0x2600...0x27BF, 0x2934...0x2935, 0x2B05...0x2B55, 0x3030...0x3030,
                      0x303D...0x303D, 0x3297...0x3299, 0x1F000...0x1F3FA, 0x1F400...0x1FAFF]),
            (.tone, [0x1F3FB...0x1F3FF]),
            // Alphabets whose letters look different beside a joiner.
            (.joined, [0x0600...0x08FF, 0x0900...0x0DFF, 0x1000...0x109F, 0x1780...0x18AF, 0x1A00...0x1CFF, 0xA840...0xABFF, 0xFB50...0xFDFF,
                       0xFE70...0xFEFC, 0x11000...0x11FFF, 0x1E900...0x1E95F]),
            (.arabic, [0x0600...0x08FF]),
            (.mongolian, [0x1820...0x18AA]),
            (.han, [0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFD]),
            // Signs with a second shape.
            (.shaped, [0x2200...0x22FF, 0x2A00...0x2AFF, 0x3001...0x3002, 0xFF01...0xFF1F]),
            (.right, [0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC, 0x10800...0x10FFF, 0x1E800...0x1EFFF]),
            (.turn, [0x061C...0x061C, 0x200E...0x200F]),
            (.joiner, [0x200C...0x200D]),
            (.selector, [0x180B...0x180F, 0xFE00...0xFE0F, 0xE0100...0xE01EF]),
        ]

        static func of(_ scalar: Unicode.Scalar) -> Kinds {
            let code = scalar.value
            var found: Kinds = code < 0xA0 ? [] : ranges.reduce(into: []) { found, next in
                if next.1.contains(where: { $0.contains(code) }) { found.insert(next.0) }
            }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: found.insert(.letter)
            case .nonspacingMark, .spacingMark, .enclosingMark: found.formUnion([.letter, .mark])
            case .spaceSeparator: found.insert(.blank)
            case .control:
                if scalar == "\t" { found.insert(.blank) } else if scalar != "\n" { found.insert(.nothing) }
            case .surrogate, .privateUse: found.insert(.nothing)
            case .format: if !found.contains(.sign) { found.insert(.nothing) }
            // One that is only newer than this system draws a box at least.
            default: break
            }
            if code & 0xFFFE == 0xFFFE { found.insert(.nothing) }
            return found
        }
    }

    private static let flags = ["gbeng", "gbsct", "gbwls"].map { flag in
        flag.unicodeScalars.map { Unicode.Scalar(0xE0000 + $0.value)! } + ["\u{E007F}"]
    }
    /// Rare shapes of a letter: enough for the names in an email, and no more.
    private static let mostShapes = 16, mostMarks = 8, mostBlanks = 40, mostLines = 10

    /// Only what shows, and how much else there was, so that what the person
    /// reads is all there is. What languages and emoji need stays, where it
    /// does something and once.
    static func visible(_ text: String) -> (text: String, hidden: Int) {
        var scalars: [Unicode.Scalar] = [], hidden = 0
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n" where scalars.last == "\r": scalars[scalars.count - 1] = "\n"
            case "\u{2028}", "\u{2029}":
                if scalars.last == "\r" { scalars[scalars.count - 1] = "\n" }
                scalars.append("\n")
            default:
                if scalars.last == "\r" { scalars[scalars.count - 1] = "\n" }
                scalars.append(scalar)
            }
        }
        if scalars.last == "\r" { scalars[scalars.count - 1] = "\n" }
        var known: [Unicode.Scalar: Kinds] = [:]
        // One thing taken out can leave its neighbor with nothing to do.
        // Whoever builds more than a few such steps loses all of them.
        for isLast in [false, false, false, true] {
            let kept = showing(scalars, strictly: isLast, &known)
            let more = scalars.count - kept.count
            scalars = kept
            hidden += more
            if more == 0 { break }
        }
        let (kept, more) = spaced(scalars, &known)
        var view = String.UnicodeScalarView()
        view.append(contentsOf: kept)
        return (String(view), hidden + more)
    }

    private static func kinds(_ scalar: Unicode.Scalar, _ known: inout [Unicode.Scalar: Kinds]) -> Kinds {
        if let found = known[scalar] { return found }
        let found = Kinds.of(scalar)
        known[scalar] = found
        return found
    }

    /// Strictly, nothing stays that only changes its neighbors.
    private static func showing(_ text: [Unicode.Scalar], strictly: Bool, _ known: inout [Unicode.Scalar: Kinds]) -> [Unicode.Scalar] {
        let all = text.map { kinds($0, &known) }
        let turnsMatter = all.contains { $0.isSuperset(of: [.right, .letter]) }
        // For each, the next that stands for itself; nil at a line's end.
        var following = [Int?](repeating: nil, count: text.count), next: Int?
        for index in text.indices.reversed() {
            following[index] = next
            if all[index].isDisjoint(with: .passing) { next = text[index] == "\n" ? nil : index }
        }

        var kept: [Unicode.Scalar] = [], beside: Kinds = []
        kept.reserveCapacity(text.count)
        // What the last that stands for itself was; nil at a line's start.
        var last: Kinds?, hasTurned = false, shapes = 0, marks = 0, flag = 0
        for (index, one) in text.enumerated() {
            let kinds = all[index], before = kept.last ?? "\n", after = index + 1 < text.count ? text[index + 1] : "\n"
            let beyond = index + 1 < text.count ? all[index + 1] : []
            var shows: Bool
            if flag > 0 {
                flag -= 1
                shows = true
            } else if one == "\u{1F3F4}", flags.contains(where: { text[(index + 1)...].starts(with: $0) }) {
                flag = 6
                shows = true
            } else if kinds.contains(.turn) {
                // Between letters, and where nothing is written from right to
                // left, it changes nothing.
                let far = following[index].map { all[$0] }
                shows = turnsMatter && !hasTurned && !strictly
                    && ([last, far].contains { $0?.contains(.letter) == false } || last == nil && far != nil)
                hasTurned = hasTurned || shows
            } else if kinds.contains(.joiner) {
                let isWide = one == "\u{200D}"
                let holdsEmoji = isWide && (!beside.isDisjoint(with: [.emoji, .tone]) || before == "\u{FE0F}") && beyond.contains(.emoji)
                let holdsLetters = beside.isSuperset(of: [.joined, .letter])
                    && (beyond.isSuperset(of: [.joined, .letter]) || isWide && beside.contains(.arabic) && !beyond.contains(.letter))
                shows = !strictly && (holdsEmoji || holdsLetters)
            } else if kinds.contains(.selector) {
                if strictly {
                    shows = false
                } else if one == "\u{FE0E}" || one == "\u{FE0F}" {
                    shows = "0123456789#*".unicodeScalars.contains(before) ? after == "\u{20E3}" : beside.contains(.emoji)
                } else if one.value < 0x1900 {
                    shows = beside.contains(.mongolian) && (one != "\u{180E}" || beyond.contains(.mongolian))
                } else {
                    shows = shapes < mostShapes && (beside.contains(.han) && (one.value <= 0xFE02 || (0xE0100...0xE011F).contains(one.value))
                        || one == "\u{FE00}" && beside.contains(.shaped))
                    if shows { shapes += 1 }
                }
            } else if kinds.contains(.mark), !kinds.contains(.nothing) {
                marks += 1
                // The same point twice is drawn over itself.
                shows = marks <= mostMarks && !(one == before && one.properties.canonicalCombiningClass != .notReordered)
            } else {
                shows = !kinds.contains(.nothing)
                if shows { marks = 0 }
            }
            guard shows else { continue }
            kept.append(one)
            beside = kinds
            if kinds.isDisjoint(with: .passing) {
                last = one == "\n" ? nil : kinds
                hasTurned = false
            }
        }
        return kept
    }

    /// Blanks as they look: none at the end of a line, and one kind of them
    /// in a row.
    private static func spaced(_ text: [Unicode.Scalar], _ known: inout [Unicode.Scalar: Kinds]) -> ([Unicode.Scalar], hidden: Int) {
        var kept: [Unicode.Scalar] = [], hidden = 0, start = 0
        // A blank or two too many is how people write.
        func count(_ more: Int) { if more > 3 { hidden += more } }
        kept.reserveCapacity(text.count)
        while start < text.count {
            var end = start
            while end < text.count, kinds(text[end], &known).contains(.blank) { end += 1 }
            guard end > start else {
                kept.append(text[start])
                start += 1
                continue
            }
            let own: Set<Unicode.Scalar> = ["\t", "\u{00A0}", "\u{202F}", "\u{3000}"]
            let blanks = text[start..<end].map { own.contains($0) ? $0 : " " }
            let before = start > 0 ? text[start - 1] : "\n", after = end < text.count ? text[end] : "\n"
            var left: [Unicode.Scalar] = []
            if after != "\n" {
                if blanks.count > 1 {
                    let kind = ["\t", "\u{3000}"].first { blanks.contains($0) } ?? " "
                    left = Array(repeating: kind, count: min(mostBlanks, kind == " " ? blanks.count : blanks.filter { $0 == kind }.count))
                } else if blanks == ["\u{00A0}"] || blanks == ["\u{202F}"] {
                    // What holds a number to its unit, and French to its signs.
                    left = [before, after].contains { $0 != "\n" && !kinds($0, &known).contains(.letter) } ? blanks : [" "]
                } else {
                    left = blanks
                }
            }
            count(blanks.count - left.count)
            kept += left
            start = end
        }

        var fewer: [Unicode.Scalar] = [], lines = 0
        for one in kept {
            lines = one == "\n" ? lines + 1 : 0
            if lines <= mostLines { fewer.append(one) }
        }
        let first = fewer.firstIndex { $0 != "\n" } ?? fewer.endIndex
        fewer = Array(fewer[first...])
        while fewer.last == "\n" { fewer.removeLast() }
        count(kept.count - fewer.count)
        return (fewer, hidden)
    }

    /// A long empty stretch with more text under it, which hides that text.
    static func hasLongGap(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).range(of: "(\\n[ \\t\\p{Zs}]*){8,}|[ \\t\\p{Zs}]{40,}", options: .regularExpression) != nil
    }

    static func isRightToLeft(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: scalar.properties.isAlphabetic
        default: false
        }
    }

    static func hasRightToLeft(_ text: String) -> Bool { text.unicodeScalars.contains(where: isRightToLeft) }
}
