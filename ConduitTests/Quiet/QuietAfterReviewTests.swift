import XCTest
@testable import Conduit

/// How long Quiet waits before asking after Hermes again (`QuietReconnectPace`).
final class QuietReconnectPaceTests: XCTestCase {
    func testLookingGrowsSlowerUpToHalfAMinute() {
        var pace = QuietReconnectPace()
        XCTAssertEqual(pace.pause, 5)
        pace.foundNothing()
        XCTAssertEqual(pace.pause, 7.5)
        for _ in 0..<10 { pace.foundNothing() }
        XCTAssertEqual(pace.pause, QuietReconnectPace.slowestLook)
    }

    func testATryThatFailedWaitsLongerEachTimeUpToFiveMinutes() {
        var pace = QuietReconnectPace()
        // Something answers and Hermes isn't behind it: not five seconds again.
        pace.tryFailed()
        XCTAssertEqual(pace.pause, 60)
        pace.tryFailed()
        XCTAssertEqual(pace.pause, 120)
        for _ in 0..<5 { pace.tryFailed() }
        XCTAssertEqual(pace.pause, QuietReconnectPace.slowestTry)
    }

    func testTheWaitIsKeptWhileNothingAnswersBetweenTries() {
        var pace = QuietReconnectPace()
        pace.tryFailed()
        pace.tryFailed()
        pace.foundNothing()
        XCTAssertEqual(pace.pause, 120)
    }

    func testOnlyAConnectionStartsItOver() {
        var pace = QuietReconnectPace()
        pace.tryFailed()
        pace.connected()
        XCTAssertEqual(pace, QuietReconnectPace())
    }

    func testAGatewaysNothingBehindMeIsNoAnswer() {
        for status in [200, 204, 301, 302, 401, 403, 404, 405] { XCTAssertTrue(QuietReconnectPace.isAnswer(status: status), "\(status)") }
        for status in [500, 502, 503, 504, 521, 522, 523, 530] { XCTAssertFalse(QuietReconnectPace.isAnswer(status: status), "\(status)") }
    }

    func testSignInIsLeftOutOnlyWhenTheWayToHermesIsAllThatIsWrong() {
        for failure in [ConnectionFailure.hostNotFound, .unreachable, .connectionRefused, .timedOut, .offline, .localNetworkDenied] {
            XCTAssertTrue(AppState.quietIsOnlyOutOfReach(failure), "\(failure)")
        }
        // Refused by what stands in front of Hermes, or answered by something else.
        for failure in [ConnectionFailure.accessDenied, .dashboardUnavailable, .unexpectedServerResponse, .loginRequired, .unknown] {
            XCTAssertFalse(AppState.quietIsOnlyOutOfReach(failure), "\(failure)")
        }
        XCTAssertFalse(AppState.quietIsOnlyOutOfReach(nil))
    }
}

/// Each window's page is its own (`QuietPlaces`).
final class QuietPlacesTests: XCTestCase {
    private let first = UUID(), second = UUID()

    func testANewShellStartsOnItsOwnPage() {
        var places = QuietPlaces()
        places.appeared(first, onChat: true)
        places.went(toChat: false, openIsUnderWay: false, in: first)
        XCTAssertFalse(places.chatShows)
        // The window is closed on the Feed and opened again, on the chat.
        places.left(first)
        places.appeared(second, onChat: true)
        XCTAssertTrue(places.chatShows)
        XCTAssertTrue(places.chatShows(in: second))
        // Upstream covering the chat there isn't taken for the Feed's doing.
        XCTAssertFalse(places.uncovered(openIsUnderWay: false, in: second))
    }

    func testAShellThatWasNeverToldItLeftDoesntSpeakForTheNewOne() {
        var places = QuietPlaces()
        places.appeared(first, onChat: true)
        places.went(toChat: false, openIsUnderWay: false, in: first)
        places.appeared(second, onChat: true)
        XCTAssertEqual(places.front, second)
        XCTAssertTrue(places.chatShows)
        XCTAssertFalse(places.chatShows(in: first))
    }

