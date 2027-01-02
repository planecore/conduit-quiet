import Foundation

/// What Quiet's Watch app asks Conduit on the iPhone, and the answers: an
/// agent's chat, a message to it, its face. Each travels as JSON under one
/// key of a WatchConnectivity message, apart from the calls' own.
enum QuietWatchWire {
    static let key = "quiet"

    enum Request: Codable, Equatable {
        /// An agent's profile as WatchPhoneContext lists it; empty is the
        /// main bot, the one it lists first, asked for before the list is
        /// there. `sending` names a message this Watch waits on.
        case chat(agent: String, sending: String?)
        case face(agent: String)
        case say(agent: String, id: String, text: String)
        /// A recording, in parts: a message holds about 60 KB.
        case voice(agent: String, id: String, part: Int, of: Int, data: Data)
        /// A job the running call started has this chat at Hermes: its reply
        /// is not to be sent to the wrist as a notification too.
        case callChat(sessions: [String])
    }

    struct Message: Codable, Equatable, Identifiable {
        var id: String
        var isMine: Bool
        var text: String
        /// Said on the way to more work, not the reply itself. Left out for a reply.
        var isAside: Bool? = nil
    }

    enum Sending: Codable, Equatable {
        case working
        /// Hermes has it. `heard` is a recording's words.
        case sent(heard: String?)
        case failed(String)
    }

    struct Answer: Codable, Equatable {
        var messages: [Message]?
        var isWorking = false
        /// Waits for an approval or an answer the Watch can't give.
        var needsPhone = false
        var sending: Sending?
        /// A recording's words, once it has them, also where it didn't go.
        var heard: String? = nil
        /// Nobody knows how it went, though `sending` calls it failed:
        /// Conduit was closed on the iPhone as it went out.
        var mayHaveGone: Bool? = nil
        /// Whose chat it is, where the Watch asked for the main bot's.
        var agent: String? = nil
        var face: Data?
        var problem: String?
    }

    static let partSize = 45_000
    static let longestRecording: TimeInterval = 120
    static let shownMessages = 12
    static let longestMessage = 1_600

    static func encode(_ value: some Encodable) -> [String: Any] {
        (try? JSONEncoder().encode(value)).map { [key: $0] } ?? [:]
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from message: [String: Any]) -> Value? {
        (message[key] as? Data).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func parts(of data: Data) -> [Data] {
        stride(from: 0, to: data.count, by: partSize).map { data.subdata(in: $0..<min($0 + partSize, data.count)) }
    }
}
