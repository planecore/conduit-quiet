import Foundation
import Network
import Security

/// A mail server's address and how its connection is made private. There is
/// no third way: a connection nobody checked can't be asked for.
struct QuietMailServer: Codable, Equatable {
    enum Security: String, Codable { case tls, startTLS }

    var host: String
    var port: UInt16
    var security: Security

    /// Apple's own values, support.apple.com/102525.
    static let iCloudSMTP = QuietMailServer(host: "smtp.mail.me.com", port: 587, security: .startTLS)
    static let iCloudIMAP = QuietMailServer(host: "imap.mail.me.com", port: 993, security: .tls)
}

/// Why something with the mail server didn't work. `server` is its own words.
enum QuietMailFailure: Error, Equatable {
    case offline
    case cannotReach(host: String)
    /// No TLS, or a certificate that isn't the server's: nothing was said to it.
    case notPrivate(host: String)
    case wrongPassword(server: String)
    case recipientRefused(address: String, server: String)
    case overLimit(server: String)
    case tooLarge
    case refused(server: String)
    case dropped
    case timedOut
}

/// One connection to a mail server. TLS is checked against the system's
/// trusted roots and the server's name before `open` returns, and with
/// STARTTLS it sits above the plain first lines (`QuietStartTLS`), so nothing
/// sent through here can reach the network before it.
///
/// Used by one task at a time.
final class QuietMailWire: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "quiet.mail.wire")
    /// A server that never ends a line or an answer isn't read for ever.
    private static let longestLine = 64 * 1024

    let server: QuietMailServer
    private let connection: NWConnection
    private let hello = QuietStartTLS.Hello()
    private var buffer = Data()

    /// `anchors` are trusted in place of the system's roots, by the tests'
    /// own server only.
    init(_ server: QuietMailServer, anchors: [SecCertificate] = []) {
        self.server = server
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, server.host)
        if !anchors.isEmpty {
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, done in
                let trust = sec_trust_copy_ref(trust).takeRetainedValue()
                SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, server.host as CFString))
                SecTrustSetAnchorCertificates(trust, anchors as CFArray)
                done(SecTrustEvaluateWithError(trust, nil))
            }, Self.queue)
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 20
        let parameters = NWParameters(tls: nil, tcp: tcp)
        if server.security == .startTLS {
            let start = NWProtocolFramer.Options(definition: QuietStartTLS.definition)
            start[QuietStartTLS.helloKey] = hello
            parameters.defaultProtocolStack.applicationProtocols.insert(start, at: 0)
        }
        // On top of it all: the first in the list is the nearest to the app.
        parameters.defaultProtocolStack.applicationProtocols.insert(tls, at: 0)
        connection = NWConnection(
            host: NWEndpoint.Host(server.host), port: NWEndpoint.Port(rawValue: server.port) ?? .https, using: parameters
        )
    }

    deinit { connection.cancel() }

    /// Connected, encrypted and the certificate checked, or it throws.
    func open() async throws {
        let once = Once()
        try await limited(to: 30) { [self] in
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                connection.stateUpdateHandler = { [self] state in
                    switch state {
                    case .ready: once.run { waiter.resume() }
                    case .waiting(let error), .failed(let error):
                        once.run { waiter.resume(throwing: failure(error)) }
                    case .cancelled: once.run { waiter.resume(throwing: QuietMailFailure.dropped) }
                    default: break
                    }
                }
                connection.start(queue: Self.queue)
            }
        }
        connection.stateUpdateHandler = nil
    }

    func send(_ data: Data) async throws {
        try await limited(to: 120) { [self] in
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                connection.send(content: data, completion: .contentProcessed { [self] error in
                    if let error { waiter.resume(throwing: failure(error)) } else { waiter.resume() }
                })
            }
        }
    }

    /// The next line, without its end.
    func line(within seconds: Double = 60) async throws -> Data {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                var line = buffer[buffer.startIndex..<end]
                buffer = Data(buffer[buffer.index(after: end)...])
                if line.last == 0x0D { line = line.dropLast() }
                return Data(line)
            }
            guard buffer.count <= Self.longestLine else { throw QuietMailFailure.dropped }
            try await readMore(within: seconds)
        }
    }

    func bytes(_ count: Int, within seconds: Double = 60) async throws -> Data {
        while buffer.count < count { try await readMore(within: seconds) }
        let taken = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return taken
    }

    func close() { connection.cancel() }

    private func readMore(within seconds: Double) async throws {
        let more: Data = try await limited(to: seconds) { [self] in
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, _, error in
                    if let data, !data.isEmpty {
                        waiter.resume(returning: data)
                    } else if let error {
                        waiter.resume(throwing: failure(error))
                    } else {
                        waiter.resume(throwing: QuietMailFailure.dropped)
                    }
                }
            }
        }
        buffer.append(more)
    }

    /// Past the time the connection is ended, which ends what waits on it.
    private func limited<T: Sendable>(to seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let late = Once()
        let clock = Task { [connection] in
            try await Task.sleep(for: .seconds(seconds))
            late.run { connection.cancel() }
        }
        defer { clock.cancel() }
        do {
            return try await withTaskCancellationHandler(operation: work) { [connection] in connection.cancel() }
        } catch {
            throw late.hasRun ? QuietMailFailure.timedOut : error
        }
    }

    private func failure(_ error: NWError) -> QuietMailFailure {
        if hello.refused { return .notPrivate(host: server.host) }
        switch error {
        case .tls: return .notPrivate(host: server.host)
        case .dns:
            return connection.currentPath?.status == .unsatisfied ? .offline : .cannotReach(host: server.host)
        case .posix(let code):
            switch code {
            case .ENETDOWN, .ENETUNREACH: return .offline
            case .ECONNREFUSED, .EHOSTUNREACH, .EHOSTDOWN, .ETIMEDOUT:
                return connection.currentPath?.status == .unsatisfied ? .offline : .cannotReach(host: server.host)
            default: return .dropped
            }
        default: return .dropped
        }
    }

    /// Runs the first thing given to it, and nothing after.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        var hasRun: Bool { lock.withLock { done } }
        func run(_ work: () -> Void) {
            let first = lock.withLock { defer { done = true }; return !done }
            if first { work() }
        }
    }
}

