import Foundation
import Network
import Security
@testable import Conduit

/// A mail server on this machine, for the tests only: SMTP with STARTTLS or
/// IMAP over TLS, with a certificate made for "localhost" by a root no system
/// trusts. It keeps what it was told and sends nothing anywhere.
final class QuietFakeMailServer: @unchecked Sendable {
    /// What a client hears, changed per test before it connects.
    struct Manners {
        var password = "abcd-efgh-ijkl-mnop"
        var offersTLS = true
        /// Something slipped in behind the yes to STARTTLS.
        var injects = false
        var refused: [String: String] = [:]
        var answerToData = "250 2.0.0 Ok: queued"
        /// Ends the connection when all of the email is there, without a word.
        var hangsUpAfterData = false
        /// Ends it in the middle of the email.
        var hangsUpDuringData = false
        var usernames: Set<String>?
        /// Message ids the Sent folder already has.
        var sent: [String] = []
        var folders = ["* LIST (\\HasNoChildren) \"/\" \"INBOX\"", "* LIST (\\HasNoChildren \\Sent) \"/\" \"Sent Messages\""]
        var appendAnswer = "OK [APPENDUID 1 2] done"
    }

    private static let caDER = "MIIBaDCCAQ6gAwIBAgICEAEwCgYIKoZIzj0EAwIwGjEYMBYGA1UEAwwPUXVpZXQgdGVzdCByb290MCAXDTE5MDEwMTAwMDAwMFoYDzIwNjgwMTAxMDAwMDAwWjAaMRgwFgYDVQQDDA9RdWlldCB0ZXN0IHJvb3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARI4IEAfoJCbgQxgrNQimcnZD0hiyvpx2ZtFLyMW/oa6mUfbTuAEYl90WWYNBRciqGHbqS3hZrX91t+JnhY/nhZo0IwQDAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwICBDAdBgNVHQ4EFgQUnXBfjDyfeAif6kJOgfzzt3QA8s8wCgYIKoZIzj0EAwIDSAAwRQIhAJsepTDwFjq2zMHiFGCh4VYX4Fdwlz0phnjwz5XjeUfpAiB21EZztSTuQ9kHd0bIrYcgxD2/2QVx/So6ISbjQIRHZw=="
    /// The test certificate's own key. It opens nothing but this server.
    private static let p12 = "MIIDugIBAzCCA3gGCSqGSIb3DQEHAaCCA2kEggNlMIIDYTCCAlcGCSqGSIb3DQEHBqCCAkgwggJEAgEAMIICPQYJKoZIhvcNAQcBMBwGCiqGSIb3DQEMAQYwDgQI3j0xQ3FOwa4CAggAgIICEAzyVTqXd28/McQyAhM8trKyCj7DOaF2KHArhmopRDmMSAvei7HwyWaHh+o4EXRDGxXmPO2vIY85JFwCjkx2UTWekD6Tg/aclPywzeyxUXRsw7J/x8GZ4GU6PEApHwi62RIPDE6nws6VMy3QL7rJWM5m0kPpz9SuwTfNMx/qEyBD/jOCozwl6Sm3VEOeCoBQ20xosoxDzQ15I8dmt56H5Rp9zoc3ZFnTyMcgZqoWKJnAUBMQkkSiD4zy6wj5OL9T6FTf5wZzN7drPxFbufSpHmy5lTn1WCZ3YJnPHoJCDvzlvjYWWSngk7skNKWcP+TEKwd3tz45J4ihc0CxbXv5aqoCWLyK5n56vtgW0kv2QFWFlsINNu9/N45TKzybHiwM6wMSQJhwarFi4rZZglSNRAj0mhxiGHKLtDBuyBxfKWKZgMOp362RaWOaWPLUaikJF5ucQM8hvrdPz8oCXa5Mg8GswQxrUHrAK3X4+FJncpIRbFU3l4CZdeDh4lKkR9H8RVOGFxYMrQNDcOsl0e2URJyxD/eFCMIyR9rgLQA3raus5rNGBbjyHxrMPVfVfYjvdmBgeKb1racMSQapmScLaPslNUssKV6SEZyDAyZirO2+bzAyeqnN0RtAV7DKHz5fYW68cRhdpwH8LFNJ6VdL0eapVDKZ1ToLQ3gk1gtURo70tnEVJKfceGopSoMKmLSjiTCCAQIGCSqGSIb3DQEHAaCB9ASB8TCB7jCB6wYLKoZIhvcNAQwKAQKggbQwgbEwHAYKKoZIhvcNAQwBAzAOBAjOMiaBPZK7bQICCAAEgZCO+1rjoGgBTunUkuhVD+zE7FQcU8+pb32MfJHoQE3JHBGqAxiK0NJNZTU811t9DzV+3UmT8LcS1CsWbjkaxZa037FP4qt2dxmAIjw6Sj4tKjXlb7PS9yCv0vyasbC/hctJ7OI8LHmg1CtwXctaJmawjjMdEjK9/9DMnyr+8+KgmGOOeWPEhGANpkv2fEpfGPExJTAjBgkqhkiG9w0BCRUxFgQULRG0AS60CND5lB0GCyR1E2jq1jIwOTAhMAkGBSsOAwIaBQAEFA37/I+yyw1aVvZYPQJ4mx3s1Dg4BBCfWujHJSf2FAlEPCyzrJrZAgIIAA=="