    func testOneWindowsPageHoldsNothingInAnother() {
        var places = QuietPlaces()
        places.appeared(first, onChat: true)
        places.appeared(second, onChat: true)
        let start = Date(timeIntervalSince1970: 1_000)
        // A bot switch is out; the person goes to the Feed in the first.
        places.went(toChat: false, openIsUnderWay: true, in: first, now: start)
        XCTAssertFalse(places.uncovered(openIsUnderWay: false, in: first, now: start.addingTimeInterval(1)))
        XCTAssertTrue(places.chatShows(in: second))
        XCTAssertFalse(places.chatShows(in: first))
    }

    func testTheShellUsedLastSpeaksForWhatIsNoWindows() {
        var places = QuietPlaces()
        places.appeared(first, onChat: true)
        places.appeared(second, onChat: true)
        places.went(toChat: false, openIsUnderWay: false, in: first)
        XCTAssertEqual(places.front, first)
        XCTAssertFalse(places.chatShows)
        places.left(first)
        XCTAssertEqual(places.front, second)
        XCTAssertTrue(places.chatShows)
    }

    func testWithNoShellTheChatCountsAsShown() {
        XCTAssertTrue(QuietPlaces().chatShows)
        XCTAssertNil(QuietPlaces().front)
    }
}

/// A New Chat that never starts, and one that arrives (`QuietComingChat`).
@MainActor
final class QuietComingChatTests: XCTestCase {
    func testANewChatThatNeverStartedShowsTheChatLeftAtOnce() {
        let coming = QuietComingChat()
        coming.askKeyboard(over: "open")
        coming.begin(new: true)
        XCTAssertTrue(coming.isNew)
        XCTAssertTrue(coming.holdsField)
        // Hermes out of reach: upstream started nothing, the same chat is open.
        coming.startEnded(chat: "open")
        XCTAssertFalse(coming.isComing)
        XCTAssertFalse(coming.isNew)
        XCTAssertFalse(coming.holdsField)
    }

    func testTheNewChatsFieldIsHeldAMomentAfterItArrives() async {
        let coming = QuietComingChat()
        coming.askKeyboard(over: "open")
        coming.begin(new: true)
        // The shell sees the new chat, then the start ending.
        coming.arrived()
        coming.startEnded(chat: "new")
        XCTAssertFalse(coming.isNew)
        XCTAssertTrue(coming.holdsField, "the field is read for a moment yet")
        try? await Task.sleep(for: .milliseconds(900))
        XCTAssertFalse(coming.holdsField)
    }

    func testTheStartEndingFirstStillCountsAsArrived() {
        let coming = QuietComingChat()
        coming.askKeyboard(over: nil)
        coming.begin(new: true)
        coming.startEnded(chat: "new")
        XCTAssertFalse(coming.isNew)
        XCTAssertTrue(coming.holdsField)
    }

    func testItAsksWhatBecameOfAStartThatSaysNothing() async {
        let coming = QuietComingChat()
        var isUnderWay = true
        coming.askKeyboard(over: "open") { (isUnderWay, "open") }
        coming.begin(new: true)
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(coming.isNew, "still being made")
        // The switch to the other bot was refused, and nothing announced it.
        isUnderWay = false
        try? await Task.sleep(for: .milliseconds(900))
        XCTAssertFalse(coming.isNew)
        XCTAssertFalse(coming.holdsField)
    }

    func testAnotherChatPickedMeanwhileIsNotGivenUpOn() {
        let coming = QuietComingChat()
        coming.askKeyboard(over: "open")
        coming.dropKeyboardAsk()
        coming.begin()
        coming.startEnded(chat: "open")
        XCTAssertTrue(coming.isComing)
    }
}

/// What the Watch makes of the chat the iPhone sends (`QuietWatchRules`).
final class QuietWatchRulesTests: XCTestCase {
    private func mine(_ id: String, _ text: String = "Book it") -> QuietWatchWire.Message { .init(id: id, isMine: true, text: text) }
    private func reply(_ id: String, aside: Bool = false) -> QuietWatchWire.Message {
        .init(id: id, isMine: false, text: "Words", isAside: aside ? true : nil)
    }

