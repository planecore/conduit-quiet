import Foundation

/// What Quiet's widgets show besides the chats (WidgetSnapshot has those).
/// Only the app writes it, with small copies of the pictures beside it.
struct QuietWidgetData: Codable, Equatable {
    struct Agent: Codable, Equatable {
        var name: String
        var profile: String
        var dashboardID: String?
    }

    struct Item: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var text: String
        var emoji: String?
        /// A file beside this one.
        var picture: String?
    }

    struct Goal: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var status: String
        var done = 0
        var total = 0
    }

    struct Space: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var emoji: String?
        var symbol: String
        var lightCover: String?
        var darkCover: String?
    }

    var agent: Agent?
    var feed: [Item] = []
    var goals: [Goal] = []
    var spaces: [Space] = []

    /// Whose lists these are. Another dashboard's never show beside it.
    var scope = ""

    static let feedLimit = 4
    static let goalsLimit = 6
    static let spacesLimit = 20

    // MARK: On disk

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshotStore.appGroup)?
            .appending(path: "quiet-widgets", directoryHint: .isDirectory)
    }
    /// The faces the app draws for agents with no picture, filed as
    /// NotificationAvatars files the pictures.
    static var faces: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshotStore.appGroup)?
            .appending(path: "quiet-faces", directoryHint: .isDirectory)
    }
    private static let file = "data-v1.json"

    static func read(from folder: URL? = folder) -> QuietWidgetData? {
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: file)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    /// The bytes of a picture named here; a name can't leave the folder.
    static func picture(_ name: String?, in folder: URL? = folder) -> Data? {
        guard let folder, let name, !name.contains("/") else { return nil }
        return try? Data(contentsOf: folder.appending(path: name))
    }

    private var pictures: Set<String> {
        Set(feed.compactMap(\.picture) + spaces.flatMap { [$0.lightCover, $0.darkCover].compactMap(\.self) })
    }

    /// Writes it and lets go of the pictures it no longer names. False when
    /// nothing changed.
    @discardableResult
    func write(to folder: URL? = folder) throws -> Bool {
        guard let folder, Self.read(from: folder) != self else { return false }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(
            to: folder.appending(path: Self.file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
        let kept = pictures.union([Self.file])
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(name) {
            try? files.removeItem(at: folder.appending(path: name))
        }
        return true
    }
}

/// Where a tap on one of Quiet's widgets goes.
enum QuietWidgetLink: Equatable {
    case chat, feed, ideas, goals, library
    case space(String)

    private static let host = "quiet"

    var url: URL {
        var parts = URLComponents()
        parts.scheme = "conduit"
        parts.host = Self.host
        switch self {
        case .chat: parts.path = "/chat"
        case .feed: parts.path = "/feed"
        case .ideas: parts.path = "/ideas"
        case .goals: parts.path = "/goals"
        case .library: parts.path = "/library"
        case .space(let id):
            parts.path = "/space"
            parts.queryItems = [URLQueryItem(name: "id", value: id)]
        }
        return parts.url ?? URL(string: "conduit://quiet/chat")!
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "conduit", url.host()?.lowercased() == Self.host,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch parts.path {
        case "/chat": self = .chat
        case "/feed": self = .feed
        case "/ideas": self = .ideas
        case "/goals": self = .goals
        case "/library": self = .library
        case "/space":
            guard let id = parts.queryItems?.first(where: { $0.name == "id" })?.value, !id.isEmpty else { return nil }
            self = .space(id)
        default: return nil
        }
    }
}

enum QuietWidgetKind {
    static let agent = "com.milim.relay.widgets.quiet.agent"
    static let shortcuts = "com.milim.relay.widgets.quiet.shortcuts"
    static let chats = "com.milim.relay.widgets.quiet.chats"
    static let feed = "com.milim.relay.widgets.quiet.feed"
    static let goals = "com.milim.relay.widgets.quiet.goals"
    static let space = "com.milim.relay.widgets.quiet.space"
    /// Those that show an agent's face or the chats.
    static let withChats = [agent, shortcuts, chats]
}
