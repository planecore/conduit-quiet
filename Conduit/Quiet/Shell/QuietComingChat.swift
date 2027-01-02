import SwiftUI

/// A chat picked in the phone's menu, while the menu slides away. The chat
/// left isn't drawn meanwhile: the menu uncovered it for a moment before the
/// one picked took its place.
@MainActor @Observable
final class QuietComingChat {
    static let shared = QuietComingChat()

    private(set) var isComing = false
    /// The one coming is a new chat: its empty page shows at the tap, where
    /// upstream's shows once Hermes has the chat, a third of a second later.
    private(set) var isNew = false
    /// New Chat was tapped: the field takes the keyboard at the tap, turns to
    /// the new chat's own words, and stays on while Hermes makes the chat
    /// (ComposerBar). Upstream brings the keyboard once the chat is there,
    /// and has the composer off until then.
    private(set) var holdsField = false
    private var wait: Task<Void, Never>?
    private var fieldWait: Task<Void, Never>?

    /// The app has just been opened and hasn't settled on a chat yet: the
    /// last side chat, which upstream brings back first, isn't drawn for
    /// the moment before the main chat takes its place.
    private(set) var isLanding = QuietPreference.isOn
    private var landing: Task<Void, Never>?
    /// The saved chat a launch without Hermes ended on, with no copy of the
    /// main chat to show (`quietMissesMainChat`).
    private(set) var standsIn: String?
    /// That launch didn't know the bots either.
    private var knewNobody = false
    private var cover = QuietLaunchCover()
    private var opens: @MainActor () -> Bool = { AppState.quiet.quietOpenIsUnderWay }
    /// The launch is being looked at, so it has an end.
    var covers: Bool { isLanding && landing != nil }

    /// As long as a chat may take to come when nothing says it won't.
    private static var longestWait: Duration { look * looks }

    /// What New Chat was asked over, and how to tell what became of it.
    private var asked: Ask?

    private struct Ask {
        /// The chat that was open at the tap: still the open one when
        /// nothing makes a chat any more, Hermes made none.
        let over: String?
    }

    /// Whether a chat is still being made, and which one is open.
    typealias Making = @MainActor () -> (isUnderWay: Bool, chat: String?)

    /// `making` is asked now and then until the chat is there: upstream's
    /// marks for a New Chat don't all announce their changes, and one that
    /// fails says so nowhere.
    func askKeyboard(over chat: String?, making: Making? = nil) {
        holdsField = true
        asked = Ask(over: chat)
        fieldWait?.cancel()
        fieldWait = Task { [weak self] in
            var idle = 0
            for _ in 0..<Self.looks {
                guard (try? await Task.sleep(for: Self.look)) != nil else { return }
                guard let making, let self else { continue }
                let now = making()
                // Twice in a row: a New Chat that waited for a connection
                // is handed on to the one that makes it.
                idle = now.isUnderWay ? 0 : idle + 1
                if idle == 2 { return self.startEnded(chat: now.chat) }
            }
            self?.holdsField = false
        }
    }

    private static let look: Duration = .milliseconds(250)
    private static let looks = 80

    /// Another chat was picked instead.
    func dropKeyboardAsk() {
        fieldWait?.cancel()
        asked = nil
        if holdsField { holdsField = false }
    }

    private func releaseField(after delay: Duration) {
        fieldWait?.cancel()
        fieldWait = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            self?.holdsField = false
        }
    }

    /// Until the chat is open (`arrived`) or Hermes gave none (`gaveUp`).
    /// A clock ended this at 0.9 s, whatever had happened: on a slow
    /// connection the chat left came back under the new one's name, and a
    /// New Chat's field went back to the old chat's words while the person
    /// typed. The clock left is for an open that never says how it ended.
    func begin(new: Bool = false) {
        isComing = true
        if isNew != new { isNew = new }
        wait?.cancel()
        wait = Task { [weak self] in
            guard (try? await Task.sleep(for: new ? Self.longestWait : .seconds(4))) != nil else { return }
            self?.arrived()
        }
    }

    /// The open chat is another one. It doesn't end a launch: the first to
    /// come then is the chat that was kept, which can be a side chat, and it
    /// showed for the moment the main chat took to replace it. What does is
    /// in `landed` and `landsSoon`.
    func arrived() {
        wait?.cancel()
        wait = nil
        if isComing { isComing = false }
        if isNew { isNew = false }
        // The chat is there, and read for a moment yet.
        if holdsField { releaseField(after: .milliseconds(500)) }
    }

    /// Hermes made no chat: the one left shows again, with its own words.
    func gaveUp() {
        guard isNew || holdsField else { return }
        arrived()
        dropKeyboardAsk()
    }

    /// Nothing is making a chat any more, with `chat` the open one. Either
    /// the new chat came, and is read for a moment yet with the field held,
    /// or none did. A New Chat that never started (Hermes out of reach, a
    /// bot switch or a call in the way) is told here at the tap: waited
    /// for, it hid the open chat and held a field that sent nowhere for as
    /// long as the clock ran. And one that came was told "gave up" as it
    /// arrived, which let go of the field while it was typed in.
    func startEnded(chat: String?) {
        guard isNew || holdsField, let asked else { return }
        if asked.over != chat { arrived() } else { gaveUp() }
    }

    // MARK: Launch

    /// The shell is up: the cover ends on what comes of the main chat
    /// (`QuietLaunchCover`).
    func launched() { launched { AppState.quiet.quietLaunchOutlook(isOpening: $0) } }

    /// `outlook` is told whether the main chat is being opened.
    func launched(outlook: @escaping @MainActor (Bool) -> QuietLaunchCover.Outlook) {
        knewNobody = false
        guard isLanding, landing == nil else { return }
        landing = Task { [weak self] in
            while let self, self.isLanding {
                switch self.cover.looked(outlook(self.opens())) {
                case .stays: break
                case .asksAgain:
                    self.cover.asked()
                    AppState.quiet.openQuietMainChat()
                case .ends: self.landed()
                case .endsOutOfReach:
                    self.endedOutOfReach(on: AppState.quiet.quietChatOnScreenID, knowsBots: AppState.quiet.quietMainBot != nil)
                }
                guard (try? await Task.sleep(for: QuietLaunchCover.look)) != nil else { return }
            }
        }
    }

    func endedOutOfReach(on chat: String?, knowsBots: Bool) {
        standsIn = chat
        knewNobody = chat != nil && !knowsBots
        landed()
    }

    /// Whether the launch is over, asked once by the shell as the bots come:
    /// with the saved copy of a side chat on the screen, minutes ago maybe,
    /// the main chat would take its place under the person's eyes.
    func endedBeforeTheBotsCame() -> Bool {
        defer { knewNobody = false }
        return knewNobody
    }

    /// The launch has its chat, or the person chose something. The main chat
    /// shows as it opens, without waiting for this (`quietHidesChat`).
    func landed() {
        landing?.cancel()
        guard isLanding else { return }
        isLanding = false
        // The composer reads AppState when that announces a change.
        AppState.quiet.objectWillChange.send()
    }

    /// The main chat is asked for now, in the place of the one brought back:
    /// the cover stays while `isComing`, and for what may still bring it.
    func landsSoon(isComing: @escaping @MainActor () -> Bool) {
        guard isLanding else { return }
        opens = isComing
        cover.asked()
    }
}