    func testOneTapForAReplyAndNoneForWhatIsSaidOnTheWay() {
        var rules = QuietWatchRules()
        XCTAssertFalse(rules.taps(for: [mine("1")]))
        // Four steps, a line before each, then the reply.
        var taps = 0
        for step in 2...5 where rules.taps(for: [mine("1"), reply("\(step)", aside: true)]) { taps += 1 }
        XCTAssertEqual(taps, 0)
        XCTAssertTrue(rules.taps(for: [mine("1"), reply("6")]))
        // The same rows at the next polls.
        XCTAssertFalse(rules.taps(for: [mine("1"), reply("6")]))
        XCTAssertFalse(rules.taps(for: [mine("1"), reply("6")]))
    }

    func testNoTapForWhatWasThereWhenTheChatOpened() {
        var rules = QuietWatchRules()
        XCTAssertFalse(rules.taps(for: [mine("1"), reply("2")]))
        XCTAssertFalse(rules.taps(for: [mine("1"), reply("2")]))
        XCTAssertTrue(rules.taps(for: [mine("1"), reply("2"), mine("3"), reply("4")]))
    }

    func testNoTapForThePersonsOwnMessage() {
        var rules = QuietWatchRules()
        XCTAssertFalse(rules.taps(for: [reply("1")]))
        XCTAssertFalse(rules.taps(for: [reply("1"), mine("2")]))
    }

    func testAReplyWithNoMessageBeforeItTapsToo() {
        var rules = QuietWatchRules()
        XCTAssertFalse(rules.taps(for: [mine("1"), reply("2")]))
        // A job's result, written into the chat by itself.
        XCTAssertTrue(rules.taps(for: [mine("1"), reply("2"), reply("3")]))
    }

    func testAMessageGivenUpOnThatIsInTheChatIsNoLongerUnsent() {
        let unsent = mine("local", "Book the 9:40 train")
        // Conduit closed on the iPhone as it went out, and Hermes had it.
        XCTAssertTrue(QuietWatchRules.went(unsent, since: "1", in: [mine("1"), reply("2"), mine("3", "Book the 9:40 train")]))
        // Nothing new of the person's: it didn't go.
        XCTAssertFalse(QuietWatchRules.went(unsent, since: "1", in: [mine("1"), reply("2")]))
        XCTAssertFalse(QuietWatchRules.went(unsent, since: nil, in: []))
        // Something else, sent from the iPhone meanwhile.
        XCTAssertFalse(QuietWatchRules.went(unsent, since: "1", in: [mine("1"), mine("3", "Never mind")]))
    }

    func testARecordingWhoseWordsArentKnownIsNotTakenForAnyOtherMessage() {
        XCTAssertFalse(QuietWatchRules.went(mine("local", ""), since: "1", in: [mine("1"), mine("3", "Sent from the iPhone")]))
    }

    func testItsWordsAreComparedAsTheChatShowsThem() {
        // The chat's copy is plain speech, and cut when long.
        let long = String(repeating: "word ", count: 400)
        XCTAssertTrue(QuietWatchRules.went(mine("local", long), since: nil, in: [mine("3", String(long.prefix(1_600)) + "…")]))
        XCTAssertTrue(QuietWatchRules.went(mine("local", "**Yes**, book it!"), since: nil, in: [mine("3", "Yes, book it!")]))
    }

    func testTheChatOpenedBeforeTheBotsAreKnownGoesOnAsTheMainBots() {
        // A complication's chat, recording: the list arriving doesn't close
        // it, and it is the main bot's, not whichever is open on the iPhone.
        XCTAssertEqual(QuietWatchRules.bot(ofChatWith: "", in: ["work", "home"]), "work")
        XCTAssertNil(QuietWatchRules.bot(ofChatWith: "gone", in: ["work", "home"]), "its bot is gone: it closes")
        XCTAssertEqual(QuietWatchRules.bot(ofChatWith: "home", in: ["work", "home"]), "home")
    }

    func testAnAsideIsMarkedForTheWatchAndAReplyIsNot() throws {
        func row(_ id: String, _ role: MessageRole, _ text: String, aside: ChatMessage.Aside? = nil) -> ChatMessage {
            var row = ChatMessage(id: id, role: role, content: text, timestamp: "")
            row.aside = aside
            return row
        }
        let shown = QuietWatchChats.shown([
            row("1", .user, "Book it"), row("2", .assistant, "Looking now", aside: .beforeTool),
        ])
        XCTAssertEqual(shown.map(\.isAside), [nil, true])
        let done = QuietWatchChats.shown([
            row("1", .user, "Book it"), row("2", .assistant, "Looking now", aside: .beforeTool), row("3", .assistant, "Booked"),
        ])
        XCTAssertEqual(done.map(\.id), ["1", "3"])
        XCTAssertNil(done[1].isAside)
        // An older Watch app reads the same message, and a newer one an older iPhone's.
        let wire = try JSONEncoder().encode(QuietWatchWire.Message(id: "3", isMine: false, text: "Booked"))
        XCTAssertFalse(String(decoding: wire, as: UTF8.self).contains("isAside"))
        XCTAssertNil(try JSONDecoder().decode(QuietWatchWire.Message.self, from: wire).isAside)
    }
}

