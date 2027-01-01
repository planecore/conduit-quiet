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
    /// The key being handled comes once more, before any other, to whoever
    /// has the cursor by then. Answers if it does.
    case keyAgain
    /// Brings the app's own windows forward.
    case activate
    case quit
}

/// Whose something is: one bot, on one Hermes, for one sign-in there. What a
/// panel holds (words, files, a question and its answer, a side chat) belongs
/// to one of these and crosses with it, both ways. Two Hermes can have a bot
/// by the same name, and a bot's place can be taken by another while someone
/// types.
struct QuietKitOwner: Codable, Hashable {
    var dashboard: UUID?
    /// Moves on with each sign-out.
    var account: UInt64 = 0
    var bot = ""
}

/// From the bundle.
enum QuietKitEvent: Codable {
    case recorded(QuietHotKey?)
    // Quick Chat
    case quickOpened
    case quickClosed
    /// Always with whose words and files the panel held as it was done.
    case quick(QuietKitQuickAct, of: QuietKitOwner)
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

/// What is done in Quick Chat.
enum QuietKitQuickAct: Codable, Equatable {
    case draft(String)
    case send(String)
    /// So many files are on their way here, which their app writes only once
    /// they are dropped; or, with a minus, no longer are.
    case reading(Int)
    case attach([QuietKitFile])
    /// One on its way never came.
    case unreadable
    /// The picture asked for couldn't be taken.
    case noPicture
    case detach(String)
    case pickBot(String)
    case pickSide(Bool)
    case stop
    case open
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
    /// Whose all of this is.
    var owner = QuietKitOwner()
    var bot: String { owner.bot }
    /// Not the bot's main chat: a new one, or one made here already.
    var isSide = false
    var isSideMade = false
    /// What the empty field says, which names whom it goes to.
    var placeholder = ""
    /// What is typed. The bundle has it while someone types (`QuietQuickWords`).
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

/// Whose words stand in Quick Chat's field. The field is the typist's until
/// the app says otherwise with a new revision, or until the panel is with
/// another owner: then the words there are that one's, whatever was typed.
struct QuietQuickWords {
    private(set) var owner = QuietKitOwner()
    private var revision = 0

    /// What the field says from now on; nil leaves it as it is.
    mutating func take(_ next: QuietKitQuick) -> String? {
        guard next.owner != owner || next.draftRevision != revision else { return nil }
        owner = next.owner
        revision = next.draftRevision
        return next.draft
    }
}
#endif