/// The plain start of an SMTP connection that turns to TLS: greeting, EHLO,
/// STARTTLS. It stands under TLS in the connection, and until the server has
/// agreed nothing above it can send. A server that doesn't offer STARTTLS,
/// says no, or sends more behind its yes (which an attacker in the middle can
/// slip in) ends the connection.
final class QuietStartTLS: NWProtocolFramerImplementation {
    final class Hello: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var refused: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    static let label = "QuietStartTLS"
    static let definition = NWProtocolFramer.Definition(implementation: QuietStartTLS.self)
    static let helloKey = "hello"
    /// Says nothing of the device or its network.
    static let name = "[127.0.0.1]"

    private enum Step { case greeting, hello, start, done }
    private var step = Step.greeting
    private var offers = false
    private let hello: Hello?

    init(framer: NWProtocolFramer.Instance) { hello = framer.options[Self.helloKey] as? Hello }

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .willMarkReady }
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {}

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while step != .done {
            var line: String?
            var left = 0
            let parsed = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 4096) { bytes, _ in
                guard let bytes, let end = bytes.firstIndex(of: 0x0A) else {
                    // A line that never ends.
                    if let bytes, bytes.count >= 4096 { line = "" }
                    return 0
                }
                line = String(decoding: bytes[..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                left = bytes.count - end - 1
                return end + 1
            }
            guard parsed, let line else { return 1 }
            guard take(line, left: left, framer: framer) else {
                hello?.refused = true
                step = .done
                framer.markFailed(error: .posix(.EPROTONOSUPPORT))
                return 0
            }
        }
        return 0
    }

    private func take(_ line: String, left: Int, framer: NWProtocolFramer.Instance) -> Bool {
        let code = line.prefix(3)
        let goesOn = line.dropFirst(3).first == "-"
        switch step {
        case .greeting:
            guard code == "220" else { return false }
            if !goesOn {
                step = .hello
                framer.writeOutput(data: Data("EHLO \(Self.name)\r\n".utf8))
            }
        case .hello:
            guard code == "250" else { return false }
            if line.dropFirst(4).trimmingCharacters(in: .whitespaces).uppercased() == "STARTTLS" { offers = true }
            if !goesOn {
                guard offers else { return false }
                step = .start
                framer.writeOutput(data: Data("STARTTLS\r\n".utf8))
            }
        case .start:
            guard code == "220", !goesOn, left == 0 else { return false }
            step = .done
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
        case .done: break
        }
        return true
    }
}