/// Small rules the review asked for.
final class QuietAfterReviewSmallRulesTests: XCTestCase {
    func testOnlyWhatPutsARunIntoABotsChatIsTakenOutOfAJobsDelivery() {
        XCTAssertEqual(QuietJobDigestSource.deliverOutOfChat("bot-chat"), "local")
        XCTAssertEqual(QuietJobDigestSource.deliverOutOfChat("Bot-Chat:home"), "local")
        // Hermes reads a list: beside `local`, `bot-chat` still writes into the chat.
        XCTAssertEqual(QuietJobDigestSource.deliverOutOfChat("local,bot-chat"), "local")
        XCTAssertEqual(QuietJobDigestSource.deliverOutOfChat("local, telegram ,bot-chat:home"), "local,telegram")
        XCTAssertEqual(QuietJobDigestSource.deliverOutOfChat("telegram,bot-chat"), "telegram")
        // What the person set besides is left as it is.
        XCTAssertNil(QuietJobDigestSource.deliverOutOfChat("local,telegram"))
        XCTAssertNil(QuietJobDigestSource.deliverOutOfChat("telegram"))
        XCTAssertNil(QuietJobDigestSource.deliverOutOfChat("origin"))
        XCTAssertNil(QuietJobDigestSource.deliverOutOfChat("local"))
        XCTAssertNil(QuietJobDigestSource.deliverOutOfChat(" Local "))
        XCTAssertNil(QuietJobDigestSource.deliverOutOfChat(nil))
        XCTAssertNil(QuietJobDigestSource.deliverOutOfChat(""))
    }

    func testAJobThatIsNoLongerAListsIsForgotten() throws {
        let suite = "QuietAfterReviewSmallRulesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let here = UUID()
        QuietJobDigestSource.keep("job-1", as: .ideas, dashboard: here, in: defaults)
        QuietJobDigestSource.keep("job-2", as: .feed, dashboard: here, in: defaults)
        QuietJobDigestSource.forget(jobID: "job-1", dashboard: here, in: defaults)
        XCTAssertNil(QuietJobDigestSource.keptKind(jobID: "job-1", dashboard: here, in: defaults))
        XCTAssertEqual(QuietJobDigestSource.keptKind(jobID: "job-2", dashboard: here, in: defaults), .feed)
        // One that was never kept changes nothing.
        QuietJobDigestSource.forget(jobID: "job-9", dashboard: here, in: defaults)
        XCTAssertEqual(QuietJobDigestSource.keptKind(jobID: "job-2", dashboard: here, in: defaults), .feed)
    }

    func testAMergedRowsNoteAloneKeepsTheRowsPlace() {
        var row = ChatMessage(id: "7", role: .system, content: "[one]\nfirst\n[two]\nsecond", timestamp: "now")
        row.rawContent = "raw"
        let part = QuietHostNotes.row(row, holding: "[two]\nsecond")
        XCTAssertEqual(part.id, "7")
        XCTAssertEqual(part.content, "[two]\nsecond")
        XCTAssertNil(part.rawContent)
        XCTAssertEqual(part.timestamp, "now")
    }

    func testASentMessageStopsUnderTheNamesSecondLineAtEveryTextSize() {
        XCTAssertEqual(QuietHeaderRoom.line - QuietHeaderRoom.foot + QuietHeaderRoom.gap, 26)
        let line = UIFontMetrics(forTextStyle: .footnote).scaledValue(for: QuietHeaderRoom.line)
        XCTAssertEqual(TranscriptScroller.quietPhoneTopGap, line - QuietHeaderRoom.foot + QuietHeaderRoom.gap)
    }
}
