import Foundation

/// A person an email goes to or comes from. `address` is as it is sent: its
/// domain in ASCII, so a look-alike letter shows as the `xn--` it really is.
struct QuietMailAddress: Codable, Hashable {
    var name = ""
    var address: String

    /// `mei@example.com`, `Mei Lin <mei@example.com>` or `"Lin, Mei" <…>`, and
    /// nothing looser: what can't be read whole isn't an address. A quote
    /// inside a name is one of its letters, as in the Hebrew for Dr. or Ltd.
    init?(_ text: String) {
        // Never cleaned: a line break here is someone writing their own headers.
        guard !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.last == ">", let open = text.lastIndex(of: "<") {
            var name = text[..<open].trimmingCharacters(in: .whitespaces)
            if name.wholeMatch(of: /"(?:[^"\\]|\\.)*"/) != nil {
                name = name.dropFirst().dropLast().replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            } else if name.contains(where: { "<>,;".contains($0) }) {
                return nil
            }
            self.init(name: name, address: String(text[text.index(after: open)...].dropLast()))
        } else {
            self.init(name: "", address: text)
        }
    }

    init?(name: String, address: String) {
        guard let address = Self.sendable(address) else { return nil }
        let name = QuietMailText.visible(name).text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.contains(where: \.isNewline), name.count <= 200 else { return nil }
        self.name = name == address ? "" : name
        self.address = address
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = Self(
            name: try values.decodeIfPresent(String.self, forKey: .name) ?? "", address: try values.decode(String.self, forKey: .address)
        ) else {
            throw DecodingError.dataCorruptedError(forKey: .address, in: values, debugDescription: "not an address")
        }
        self = value
    }

    /// Several, split at the commas that aren't inside a name; nil when any
    /// of them can't be read, so none is dropped quietly.
    static func list(_ text: String) -> [QuietMailAddress]? {
        var parts = [""], quoted = false, escaped = false, inside = false
        for character in text {
            let isFirst = parts[parts.count - 1].allSatisfy(\.isWhitespace)
            if escaped { escaped = false } else if character == "\\", quoted { escaped = true } else if character == "\"", quoted || isFirst { quoted.toggle() } else if !quoted {
                if character == "<" { inside = true } else if character == ">" { inside = false }
                if !inside, ",;\n".contains(character) || character.isNewline { parts.append(""); continue }
            }
            parts[parts.count - 1].append(character)
        }
        var found: [QuietMailAddress] = []
        for part in parts where !part.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let address = QuietMailAddress(part) else { return nil }
            if !found.contains(where: { $0.isSame(address) }) { found.append(address) }
        }
        return found
    }

    /// How it reads in a field that can be parsed again.
    var typed: String {
        guard !name.isEmpty else { return address }
        guard name.first == "\"" || name.contains(where: { "<>,;\\".contains($0) }) else { return "\(name) <\(address)>" }
        return "\"\(name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" <\(address)>"
    }

    var mailbox: Substring { address[..<(address.lastIndex(of: "@") ?? address.endIndex)] }
    var domain: Substring { address[(address.lastIndex(of: "@").map(address.index(after:)) ?? address.endIndex)...] }
    /// Two spellings of one inbox, as every server people use sees it.
    func isSame(_ other: QuietMailAddress) -> Bool { address.caseInsensitiveCompare(other.address) == .orderedSame }
    var key: String { address.lowercased() }
    var isASCII: Bool { address.utf8.count == address.unicodeScalars.count }

    private static func sendable(_ text: String) -> String? {
        guard text.utf8.count <= 254, let at = text.lastIndex(of: "@") else { return nil }
        let mailbox = text[..<at]
        guard !mailbox.isEmpty, mailbox.utf8.count <= 64, mailbox.first != ".", mailbox.last != ".", !mailbox.contains("..") else { return nil }
        // RFC 5322's atext, and letters of other alphabets (RFC 6531).
        guard mailbox.unicodeScalars.allSatisfy({ scalar in
            scalar.isASCII
                ? CharacterSet.alphanumerics.contains(scalar) || "!#$%&'*+-/=?^_`{|}~.".unicodeScalars.contains(scalar)
                : scalar.properties.isAlphabetic || scalar.properties.numericType != nil
                    || [.nonspacingMark, .spacingMark].contains(scalar.properties.generalCategory)
        }) else { return nil }
        guard let domain = asciiDomain(String(text[text.index(after: at)...])) else { return nil }
        return "\(mailbox)@\(domain)"
    }

    private static func asciiDomain(_ text: String) -> String? {
        guard !text.isEmpty, !text.contains(where: { "/:?#[]@%\\ ".contains($0) }) else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = text
        guard let host = parts.encodedHost?.lowercased(), host.utf8.count <= 253 else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D }
        }), labels.last?.contains(where: \.isLetter) == true else { return nil }
        return host
    }
}

/// What about a recipient is worth a second look before Send.
enum QuietMailWarning: Hashable {
    /// The name reads like another address or site: `mei@example.com <x@other.example>`.
    case nameIsAnother
    /// The domain is written in another alphabet, which can look like a known one.
    case foreignDomain(String)
    /// So is the part before the @.
    case foreignMailbox
    /// The draft answers an email this person wasn't on.
    case notOnIt
    /// The email's writer asks for answers at an address that isn't the one they wrote from.
    case answersElsewhere
    /// Nothing was sent there from this app before.
    case firstTime

