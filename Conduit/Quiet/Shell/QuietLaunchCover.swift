import Foundation

/// How long a launch keeps the chat brought back out of sight. It ends on
/// what came of the main chat; a clock of six seconds ended it, whatever had
/// happened, and on a slow connection a side chat showed first after all.
///
/// Looked at four times a second. What each case does, and for how long:
///
/// | The launch | The cover | At most |
/// | --- | --- | --- |
/// | The main chat is open, also as its saved copy | nothing is hidden | at once |
/// | The person, a link, a notification or a call chose something | ends | at once |
/// | The main chat is being opened | stays | `longest` |
/// | Conduit is connecting, or reads the bots | stays | `longest` |
/// | Connected after the open had given up | asks for the main chat once more | `longest` |
/// | There is no main chat, or Hermes refused it | ends | half a second |
/// | Hermes is out of reach, with no copy of the main chat | ends, and says so | half a second |
/// | Nobody can say (the bots couldn't be read, nothing connects) | ends | six seconds of that |
///
/// `longest` is for the whole launch, a second open included. Opens and
/// connections have time limits of their own, which end them well before.
struct QuietLaunchCover: Equatable {
    /// What a look at the app finds.
    enum Outlook: Equatable {
        /// The main chat is being opened.
        case opening
        /// Something is on its way that says what comes: the connection, or
        /// the list of bots.
        case waiting
        /// Nothing opens the main chat, and nothing will.
        case over
        /// As `over`, since Hermes can't be reached and no copy of the main
        /// chat is kept here.
        case outOfReach
        case unsaid
    }

    enum Verdict: Equatable { case stays, asksAgain, ends, endsOutOfReach }

    static let look: Duration = .milliseconds(250)
    /// One minute. Counted in looks, not by the clock, so a main thread busy
    /// laying a chat out doesn't run it down.
    static let longest = 240
    /// Six seconds.
    static let longestUnsaid = 24

    private var looks = 0
    private var idle = 0
    private var unsaid = 0
    private var last: Outlook?
    /// The main chat has been asked for, and may be once more.
    private var asks = 0

    mutating func asked() {
        asks += 1
        (idle, last) = (0, .opening)
    }

    mutating func looked(_ outlook: Outlook) -> Verdict {
        looks += 1
        defer { if outlook != .over { last = outlook } }
        if looks >= Self.longest { return outlook == .outOfReach ? .endsOutOfReach : .ends }
        switch outlook {
        case .opening, .waiting: idle = 0
        case .unsaid:
            idle = 0
            unsaid += 1
            if unsaid >= Self.longestUnsaid { return .ends }
        case .over, .outOfReach:
            idle += 1
            // Twice in a row: one open is handed on to another.
            guard idle >= 2 else { return .stays }
            if outlook == .outOfReach { return .endsOutOfReach }
            // The open waited for the connection, gave up, and then it came.
            if asks == 1, last == .waiting { return .asksAgain }
            return .ends
        }
        return .stays
    }
}

extension AppState {
    func quietLaunchOutlook(isOpening: Bool) -> QuietLaunchCover.Outlook {
        if quietMainChatIsOpen { return .over }
        // Before the open, which waits for the connection all the same.
        if quietCantReachHermes, quietMainBot.flatMap(keptBotChatOpenID) == nil { return .outOfReach }
        if isOpening { return .opening }
        if isRecoveringConnection { return .waiting }
        guard isConnected else { return quietCantReachHermes ? .over : .unsaid }
        guard quietMainBot == nil else { return .over }
        switch botModePhase {
        case .loading: return .waiting
        case .available, .gatewayUnsupported: return .over
        case .idle, .failed: return .unsaid
        }
    }

    /// The launch keeps the open chat out of sight, and the main chat is to
    /// take its place. Not before the shell is up: behind the sign-in
    /// nothing ends it.
    var quietLaunchHidesChat: Bool { QuietComingChat.shared.covers && !quietMainChatIsOpen }

    /// A launch without Hermes has ended on the saved copy of another chat,
    /// which is still the one on screen: the offline banner says why it
    /// isn't the main chat.
    var quietMissesMainChat: Bool { quietMissesMainChat(showing: QuietComingChat.shared.standsIn) }

    func quietMissesMainChat(showing chat: String?) -> Bool {
        chat != nil && chat == quietChatOnScreenID && quietMainBot != nil && !quietMainChatIsOpen
    }
}
