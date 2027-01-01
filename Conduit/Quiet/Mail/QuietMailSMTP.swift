import Foundation

/// The server may or may not have taken the email: it had all of it, and
/// then the connection ended before its answer.
struct QuietMailUncertain: Error, Equatable {}

/// Hands one email to an SMTP server (RFC 5321).
struct QuietMailSMTP {
    struct Login { var username: String; var password: String }

    private struct Reply {
        var code: Int
        var lines: [String]
        /// Its words without the numbers.
        var words: String {
            lines.joined(separator: " ").replacingOccurrences(of: "\\b[245]\\.\\d{1,3}\\.\\d{1,3}\\b\\s*", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        /// `5.7.8`, when it gives one.
        var status: String {
            lines.first?.range(of: "^[245]\\.\\d{1,3}\\.\\d{1,3}", options: .regularExpression).map { String(lines[0][$0]) } ?? ""
        }
    }

    private let wire: QuietMailWire
    private var offers: [String: String] = [:]

    /// Connected and signed in, or it throws.
    init(_ server: QuietMailServer, login: Login, anchors: [SecCertificate] = []) async throws {
        wire = QuietMailWire(server, anchors: anchors)
        do {
            try await wire.open()
            if server.security == .tls { try expect(220, try await reply()) }
            let hello = try await ask("EHLO \(QuietStartTLS.name)")
            try expect(250, hello)
            for line in hello.lines.dropFirst() {
                let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
                if let name = parts.first { offers[name.uppercased()] = parts.count > 1 ? parts[1].uppercased() : "" }
            }
            try await signIn(login)
        } catch {
            wire.close()
            throw error
        }
    }

    private func signIn(_ login: Login) async throws {
        let ways = (offers["AUTH"] ?? "").split(separator: " ")
        var answer: Reply
        if ways.contains("PLAIN") || ways.isEmpty {
            answer = try await ask("AUTH PLAIN " + Data("\u{0}\(login.username)\u{0}\(login.password)".utf8).base64EncodedString())
        } else if ways.contains("LOGIN") {
            answer = try await ask("AUTH LOGIN")
            if answer.code == 334 { answer = try await ask(Data(login.username.utf8).base64EncodedString()) }
            if answer.code == 334 { answer = try await ask(Data(login.password.utf8).base64EncodedString()) }
        } else {
            throw QuietMailFailure.refused(server: "AUTH \(ways.joined(separator: " "))")
        }
        switch answer.code {
        case 235: break
        case 535, 534, 530, 538: throw QuietMailFailure.wrongPassword(server: answer.words)
        default: throw Self.failure(answer)
        }
    }

    /// Everyone is taken or nobody gets it. `handingOver` runs when all but
    /// the last line has gone: until it returns nothing was sent, and after
    /// it only the server's answer says.
    func send(
        _ message: Data, from: QuietMailAddress, to everyone: [QuietMailAddress],
        handingOver: () async throws -> Void
    ) async throws {
        var ending = ""
        if !from.isASCII || everyone.contains(where: { !$0.isASCII }) {
            guard offers["SMTPUTF8"] != nil else {
                let odd = ([from] + everyone).first { !$0.isASCII }?.address ?? ""
                throw QuietMailFailure.recipientRefused(address: odd, server: "SMTPUTF8")
            }
            ending = " SMTPUTF8"
        }
        if let most = Int(offers["SIZE"] ?? ""), most > 0, message.count > most { throw QuietMailFailure.tooLarge }
        if offers["SIZE"] != nil { ending += " SIZE=\(message.count)" }
        try expect(250, try await ask("MAIL FROM:<\(from.address)>\(ending)"))
        for person in everyone {
            let answer = try await ask("RCPT TO:<\(person.address)>")
            guard answer.code == 250 || answer.code == 251 else {
                _ = try? await ask("RSET")
                let why = Self.failure(answer)
                if case .refused(let server) = why { throw QuietMailFailure.recipientRefused(address: person.address, server: server) }
                throw why
            }
        }
        try expect(354, try await ask("DATA"))
        let body = Self.stuffed(message)
        var sent = 0
        while sent < body.count {
            try Task.checkCancellation()
            let next = min(body.count, sent + 128 * 1024)
            try await wire.send(body.subdata(in: sent..<next))
            sent = next
        }
        try await handingOver()
        let answer: Reply
        do {
            try await wire.send(Data(".\r\n".utf8))
            answer = try await reply(within: 180)
        } catch {
            throw QuietMailUncertain()
        }
        try expect(250, answer)
    }

    func quit() async {
        try? await wire.send(Data("QUIT\r\n".utf8))
        wire.close()
    }

    func close() { wire.close() }

    /// A line that starts with a dot would end the email there.
    static func stuffed(_ message: Data) -> Data {
        var out = Data(capacity: message.count + 64)
        var startsLine = true
        for byte in message {
            if startsLine, byte == 0x2E { out.append(0x2E) }
            out.append(byte)
            startsLine = byte == 0x0A
        }
        if !out.suffix(2).elementsEqual([0x0D, 0x0A]) { out.append(contentsOf: [0x0D, 0x0A]) }
        return out
    }

    private func ask(_ line: String) async throws -> Reply {
        try await wire.send(Data((line + "\r\n").utf8))
        return try await reply()
    }

    private func reply(within seconds: Double = 60) async throws -> Reply {
        var lines: [String] = []
        while lines.count < 200 {
            let line = String(decoding: try await wire.line(within: seconds), as: UTF8.self)
            guard line.utf8.count >= 3, let code = Int(line.prefix(3)), (200...599).contains(code) else { throw QuietMailFailure.dropped }
            lines.append(String(line.dropFirst(4)))
            if line.dropFirst(3).first != "-" { return Reply(code: code, lines: lines) }
        }
        throw QuietMailFailure.dropped
    }

    private func expect(_ code: Int, _ answer: Reply) throws {
        if answer.code != code { throw Self.failure(answer) }
    }

    private static func failure(_ answer: Reply) -> QuietMailFailure {
        let words = answer.words.isEmpty ? String(answer.code) : answer.words
        let status = answer.status
        if answer.code == 535 || answer.code == 530 { return .wrongPassword(server: words) }
        if answer.code == 552 || status.hasSuffix(".3.4") { return .tooLarge }
        if status.hasSuffix(".2.2") || status.hasSuffix(".5.3") || answer.code == 452
            || words.range(of: "quota|limit|too many", options: [.regularExpression, .caseInsensitive]) != nil {
            return .overLimit(server: words)
        }
        return .refused(server: words)
    }
}