    static func of(_ person: QuietMailAddress, known: Set<String>, answering answered: QuietMailAnswered? = nil) -> [QuietMailWarning] {
        var found = [answered?.warning(for: person)].compactMap { $0 }
        if namesAnother(person) { found.append(.nameIsAnother) }
        if person.domain.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }) {
            found.append(.foreignDomain(QuietPunycode.readable(String(person.domain))))
        }
        if !person.isASCII { found.append(.foreignMailbox) }
        if !known.contains(person.key) { found.append(.firstTime) }
        return found
    }

    private static func namesAnother(_ person: QuietMailAddress) -> Bool {
        let name = person.name.lowercased().folding(options: [.widthInsensitive, .diacriticInsensitive], locale: nil)
        if name.contains("@") { return !name.contains(person.key) }
        // `paypal.com`, not `J. Smith` or `Mei, Ph.D.`
        for word in name.split(whereSeparator: { " ,()<>\"'".contains($0) }) where word.contains(".") {
            let labels = word.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), let last = labels.last, last.count >= 2,
                  labels[labels.count - 2].count >= 2, last.allSatisfy(\.isLetter) else { continue }
            if !("." + person.domain).hasSuffix("." + word), word != person.mailbox.lowercased() { return true }
        }
        return false
    }
}

/// `xn--` labels as the letters they stand for (RFC 3492), to show beside
/// the real address, never to send.
enum QuietPunycode {
    static func readable(_ domain: String) -> String {
        domain.split(separator: ".", omittingEmptySubsequences: false).map { label in
            label.hasPrefix("xn--") ? decode(String(label.dropFirst(4))) ?? String(label) : String(label)
        }.joined(separator: ".")
    }

    private static func decode(_ text: String) -> String? {
        var output: [UnicodeScalar] = [], input = Substring(text)
        if let split = text.lastIndex(of: "-") {
            output = Array(text[..<split].unicodeScalars)
            input = text[text.index(after: split)...]
        }
        var n = 128, i = 0, bias = 72, rest = Array(input.utf8)[...]
        while !rest.isEmpty {
            let before = i
            var weight = 1, k = 36
            while true {
                guard let byte = rest.popFirst() else { return nil }
                let digit: Int
                switch byte {
                case 0x61...0x7A: digit = Int(byte) - 0x61
                case 0x30...0x39: digit = Int(byte) - 0x30 + 26
                default: return nil
                }
                let (add, over) = digit.multipliedReportingOverflow(by: weight)
                guard !over, i + add < 0x7FFF_FFFF else { return nil }
                i += add
                let threshold = k <= bias ? 1 : min(26, k - bias)
                if digit < threshold { break }
                weight *= 36 - threshold
                guard weight < 0x7FFF_FFFF else { return nil }
                k += 36
            }
            let count = output.count + 1
            var delta = before == 0 ? (i - before) / 700 : (i - before) / 2
            delta += delta / count
            var steps = 0
            while delta > 455 { delta /= 35; steps += 36 }
            bias = steps + 36 * delta / (delta + 38)
            n += i / count
            i %= count
            guard let scalar = UnicodeScalar(n), count <= 63 else { return nil }
            output.insert(scalar, at: i)
            i += 1
        }
        return String(String.UnicodeScalarView(output))
    }
}

/// Text from a draft with nothing in it that can't be seen.
enum QuietMailText {
    /// Drops what changes how text reads without showing: bidi overrides and
    /// isolates, zero-width spaces, tag letters, control characters. What
    /// languages need stays: the left-to-right and right-to-left marks, the
    /// joiner and non-joiner beside letters or emoji.
    static func visible(_ text: String) -> (text: String, hidden: Int) {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var kept = String.UnicodeScalarView(), hidden = 0
        let scalars = Array(text.unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            if scalar == "\n" || scalar == "\t" || scalar == "\u{200E}" || scalar == "\u{200F}" || scalar == "\u{061C}" {
                kept.append(scalar)
                continue
            }
            if scalar == "\u{2028}" || scalar == "\u{2029}" { kept.append("\n"); continue }
            if scalar == "\u{200D}" || scalar == "\u{200C}" {
                let joins = index > 0 && index + 1 < scalars.count && isJoined(scalars[index - 1]) && isJoined(scalars[index + 1])
                if joins { kept.append(scalar) } else { hidden += 1 }
                continue
            }
            if isFlagTag(index, scalars) { kept.append(scalar); continue }
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned: hidden += 1
            default:
                // Blank letters that pass for spaces.
                if ["\u{115F}", "\u{1160}", "\u{3164}", "\u{FFA0}", "\u{2800}", "\u{034F}"].contains(scalar) { hidden += 1 } else { kept.append(scalar) }
            }
        }
        return (String(kept), hidden)
    }

    private static func isJoined(_ scalar: UnicodeScalar) -> Bool {
        !scalar.isASCII && (scalar.properties.isAlphabetic || scalar.properties.isEmoji || scalar == "\u{FE0F}"
            || scalar.properties.isEmojiModifier || scalar.properties.generalCategory == .nonspacingMark)
    }

    /// The tag letters of England's, Scotland's and Wales' flags.
    private static func isFlagTag(_ index: Int, _ scalars: [UnicodeScalar]) -> Bool {
        guard (0xE0020...0xE007F).contains(scalars[index].value) else { return false }
        var start = index
        while start > 0, index - start < 7, (0xE0020...0xE007F).contains(scalars[start - 1].value) { start -= 1 }
        guard start > 0, scalars[start - 1].value == 0x1F3F4 else { return false }
        var end = start, letters = ""
        while end < scalars.count, end - start < 7, (0xE0020...0xE007F).contains(scalars[end].value) {
            if scalars[end].value == 0xE007F { return ["gbeng", "gbsct", "gbwls"].contains(letters) && index <= end }
            letters.unicodeScalars.append(UnicodeScalar(UInt8(scalars[end].value - 0xE0000)))
            end += 1
        }
        return false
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
