import Foundation

/// An email as it goes over the wire: RFC 5322 and MIME, every line ASCII.
struct QuietMailMIME {
    let from: QuietMailAddress
    let content: QuietMailContent
    /// In the order of `content.attachments`.
    let files: [Data]
    let messageID: String
    let date: Date

    /// The same for the same email, so one sent again after an uncertain end
    /// can be told apart from a second email by the servers and apps that look.
    static func messageID(draft: String, from: QuietMailAddress, content: QuietMailContent) -> String {
        let seed = QuietMailAttachment.hash(Data((draft + content.digest(from: from)).utf8))
        return "<\(seed.prefix(40))@\(from.domain)>"
    }

    /// Another message's id, or nil for what could be more than one.
    static func reference(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.utf8.count <= 300, text.range(of: "^<[!-;=?-~]+@[!-;=?-~]+>$", options: .regularExpression) != nil else { return nil }
        return text
    }

    /// With the hidden recipients only for the person's own Sent folder.
    func data(showingBcc: Bool = false) -> Data {
        var lines = ["From: \(Self.person(from))"]
        func people(_ name: String, _ list: [QuietMailAddress]) {
            if !list.isEmpty { lines.append("\(name): " + list.map(Self.person).joined(separator: ",\r\n ")) }
        }
        people("To", content.to)
        people("Cc", content.cc)
        if showingBcc { people("Bcc", content.bcc) }
        // Some servers refuse an email that names nobody.
        if content.to.isEmpty, content.cc.isEmpty, !showingBcc { lines.append("To: undisclosed-recipients:;") }
        lines.append("Subject: \(Self.words(content.subject, room: 66))")
        lines.append("Date: \(Self.time(date))")
        lines.append("Message-ID: \(messageID)")
        if let reply = content.inReplyTo {
            lines.append("In-Reply-To: \(reply)")
            let chain = content.references.filter { $0 != reply } + [reply]
            lines.append("References: " + chain.joined(separator: "\r\n "))
        }
        lines.append("MIME-Version: 1.0")

        // No text below can hold it: both ways of writing text here turn
        // every `=` into something else.
        let mark = "=_" + messageID.dropFirst().prefix(24)
        let text = body(mark + "=alt")
        guard !files.isEmpty else { return Data(((lines + text).joined(separator: "\r\n") + "\r\n").utf8) }
        lines.append("Content-Type: multipart/mixed;\r\n boundary=\"\(mark)\"")
        lines += ["", "--\(mark)"] + text
        var message = Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
        for (file, bytes) in zip(content.attachments, files) {
            let part = [
                "--\(mark)",
                "Content-Type: \(file.type);\r\n name=\(Self.isPlain(file.name) ? "\"\(file.name)\"" : "\"\(Self.words(file.name, room: 0))\"")",
                "Content-Transfer-Encoding: base64",
                "Content-Disposition: attachment;\r\n " + Self.fileName(file.name),
                "", "",
            ].joined(separator: "\r\n")
            message.append(Data(part.utf8))
            message.append(Self.base64(bytes))
        }
        message.append(Data("--\(mark)--\r\n".utf8))
        return message
    }

    /// Plain text. With right-to-left writing in it the same text goes as
    /// HTML too, each line on its own side: plain text alone is shown from
    /// the left by many apps.
    private func body(_ mark: String) -> [String] {
        let text = content.body
        guard QuietMailText.hasRightToLeft(text) else { return Self.part(text, "text/plain") }
        let lines = text.components(separatedBy: "\n").map { line in
            line.isEmpty ? "<div><br></div>" : "<div dir=\"auto\">\(Self.escaped(line))</div>"
        }
        let html = "<html><body style=\"white-space:pre-wrap\">\(lines.joined())</body></html>"
        return ["Content-Type: multipart/alternative;\r\n boundary=\"\(mark)\"", "", "--\(mark)"] + Self.part(text, "text/plain")
            + ["--\(mark)"] + Self.part(html, "text/html") + ["--\(mark)--"]
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func part(_ text: String, _ type: String) -> [String] {
        let bytes = Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        // Whichever is shorter for it, which also reads best in the source.
        let isMostlyPlain = bytes.reduce(0) { $0 + ($1 > 126 ? 1 : 0) } * 6 < bytes.count
        let encoded = isMostlyPlain ? quoted(text) : String(decoding: base64(bytes), as: UTF8.self).trimmingCharacters(in: .newlines)
        return ["Content-Type: \(type); charset=utf-8", "Content-Transfer-Encoding: \(isMostlyPlain ? "quoted-printable" : "base64")", "", encoded]
    }

    static func base64(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        return data.base64EncodedData(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]) + Data("\r\n".utf8)
    }

    /// Quoted-printable, lines of 76 at most.
    static func quoted(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            let bytes = Array(line.utf8)
            var out = "", length = 0
            for (index, byte) in bytes.enumerated() {
                let isLast = index == bytes.count - 1
                let isPlain = (0x21...0x7E).contains(byte) && byte != 0x3D || (byte == 0x20 || byte == 0x09) && !isLast
                let piece = isPlain ? String(UnicodeScalar(byte)) : String(format: "=%02X", byte)
                if length + piece.count > 75 { out += "=\r\n"; length = 0 }
                out += piece
                length += piece.count
            }
            return out
        }.joined(separator: "\r\n")
    }

    private static func isPlain(_ text: String) -> Bool {
        text.utf8.allSatisfy { (0x20...0x7E).contains($0) && $0 != 0x22 && $0 != 0x5C } && !text.contains("=?")
    }

    private static func person(_ person: QuietMailAddress) -> String {
        if person.name.isEmpty { return "<\(person.address)>" }
        let name = isPlain(person.name) && person.name.count <= 60 ? "\"\(person.name)\"" : words(person.name, room: 0)
        return "\(name)\r\n <\(person.address)>"
    }

    /// A header's text, as encoded words (RFC 2047) when it isn't plain or
    /// is too long for its line.
    static func words(_ text: String, room: Int) -> String {
        // None should be left by now, and none may get out.
        let text = text.components(separatedBy: .newlines).joined(separator: " ")
        if text.count <= room, !text.contains("=?"), text.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) { return text }
        guard !text.isEmpty else { return "" }
        var parts: [Data] = [Data()]
        for scalar in text.unicodeScalars {
            let bytes = Data(String(scalar).utf8)
            if parts[parts.count - 1].count + bytes.count > 36 { parts.append(Data()) }
            parts[parts.count - 1].append(bytes)
        }
        return parts.map { "=?UTF-8?B?\($0.base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    /// RFC 2231, in pieces when it is long.
    static func fileName(_ name: String) -> String {
        if isPlain(name), name.count <= 60 { return "filename=\"\(name)\"" }
        let safe = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
        var pieces = [""]
        for byte in name.utf8 {
            let piece = safe.contains(byte) ? String(UnicodeScalar(byte)) : String(format: "%%%02X", byte)
            if pieces[pieces.count - 1].count + piece.count > 54 { pieces.append("") }
            pieces[pieces.count - 1] += piece
        }
        guard pieces.count > 1 else { return "filename*=UTF-8''\(pieces[0])" }
        return pieces.enumerated().map { "filename*\($0)*=\($0 == 0 ? "UTF-8''" : "")\($1)" }.joined(separator: ";\r\n ")
    }

    private static func time(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return format.string(from: date)
    }
}