    /// Has the app take this server's root for a trusted one, or not.
    static func isTrusted(_ on: Bool) {
        QuietMailWire.testCheck = !on ? nil : { trust, host in
            let root = SecCertificateCreateWithData(nil, Data(base64Encoded: caDER)! as CFData)!
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
            SecTrustSetAnchorCertificates(trust, [root] as CFArray)
            return SecTrustEvaluateWithError(trust, nil)
        }
    }

    enum Kind { case smtp, imap }

    var manners: Manners
    private let kind: Kind
    private let queue = DispatchQueue(label: "quiet.fake.mail")
    private var listener: NWListener!
    private var open: [NWConnection] = []
    private var told: [String] = []
    private var taken: [Data] = []
    private(set) var port: UInt16 = 0

    /// Every line heard after TLS, and the emails it took.
    var lines: [String] { queue.sync { told } }
    var emails: [Data] { queue.sync { taken } }

    init(_ kind: Kind, _ manners: Manners = Manners()) async throws {
        self.kind = kind
        self.manners = manners
        var items: CFArray?
        let status = SecPKCS12Import(
            Data(base64Encoded: Self.p12)! as CFData, [kSecImportExportPassphrase as String: "test"] as CFDictionary, &items
        )
        guard status == errSecSuccess, let entry = (items as? [[String: Any]])?.first, let found = entry[kSecImportItemIdentity as String] else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(found as! SecIdentity)!)
        let parameters = NWParameters(tls: nil, tcp: .init())
        parameters.requiredInterfaceType = .loopback
        if kind == .smtp {
            let start = NWProtocolFramer.Options(definition: FakeStart.definition)
            start["offers"] = manners.offersTLS
            start["injects"] = manners.injects
            parameters.defaultProtocolStack.applicationProtocols.insert(start, at: 0)
        }
        parameters.defaultProtocolStack.applicationProtocols.insert(tls, at: 0)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            open.append(connection)
            connection.start(queue: queue)
            if kind == .imap { say("* OK fake IMAP4rev1", connection) }
            read(connection, State())
        }
        port = try await withCheckedThrowingContinuation { waiter in
            var done = false
            listener.stateUpdateHandler = { [listener] state in
                guard !done else { return }
                switch state {
                case .ready: done = true; waiter.resume(returning: listener!.port!.rawValue)
                case .failed(let error): done = true; waiter.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    deinit { stop() }

    func stop() {
        listener?.cancel()
        queue.async { [open] in open.forEach { $0.cancel() } }
    }

    var address: QuietMailServer { QuietMailServer(host: "localhost", port: port, security: kind == .smtp ? .startTLS : .tls) }

    private struct State {
        var buffer = Data()
        var email: Data?
        var login = 0
        var username = ""
        /// An IMAP literal on its way: how much, and the command before it.
        var literal: (count: Int, command: String)?
    }

    private func say(_ text: String, _ connection: NWConnection) {
        connection.send(content: Data((text + "\r\n").utf8), completion: .contentProcessed { _ in })
    }

    private func read(_ connection: NWConnection, _ state: State) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return }
            var state = state
            state.buffer.append(data)
            while step(connection, &state) {}
            read(connection, state)
        }
    }

    private func step(_ connection: NWConnection, _ state: inout State) -> Bool {
        if let literal = state.literal {
            guard state.buffer.count >= literal.count else { return false }
            let value = Data(state.buffer.prefix(literal.count))
            state.buffer = Data(state.buffer.dropFirst(literal.count))
            state.literal = nil
            if literal.command.contains("APPEND") { taken.append(value) }
            let rest = String(decoding: value.prefix(200), as: UTF8.self)
            state.buffer = Data((literal.command.contains("APPEND") ? literal.command : literal.command + "\"\(rest)\"").utf8) + state.buffer
            return true
        }
        if state.email != nil {
            if manners.hangsUpDuringData { connection.cancel(); return false }
            let end = Data("\r\n.\r\n".utf8)
            guard let found = state.buffer.range(of: end) else { return false }
            let email = Data(state.buffer[..<found.lowerBound]) + Data("\r\n".utf8)
            state.buffer = Data(state.buffer[found.upperBound...])
            state.email = nil
            if manners.hangsUpAfterData { taken.append(email); connection.cancel(); return false }
            if manners.answerToData.hasPrefix("250") { taken.append(email) }
            say(manners.answerToData, connection)
            return true
        }
        guard let end = state.buffer.range(of: Data("\r\n".utf8)) else { return false }
        let line = String(decoding: state.buffer[..<end.lowerBound], as: UTF8.self)
        state.buffer = Data(state.buffer[end.upperBound...])
        if kind == .imap { imap(line, connection, &state) } else { told.append(line); smtp(line, connection, &state) }
        return true
    }

    private func smtp(_ line: String, _ connection: NWConnection, _ state: inout State) {
        func check(_ user: String, _ password: String) {
            let fits = password == manners.password && manners.usernames?.contains(user) != false
            say(fits ? "235 2.7.0 Authentication successful" : "535 5.7.8 Error: authentication failed", connection)
        }
        let word = line.uppercased()
        if word.hasPrefix("EHLO") { say("250-fake\r\n250-SIZE 20000000\r\n250-AUTH PLAIN LOGIN\r\n250 8BITMIME", connection) } else if word.hasPrefix("AUTH PLAIN ") {
            let parts = (Data(base64Encoded: String(line.dropFirst(11))) ?? Data()).split(separator: 0, omittingEmptySubsequences: false)
            check(parts.count == 3 ? String(decoding: parts[1], as: UTF8.self) : "", parts.count == 3 ? String(decoding: parts[2], as: UTF8.self) : "")
        } else if word.hasPrefix("MAIL FROM") { say("250 2.1.0 Ok", connection) } else if word.hasPrefix("RCPT TO:<") {
            let address = String(line.dropFirst(9).prefix(while: { $0 != ">" }))
            say(manners.refused[address] ?? "250 2.1.5 Ok", connection)
        } else if word == "DATA" {
            state.email = Data()
            say("354 End data with <CR><LF>.<CR><LF>", connection)
        } else if word == "RSET" { say("250 2.0.0 Ok", connection) } else if word == "QUIT" { say("221 Bye", connection) } else { say("500 5.5.2 What?", connection) }
    }

    private func imap(_ line: String, _ connection: NWConnection, _ state: inout State) {
        if let count = line.range(of: "\\{\\d+\\}$", options: .regularExpression) {
            state.literal = (Int(line[count].dropFirst().dropLast())!, String(line[..<count.lowerBound]))
            say("+ go on", connection)
            return
        }
        told.append(line)
        let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return }
        let tag = parts[0], rest = parts.count > 2 ? parts[2] : ""
        switch parts[1].uppercased() {
        case "LOGIN":
            let words = rest.components(separatedBy: "\"")
            let user = words.count > 1 ? words[1] : "", password = words.count > 3 ? words[3] : ""
            let fits = password == manners.password && manners.usernames?.contains(user) != false
            say("\(tag) \(fits ? "OK" : "NO [AUTHENTICATIONFAILED]") \(fits ? "done" : "Authentication failed")", connection)
        case "LIST":
            manners.folders.forEach { say($0, connection) }
            say("\(tag) OK done", connection)
        case "UID":
            let has = manners.sent.contains { rest.contains($0) }
            say("* SEARCH\(has ? " 7" : "")", connection)
            say("\(tag) OK done", connection)
        case "APPEND": say("\(tag) \(manners.appendAnswer)", connection)
        default: say("\(tag) OK done", connection)
        }
    }

    /// The server's half of STARTTLS, under its TLS.
    private final class FakeStart: NWProtocolFramerImplementation {
        static let label = "QuietFakeStart"
        static let definition = NWProtocolFramer.Definition(implementation: FakeStart.self)
        private let offers: Bool, injects: Bool
        private var done = false

        init(framer: NWProtocolFramer.Instance) {
            offers = framer.options["offers"] as? Bool ?? true
            injects = framer.options["injects"] as? Bool ?? false
        }

        func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
            framer.writeOutput(data: Data("220-fake\r\n220 ESMTP\r\n".utf8))
            return .willMarkReady
        }

        func handleInput(framer: NWProtocolFramer.Instance) -> Int {
            while !done {
                var line: String?
                _ = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 1024) { bytes, _ in
                    guard let bytes, let end = bytes.firstIndex(of: 10) else { return 0 }
                    line = String(decoding: bytes[..<end], as: UTF8.self)
                    return end + 1
                }
                guard let line else { return 1 }
                if line.hasPrefix("EHLO") {
                    framer.writeOutput(data: Data("250-fake\r\n\(offers ? "250-STARTTLS\r\n" : "")250 SIZE 100\r\n".utf8))
                } else if line.hasPrefix("STARTTLS") {
                    framer.writeOutput(data: Data("220 go\r\n\(injects ? "250 injected\r\n" : "")".utf8))
                    done = true
                    framer.passThroughInput()
                    framer.passThroughOutput()
                    framer.markReady()
                }
            }
            return 0
        }

        func wakeup(framer: NWProtocolFramer.Instance) {}
        func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
        func cleanup(framer: NWProtocolFramer.Instance) {}
        func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {}
    }
}
