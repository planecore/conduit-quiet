import Foundation

/// Puts a sent email in the account's Sent folder (RFC 3501), and proves the
/// sign-in for Check connection. It reads no mail.
final class QuietMailIMAP {
    private struct Answer {
        var isOK: Bool
        var words: String
        /// The untagged lines before it, with their literals in place.
        var lines: [String]
    }

    private let wire: QuietMailWire
    private var tag = 0

    /// Signed in with the first of `usernames` the server takes: Apple's own
    /// pages say the name before the @ works for most, and the address for the rest.
    private(set) var username = ""

    init(_ server: QuietMailServer, usernames: [String], password: String, anchors: [SecCertificate] = []) async throws {
        wire = QuietMailWire(server, anchors: anchors)
        do {
            try await wire.open()
            guard Self.text(try await wire.line()).uppercased().hasPrefix("* OK") else { throw QuietMailFailure.dropped }
            var refused = ""
            for name in usernames {
                let answer = try await ask([.text("LOGIN "), .string(name), .text(" "), .string(password)])
                if answer.isOK { username = name; return }
                refused = answer.words
            }
            throw QuietMailFailure.wrongPassword(server: refused)
        } catch {
            wire.close()
            throw error
        }
    }

    /// True when it is there: put there now, or by the server itself on
    /// sending, which its Message-ID shows.
    func saveSent(_ message: Data, messageID: String, date: Date) async throws {
        let folder = try await sentFolder()
        if try await ask([.text("SELECT "), .string(folder)]).isOK {
            let found = try await ask([.text("UID SEARCH HEADER Message-ID "), .string(messageID)])
            if found.isOK, found.lines.contains(where: { $0.range(of: "^\\* SEARCH .*\\d", options: [.regularExpression, .caseInsensitive]) != nil }) { return }
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "dd-MMM-yyyy HH:mm:ss Z"
        let answer = try await ask([
            .text("APPEND "), .string(folder), .text(" (\\Seen) \"\(format.string(from: date))\" "), .literal(message),
        ])
        guard answer.isOK else {
            throw answer.words.range(of: "quota", options: .caseInsensitive) != nil
                ? QuietMailFailure.overLimit(server: answer.words) : QuietMailFailure.refused(server: answer.words)
        }
    }

    func close() async {
        _ = try? await ask([.text("LOGOUT")])
        wire.close()
    }

    /// The one the server marks as Sent, else the one of Apple's name, else Sent.
    private func sentFolder() async throws -> String {
        let folders = try await ask([.text("LIST \"\" \"*\"")]).lines.compactMap(Self.folder)
        return folders.first { $0.isSent }?.name
            ?? folders.first { $0.name.caseInsensitiveCompare("Sent Messages") == .orderedSame }?.name
            ?? folders.first { $0.name.caseInsensitiveCompare("Sent") == .orderedSame }?.name ?? "Sent Messages"
    }

    static func folder(_ line: String) -> (name: String, isSent: Bool)? {
        guard line.uppercased().hasPrefix("* LIST ("), let close = line.firstIndex(of: ")") else { return nil }
        let marks = line[..<close].lowercased().split(whereSeparator: { " (".contains($0) })
        var rest = line[line.index(after: close)...].drop(while: { $0 == " " })
        // The separator: a quoted character or NIL.
        if rest.first == "\"" {
            guard let (_, after) = unquoted(rest) else { return nil }
            rest = after
        } else {
            rest = rest.drop(while: { $0 != " " })
        }
        rest = rest.drop(while: { $0 == " " })
        let name = rest.first == "\"" ? unquoted(rest)?.0 : String(rest)
        return name.map { ($0, marks.contains("\\sent")) }
    }

    private static func unquoted(_ text: Substring) -> (String, Substring)? {
        var value = "", escaped = false
        for index in text.indices.dropFirst() {
            let character = text[index]
            if escaped { value.append(character); escaped = false } else if character == "\\" { escaped = true } else if character == "\"" {
                return (value, text[text.index(after: index)...])
            } else { value.append(character) }
        }
        return nil
    }

    private enum Piece { case text(String), string(String), literal(Data) }

    private func ask(_ pieces: [Piece]) async throws -> Answer {
        tag += 1
        let name = "q\(tag)"
        var out = Data("\(name) ".utf8)
        var early: [String] = []
        func literal(_ data: Data) async throws -> Answer? {
            out.append(Data("{\(data.count)}\r\n".utf8))
            try await wire.send(out)
            out = Data()
            // `+` is go on; anything tagged is no.
            while true {
                let line = try await wholeLine()
                if line.hasPrefix("+") { break }
                if let answer = Self.tagged(line, name, early) { return answer }
                early.append(line)
            }
            var sent = 0
            while sent < data.count {
                let next = min(data.count, sent + 128 * 1024)
                try await wire.send(data.subdata(in: sent..<next))
                sent = next
            }
            return nil
        }
        for piece in pieces {
            switch piece {
            case .text(let text): out.append(Data(text.utf8))
            case .string(let text):
                if text.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) {
                    out.append(Data("\"\(text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\"".utf8))
                } else if let refused = try await literal(Data(text.utf8)) {
                    return refused
                }
            case .literal(let data):
                if let refused = try await literal(data) { return refused }
            }
        }
        out.append(Data("\r\n".utf8))
        try await wire.send(out)
        var lines = early
        while lines.count < 10_000 {
            let line = try await wholeLine()
            if let answer = Self.tagged(line, name, lines) { return answer }
            lines.append(line)
        }
        throw QuietMailFailure.dropped
    }

    /// A line with any `{n}` in it replaced by what follows, quoted.
    private func wholeLine() async throws -> String {
        var line = Self.text(try await wire.line())
        while let count = line.range(of: "\\{\\d{1,7}\\}$", options: .regularExpression) {
            let bytes = try await wire.bytes(Int(line[count].dropFirst().dropLast()) ?? 0)
            let value = Self.text(bytes).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            line.replaceSubrange(count, with: "\"\(value)\"")
            line += Self.text(try await wire.line())
        }
        return line
    }

    private static func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    private static func tagged(_ line: String, _ name: String, _ lines: [String]) -> Answer? {
        guard line.hasPrefix(name + " ") else { return nil }
        let rest = line.dropFirst(name.count + 1)
        let word = rest.prefix(while: { $0 != " " })
        return Answer(
            isOK: word.uppercased() == "OK",
            words: rest.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "^\\[[A-Z0-9 -]+\\]\\s*", with: "", options: .regularExpression),
            lines: lines
        )
    }
}
