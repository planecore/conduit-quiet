import Foundation

/// Whether a chat that upstream uncovers behind another page is one to go to.
///
/// Upstream says "show the chat" by clearing `showSidebar`, its word for "the
/// chat is covered". It does so at the end of things that take a while: a bot
/// switch, a New Chat with another bot, a link's chat. Whatever of those was
/// already on its way when the person went to another page lands under that
/// page. Only something asked for after they went there brings the chat back.
struct QuietUncoverRule: Equatable {
    private(set) var chatShows = true
    /// The person left the chat while an open was on its way.
    private(set) var heldSince: Date?

    /// An open that never says it ended holds nothing past this.
    static let longestHold: TimeInterval = 20

    /// The person, or the shell for them, went to a page. Whatever is on
    /// its way at that moment was asked for before it.
    mutating func went(toChat: Bool, openIsUnderWay: Bool, now: Date = .now) {
        chatShows = toChat
        heldSince = toChat || !openIsUnderWay ? nil : now
    }

    /// Upstream uncovered the chat. True when the shell should show it.
    /// Reads `openIsUnderWay` as it is now: an open clears its own mark in
    /// the turn that uncovers, and is still the one that was held.
    mutating func uncovered(openIsUnderWay: Bool, now: Date = .now) -> Bool {
        guard !chatShows else { return false }
        defer { settle(openIsUnderWay: openIsUnderWay, now: now) }
        guard let heldSince, now.timeIntervalSince(heldSince) < Self.longestHold else { return true }
        return false
    }

    /// Nothing is on its way any more: the next uncover is a new request.
    mutating func settle(openIsUnderWay: Bool, now: Date = .now) {
        guard let heldSince else { return }
        if !openIsUnderWay || now.timeIntervalSince(heldSince) >= Self.longestHold { self.heldSince = nil }
    }
}

/// The one place that knows which page the person chose last. The shells
/// tell it of every move; `QuietShellDuties` asks it before following
/// upstream to the chat.
@MainActor
final class QuietPlaceGuard {
    static let shared = QuietPlaceGuard()

    private(set) var rule = QuietUncoverRule()
    /// Counts the moves, for what waits and acts only if none came since.
    private(set) var moves: UInt64 = 0
    /// Quiet's own opens that end by showing a chat (`quietOpening`).
    fileprivate(set) var ownOpens = 0

    var chatShows: Bool { rule.chatShows }

    func went(to place: QuietDestination, in appState: AppState) {
        moves &+= 1
        rule.went(toChat: place == .chat, openIsUnderWay: appState.quietOpenIsUnderWay)
    }

    func uncovered(in appState: AppState) -> Bool {
        rule.uncovered(openIsUnderWay: appState.quietOpenIsUnderWay)
    }

    func settle(in appState: AppState) {
        rule.settle(openIsUnderWay: appState.quietOpenIsUnderWay)
    }
}

extension AppState {
    /// Something that ends by showing a chat is on its way: upstream's own
    /// marks for a switch, a new chat, a Bot Chat, a link or a notification,
    /// and Quiet's opens that wait first.
    var quietOpenIsUnderWay: Bool {
        isProfileSwitching || isStartingNewChat || chatListSwitchingOpens > 0 || botChatOpening != nil
            || botChatOnItsWay != nil || chatScreenOpening != nil || explicitSessionOpenRequestID != nil
            || isOpeningNotificationSession || hasPendingExplicitNavigation || QuietPlaceGuard.shared.ownOpens > 0
    }

    /// A New Chat is being made, or waits for a connection or a bot to make it.
    var quietNewChatIsUnderWay: Bool {
        isStartingNewChat || showsPendingNewChat || newSessionCreationsInFlight > 0 || chatListSwitchingOpens > 0
            || widgetLaunchCoordinator.hasPendingRequest
    }

    /// The chat on screen may have no rows only because they aren't here
    /// yet: the app connects, changes bots or reads the chat again. Saying
    /// "What's on your mind?" or "No saved copy" then is saying it of a chat
    /// that shows a second later.
    var quietChatIsStillComing: Bool {
        quietIsSeenConnecting || isProfileSwitching || turnState == .synchronizing || botChatOpening != nil
            || botChatOnItsWay != nil || chatScreenOpening != nil || explicitSessionOpenRequestID != nil
            || isOpeningNotificationSession || QuietComingChat.shared.isLanding
    }

    /// A link, a notification, a widget or a call is taking the app to a
    /// chat of its own choosing.
    var quietRouteIsUnderWay: Bool {
        explicitSessionOpenRequestID != nil || isOpeningNotificationSession || hasPendingExplicitNavigation
            || quietScreenOpensElsewhere || linkedBotChatWaitingRequest != nil
    }

    /// A chat is opening that isn't the main chat of the bot in use. That
    /// one's open is the launch's own: taken for a route, it ended the
    /// launch's cover as it began, and the chat brought back showed for the
    /// half second the main chat took to come.
    private var quietScreenOpensElsewhere: Bool {
        guard let opening = chatScreenOpening else { return false }
        if case .botChat(let bot) = opening.target, Self.profilesMatch(bot, activeProfile) { return false }
        return true
    }

    /// Opens a chat without leaving the page the person is on: upstream
    /// uncovers the chat as it opens one, and this covers it again before
    /// the shell reads that as a request.
    func quietOpenUnderPage(_ open: () -> Void) {
        let stays = showSidebar && !QuietPlaceGuard.shared.chatShows
        open()
        if stays, !showSidebar { showSidebar = true }
    }

    /// Marks `work` as an open on its way for as long as it runs.
    func quietOpening<Result>(_ work: () async -> Result) async -> Result {
        QuietPlaceGuard.shared.ownOpens += 1
        defer { QuietPlaceGuard.shared.ownOpens -= 1 }
        return await work()
    }
}
