#if os(macOS) || targetEnvironment(macCatalyst) || DEBUG
import Foundation

// What the Mac app and its AppKit part say to each other. A Catalyst app
// can't name AppKit, so what needs it (a menu bar icon, a panel over other
// apps, a hot key) is in a bundle of its own, QuietMacKit, loaded as the app
// starts. Both compile this file; what crosses is plain data. Without the
// bundle the app runs as it did before there was one.

@MainActor
@objc(QuietMacKitPlugin)
protocol QuietMacKitPlugin: NSObjectProtocol {
    init()
    func start(_ host: any QuietMacKitHost)
    /// A `QuietKitOrder`; answers with what that order asks for, if anything.
    func take(_ order: Data) -> Data?
}

@MainActor
@objc(QuietMacKitHost)
protocol QuietMacKitHost: NSObjectProtocol {
    /// A `QuietKitEvent`.
    func hear(_ event: Data)
}

enum QuietKitWire {
    static func encode(_ value: some Encodable) -> Data { (try? JSONEncoder().encode(value)) ?? Data() }
    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data?) -> Value? {
        data.flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

/// From the app.
enum QuietKitOrder: Codable {
    /// Answers with a `QuietHotKeyOutcome`.
    case hotKey(QuietHotKey?)
    /// The next keys pressed come back as `.recorded`, and do nothing else.
    case record
    case stopRecording
    /// Answers with what the key types, a String.
    case keyName(Int)
    /// The menu bar's icon; nil takes it away.
    case status(QuietKitStatus?)
    case quick(QuietKitQuick)
    case showQuick
    case closeQuick
    /// Bots' pictures, by their names, as PNG.
    case faces([String: Data])
    /// The window the app opened for the menu bar, by its title. Answers
    /// once it was found.
    case adoptMenuWindow(title: String)
    /// As a click on the icon.
    case showMenuWindow
    case closeMenuWindow
    /// A picture of a window or a display the person points out. Comes back
    /// as `.screenshot`.
    case takeScreenshot
    /// Brings the app's own windows forward.
    case activate
    case quit
}

/// From the bundle.
enum QuietKitEvent: Codable {
    case recorded(QuietHotKey?)
    // Quick Chat
    case quickOpened
    case quickClosed
    case draft(String)
    /// With the bot it stood under, so it goes to no other.
    case send(String, to: String)
    case attach([QuietKitFile])
    /// The picture asked for couldn't be taken.
    case noPicture
    case detach(String)
    case pickBot(String)
    case pickSide(Bool)
    case stop
    case openQuick
    // The menu bar
    /// The icon was clicked: the app opens its window, if there is none yet.
    case menuOpened(needsWindow: Bool)
    case menuClosed
    case menuSized(width: Double, height: Double)
    case menu(QuietKitMenuChoice)
    /// What `takeScreenshot` asked for; nil if it couldn't be taken. One
    /// called off says nothing.
    case screenshot(QuietKitFile?)
    /// The Dock's icon was clicked with no window to show.
    case reopened
}

enum QuietKitMenuChoice: Codable, Equatable {
    case openApp, quickChat, newChat, settings, quit
    case bot(String)
}

struct QuietKitFile: Codable, Equatable {
    var path: String
    var name: String
    /// Made for this, not the person's own file.
    var isCopy = false
}

struct QuietKitBot: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var isUnread = false
}

struct QuietKitStatus: Codable, Equatable {
    enum Look: String, Codable { case calm, unread, working, waiting }
    var look = Look.calm
    /// For VoiceOver and the pointer.
    var name: String
    var bots: [QuietKitBot] = []
    var bot: String
    var words: Words
    var width: Double
    var height: Double

    struct Words: Codable, Equatable {
        var open, quickChat, newChat, showBot, settings, quit, unread: String
        /// The hot key, beside Quick Chat.
        var keys: String?
    }
}

/// All Quick Chat shows.
struct QuietKitQuick: Codable, Equatable {
    struct File: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var picture: Data?
    }

    struct Words: Codable, Equatable {
        var send, stop, open, attachmentRemove, attach, screenshot, chooseBot, chooseChat, mainChat, newChat, sideChat, you, working, unread: String
    }

    var bots: [QuietKitBot] = []
    var bot = ""
    /// Not the bot's main chat: a new one, or one made here already.
    var isSide = false
    var isSideMade = false
    /// What the empty field says, which names whom it goes to.
    var placeholder = ""
    /// What is typed. The bundle owns it while someone types; a new revision
    /// puts the app's in its place.
    var draft = ""
    var draftRevision = 0
    var files: [File] = []
    /// What was asked last here.
    var question: String?
    /// Its answer so far, as Markdown.
    var answer = ""
    var isWorking = false
    /// What the turn waits on the person for.
    var waiting: String?
    /// A word on the answer, where no turn runs.
    var note: String?
    /// What stands in the way.
    var problem: String?
    var textScale = 1.0
    /// `light`, `dark` or nil for the system's.
    var look: String?
    var words: Words?

    var showsExchange: Bool { question != nil }
}
#endif
