import SwiftUI
import XCTest
@testable import Conduit

final class QuietAdapterTests: XCTestCase {
    // MARK: Sidebar

    private func chat(_ id: String, _ source: SessionSource = .chat, archived: Bool = false,
                      title: String? = nil) -> SessionSummary {
        SessionSummary(id: id, storedSessionId: id, alternateIds: [], title: title ?? id, model: "", updatedLabel: "",
                       profile: nil, source: source, isActive: false, isArchived: archived, lineageRootId: nil)
    }

    private func split(_ chats: [SessionSummary], children: Set<String> = [], pinned: Set<String> = [],
                       unread: Set<String> = []) -> (channels: [QuietSidebarContent.Channel],
                                                     sideChats: [QuietSidebarContent.SideChat]) {
        QuietSidebarContent.split(
            chats, category: { $0.source }, isChild: { children.contains($0.id) },
            isPinned: { pinned.contains($0.id) }, isUnread: { unread.contains($0.id) }, isOpen: { _ in false }
        )
    }

    func testPinnedSideChatsComeFirstAndTheRestKeepHermesOrder() {
        let rows = split([chat("a"), chat("b"), chat("c"), chat("d")], pinned: ["c", "d"])
        XCTAssertEqual(rows.sideChats.map(\.id), ["c", "d", "a", "b"])
        XCTAssertEqual(rows.sideChats.map(\.isPinned), [true, true, false, false])
    }

    func testPlatformsBecomeOneChannelEachUnreadWhenAnyOfTheirChatsIs() {
        let rows = split([chat("t1", .telegram), chat("t2", .telegram), chat("w", .whatsapp), chat("a")], unread: ["t2"])
        XCTAssertEqual(rows.channels.map(\.source), [.telegram, .whatsapp])
        XCTAssertEqual(rows.channels.map(\.isUnread), [true, false])
        XCTAssertEqual(rows.sideChats.map(\.id), ["a"])
    }

    func testSettingsListsTheSameChannelsAsTheSidebar() {
        let chats = [chat("w", .whatsapp), chat("t", .telegram), chat("old", .discord, archived: true),
                     chat("a"), chat("t2", .telegram), chat("cron", .cron)]
        let channels = QuietSidebarContent.listedChannels(chats, category: { $0.source })
        XCTAssertEqual(channels, split(chats).channels.map(\.source))
        XCTAssertEqual(channels, [.telegram, .whatsapp])
    }

    func testScheduledRunsArchivedAndNestedChatsAreLeftOut() {
        let rows = split([chat("cron", .cron), chat("old", archived: true), chat("child"), chat("a")], children: ["child"])
        XCTAssertEqual(rows.sideChats.map(\.id), ["a"])
        XCTAssertTrue(rows.channels.isEmpty)
    }

    func testATitleIsOneLine() {
        XCTAssertEqual(split([chat("a", title: "First\nsecond")]).sideChats.first?.title, "First second")
    }

    // MARK: Status line

    func testWhatNeedsThePersonComesBeforeWhatRuns() {
        XCTAssertEqual(QuietStatusLine.resolve(waiting: 1, chatIsBusy: true, workstreams: 3), .needsYou(1))
        XCTAssertEqual(QuietStatusLine.resolve(waiting: 0, chatIsBusy: true, workstreams: 1), .working(2))
        XCTAssertEqual(QuietStatusLine.resolve(waiting: 0, chatIsBusy: false, workstreams: 0), .idle)
        XCTAssertNil(QuietStatusLine.idle.text)
    }

    // MARK: Closing question

    func testAClosingQuestionStandsApart() {
        let split = QuietClosingQuestion.split("All booked.\n\nWant a reminder?")
        XCTAssertEqual(split?.body, "All booked.")
        XCTAssertEqual(split?.question, "Want a reminder?")
        XCTAssertEqual(QuietClosingQuestion.split("זה טקסט.\n\nלהמשיך?")?.question, "להמשיך?")
    }

    func testWhatIsNotAPlainClosingQuestionStaysWhole() {
        for text in [
            "Want a reminder?", "All booked.\n\nBye.", "Pick:\n\n- one?", "Pick:\n\n2. two?",
            "```\na\n\nb?", "All booked.\n\nWhy?\nBecause?", "All booked.\n\n> really?", "",
        ] {
            XCTAssertNil(QuietClosingQuestion.split(text), text)
        }
    }

    // MARK: Layout

    func testTheDuoAndOtherDevicesGetTheirLayouts() {
        let strip = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)
        let cover = QuietLayout(size: CGSize(width: 382, height: 644), insets: strip, isPhone: true)
        XCTAssertFalse(cover.isOpen)
        XCTAssertNotNil(cover.strip)
        XCTAssertEqual(cover.railInset, 0)
        XCTAssertEqual(cover.drawerWidth / 466, 0.65, accuracy: 0.01)

        XCTAssertTrue(QuietLayout(size: CGSize(width: 867, height: 635), insets: strip, isPhone: true).isOpen)

        let phone = QuietLayout(size: CGSize(width: 402, height: 781),
                                insets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0), isPhone: true)
        XCTAssertFalse(phone.isOpen)
        XCTAssertNil(phone.strip)
        XCTAssertTrue(phone.usesTabBar, "a regular iPhone gets the system's tab bar")
        XCTAssertEqual(phone.railInset, 0)
        XCTAssertFalse(cover.usesTabBar)
        XCTAssertTrue(cover.isDuo)
        XCTAssertTrue(
            QuietLayout(size: CGSize(width: 466, height: 644), insets: EdgeInsets(), isPhone: true, isFoldable: true).isDuo,
            "a Duo keeps its shell while its strip is away"
        )

        let bars = EdgeInsets(top: 98, leading: 0, bottom: 34, trailing: 0)
        let upright = QuietLayout(size: CGSize(width: 669, height: 819), insets: bars, isPhone: true)
        XCTAssertTrue(upright.isDuo && !upright.usesTabBar, "also when the app starts there")
        XCTAssertTrue(upright.isUpright, "an open Duo held upright has its buttons at the top")
        XCTAssertFalse(upright.isOpen)
        XCTAssertFalse(cover.isUpright)
        XCTAssertFalse(
            QuietLayout(size: CGSize(width: 466, height: 644), insets: EdgeInsets(), isPhone: true, isFoldable: true).isUpright
        )

        let sideways = QuietLayout(size: CGSize(width: 750, height: 382),
                                   insets: EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 62), isPhone: true)
        XCTAssertFalse(sideways.isOpen, "a phone on its side is too short for three columns")

        let pad = QuietLayout(size: CGSize(width: 1_032, height: 1_332),
                              insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), isPhone: false)
        XCTAssertTrue(pad.isOpen)
        XCTAssertFalse(pad.usesTabBar)
        XCTAssertFalse(pad.isDuo)
        XCTAssertEqual(pad.railInset, 60)
    }

    /// The cover's measures: 374 is the keyboard's top, 283 the first button's
    /// middle under a Live Activity, 203 without one.
    func testAShortStripGetsTwoButtonsOverTheKeyboard() {
        let pairTop = QuietWatchesStrip.pairTop
        XCTAssertEqual(pairTop(283, 374, true), 259, "iOS would fold all three")
        XCTAssertNil(pairTop(198, 374, true), "three fit")
        XCTAssertEqual(pairTop(198, 374, false), 259, "an activity came meanwhile: clear of the clock it pushed down")
        XCTAssertNil(pairTop(300, 374, true), "not even two fit: iOS's menu")

        let strip = V2StatusStrip(insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), isPhone: true)
        XCTAssertEqual(strip?.holds(CGPoint(x: 418, y: 283), in: 466), true)
        XCTAssertEqual(strip?.holds(CGPoint(x: 19, y: 19), in: 466), false, "a folded button's place is its own corner's")
    }

    @MainActor
    func testRepliesOfferedBeforeAreKeptForTheNextVisit() {
        let kept = QuietKeptReplies()
        for index in 0...QuietKeptReplies.limit { kept.keep(["\(index)"], for: "m\(index)") }
        XCTAssertNil(kept.replies["m0"])
        XCTAssertEqual(kept.replies.count, QuietKeptReplies.limit)
        kept.keep(["again"], for: "m1")
        kept.keep(["new"], for: "new")
        XCTAssertEqual(kept.replies["m1"], ["again"])
        XCTAssertNil(kept.replies["m2"])
    }

    func testTheLeftOfTwoAppsKeepsItsStripBesideTheDrawer() {
        // As iOS reports it: the window says nothing, the bars inside do.
        let left = QuietLayout(size: CGSize(width: 469, height: 635),
                               insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0), isPhone: true,
                               isFoldable: true, leadingBar: 84)
        XCTAssertNil(left.strip)
        XCTAssertFalse(left.usesTabBar)
        XCTAssertTrue(left.pagesSlide)
        XCTAssertEqual(left.leadingStrip, 84)
        // Some of the page stays in sight beside the drawer.
        XCTAssertEqual(left.drawerWidth, 285)
        let right = QuietLayout(size: CGSize(width: 382, height: 635),
                                insets: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84), isPhone: true,
                                isFoldable: true, leadingBar: 0)
        XCTAssertEqual(right.leadingStrip, 0)

        let insets = EdgeInsets(top: 0, leading: 84, bottom: 0, trailing: 0)
        let room = CGRect(x: 84, y: 0, width: 382, height: 635)
        let cut = QuietCardShape(radius: 0, insets: insets, x: 84 + 283, isCutOut: true, sparesStrip: true).path(in: room)
        XCTAssertFalse(cut.contains(CGPoint(x: 40, y: 300), eoFill: true), "the strip")
        XCTAssertTrue(cut.contains(CGPoint(x: 90, y: 300), eoFill: true), "the sidebar")
        XCTAssertTrue(cut.contains(CGPoint(x: 360, y: 300), eoFill: true), "up to where the page starts")
        XCTAssertFalse(cut.contains(CGPoint(x: 370, y: 300), eoFill: true), "the page")
    }

    func testTheComposerStandsOnTheRailsFootAndOverTheKeyboard() {
        XCTAssertEqual(34 + QuietComposerMetrics.composerFoot(safeArea: 34), QuietComposerMetrics.railFoot(safeArea: 34))
        XCTAssertEqual(QuietComposerMetrics.composerFoot(safeArea: 336), QuietComposerMetrics.keyboardMargin)
        XCTAssertEqual(QuietComposerMetrics.composerFoot(safeArea: 0), QuietComposerMetrics.railFoot(safeArea: 0))
    }

    // MARK: Identity and preference

    func testEveryTargetFindsTheSameApp() {
        for ending in [""] + QuietAppIdentity.extensionSuffixes {
            XCTAssertEqual(QuietAppIdentity.appBundleID(running: "com.example.quiet" + ending), "com.example.quiet", ending)
        }
        XCTAssertEqual(QuietAppIdentity.appBundleID(running: nil), QuietAppIdentity.upstreamBundleID)
    }

    func testTheSavedChoiceWinsOverTheDefault() throws {
        let name = "QuietAdapterTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(QuietPreference.isOn(in: defaults), QuietPreference.defaultValue)
        defaults.set(true, forKey: QuietPreference.key)
        XCTAssertTrue(QuietPreference.isOn(in: defaults))
        defaults.set(false, forKey: QuietPreference.key)
        XCTAssertFalse(QuietPreference.isOn(in: defaults))
    }

    func testQuietsChatLookLeavesTheRestOfTheSettingsAlone() {
        var saved = ProfileDisplayPreferences()
        saved.showReasoning.toggle()
        let shown = QuietChatDisplay.applied(to: saved)
        XCTAssertTrue(shown.foldsProgressNotes)
        XCTAssertFalse(shown.openRunningSteps)
        XCTAssertEqual(shown.showReasoning, saved.showReasoning)
        XCTAssertEqual(shown.showReviews, saved.showReviews)
    }

    func testAToolsLineNeverShowsRawJSON() {
        let call = ToolActivity(id: "t", name: "tool_call", input: #"{"calls":[{"name":"calendar","arguments":{}}]}"#,
                                output: #"{"events":[]}"#, status: .complete)
        let shown = QuietToolRow.subject(of: call, label: ChatStepLabel(toolName: call.name, input: call.input))
        XCTAssertFalse(shown?.contains("{") ?? false)
        let command = ToolActivity(id: "t", name: "terminal", input: #"{"command":"ls ~"}"#, output: "a", status: .complete)
        XCTAssertEqual(QuietToolRow.subject(of: command, label: ChatStepLabel(toolName: command.name, input: command.input)), "ls ~")
    }

    // MARK: Lock Screen

    func testOnlyLongWorkOrAWaitTakesTheLockScreen() {
        func shows(_ phase: HermesTurnPhase, tools: Int = 0, age: TimeInterval) -> Bool {
            QuietLongTurns.isWorthShowing(.init(phase: phase, tools: tools), age: age)
        }
        XCTAssertFalse(shows(.thinking, age: 4))
        XCTAssertFalse(shows(.tool, tools: 1, age: 8))
        XCTAssertTrue(shows(.tool, tools: 3, age: 8))
        XCTAssertTrue(shows(.writing, age: 25))
        XCTAssertTrue(shows(.approval, age: 2))
        XCTAssertFalse(shows(.done, tools: 9, age: 90))
    }

    @MainActor
    func testATurnThatEndsBeforeLeavingNeverTakesTheLockScreen() {
        let turns = QuietLongTurns()
        var started: [String] = []
        turns.hold(["quick"], profile: nil, dashboardID: nil, events: []) { _, _ in started.append("quick") }
        turns.leaving()
        XCTAssertEqual(started, [])
        turns.hold(["waits"], profile: nil, dashboardID: nil, events: [.toolStart(sessionId: "waits", toolName: "clarify", toolInput: nil)]) { _, _ in
            started.append("waits")
        }
        turns.leaving()
        turns.leaving()
        XCTAssertEqual(started, ["waits"])

        // Ended while the app was away, with no event to say so.
        turns.hold(["ended"], profile: nil, dashboardID: nil, events: [.toolStart(sessionId: "ended", toolName: "clarify", toolInput: nil)]) { _, _ in
            started.append("ended")
        }
        XCTAssertFalse(turns.reconcile(liveSessionIDs: [], profile: "another", dashboardID: nil))
        turns.hasEnded = { $0.contains("ended") }
        turns.leaving()
        XCTAssertEqual(started, ["waits"])
    }

    @MainActor
    func testATurnBackFromTheLockScreenReturnsThereOnlyIfItStillRuns() {
        let turns = QuietLongTurns()
        var started: [String] = []
        for id in ["over", "going"] {
            turns.takeBack([id], profile: "work", dashboardID: nil, startedAt: Date().addingTimeInterval(-300),
                           state: .init(phase: .tool, tools: 9), now: Date().addingTimeInterval(-60)) { _, _ in started.append(id) }
        }
        XCTAssertEqual(turns.unconfirmedProfiles, ["work"])
        turns.leaving()
        XCTAssertEqual(started, [], "nobody said they still run")
        XCTAssertFalse(turns.reconcile(liveSessionIDs: ["going"], profile: "work", dashboardID: nil))
        XCTAssertEqual(turns.unconfirmedProfiles, [])
        turns.leaving()
        XCTAssertEqual(started, ["going"])
        turns.takeBack(["done"], profile: "work", dashboardID: nil, startedAt: Date(), state: .init(phase: .done)) { _, _ in }
        XCTAssertEqual(turns.unconfirmedProfiles, [])
    }

    // MARK: Contacts

    func testEveryoneJoinsThePeoplePickedAndLeavesWithoutThem() {
        func person(_ id: String, phone: Bool = true, relation: String? = nil) -> PhonePerson {
            var person = PhonePerson(id: id, name: id, relation: relation)
            if phone { person.phones = [.init(number: "1", label: nil)] }
            return person
        }
        let picked = [person("relative", relation: "relative"), person("other")]
        let all = (0..<300).map { person("c\($0)", phone: $0 >= 150) } + [person("other")]
        let shared = QuietEveryone.merged(all, into: picked, added: [])
        XCTAssertEqual(shared.people.count, PhonePerson.maximum)
        XCTAssertEqual(Array(shared.people.prefix(2)), picked)
        // The host's limit cuts the emptier cards.
        XCTAssertEqual(shared.people.filter { !$0.phones.isEmpty }.count, 152)
        XCTAssertFalse(shared.added.contains("other"))
        XCTAssertEqual(QuietEveryone.withoutAdded(shared.people, added: shared.added), picked)
        // Deleted from Contacts, then gone here too.
        XCTAssertEqual(QuietEveryone.merged([person("c200")], into: shared.people, added: shared.added).people.map(\.id),
                       ["relative", "other", "c200"])
    }

    private func person(_ id: String, phone: Bool = true) -> PhonePerson {
        var person = PhonePerson(id: id, name: id)
        if phone { person.phones = [.init(number: "1", label: nil)] }
        return person
    }

    func testWhoeverAMessageNamesTakesAPlaceAmongThe200() {
        func named(_ name: String, nickname: String? = nil) -> PhonePerson {
            var one = person(name)
            one.name = name
            one.nickname = nickname
            return one
        }
        let people = [named("פלוני אלמוני"), named("פלוני כלשהו"), named("Joël Smith"), named("Al Wu"), named("Rebecca Stone", nickname: "Bex")]
        func found(_ text: String) -> [String] { QuietEveryone.named(in: text, among: people).map(\.name) }
        XCTAssertEqual(found("הודעה לפלוני אלמוני").first, "פלוני אלמוני", "the full name first")
        XCTAssertEqual(Set(found("ושל פלוני?")), ["פלוני אלמוני", "פלוני כלשהו"])
        XCTAssertEqual(found("text joel"), ["Joël Smith"])
        XCTAssertEqual(found("Lunch with bex"), ["Rebecca Stone"])
        XCTAssertEqual(found("al dente"), [], "two letters alone say too little")
        XCTAssertEqual(found("Al Wu's number"), ["Al Wu"])
        XCTAssertEqual(found("What's the weather?"), [])

        let all = (0..<300).map { person("c\($0)", phone: $0 < 250) }
        let shared = QuietEveryone.merged(all, into: [], added: [], named: ["c299"]).people
        XCTAssertEqual(shared.count, PhonePerson.maximum)
        XCTAssertEqual(shared.first?.id, "c299", "however little its card says")
    }

    // MARK: Activity

    private func message(_ approval: ApprovalActivity) -> ChatMessage {
        ChatMessage(id: "row", role: .approval, content: "", timestamp: "1", approval: approval, reactions: [])
    }

    private func approval(_ status: ApprovalActivity.Status, choices: [String]? = nil) -> ApprovalActivity {
        ApprovalActivity(sessionId: "s", requestId: "r", command: "ls", description: "List files", choices: choices,
                         allowPermanent: false, smartDenied: false, status: status)
    }

    private func work(_ ref: String, status: String, approval: String? = nil, updatedAt: Double = 0) throws -> BotWorkItem {
        var row: [String: Any] = [
            "ref": ref, "kind": "workstream", "title": ref, "status": status, "session_id": "chat-\(ref)",
            "updated_at": updatedAt, "actions": ["approve", "deny"],
        ]
        if let approval {
            row["approval"] = ["request_id": approval, "command": "make", "description": "Build it"]
        }
        return try XCTUnwrap(BotWorkItem(row: row))
    }

    func testOnlyAnOpenApprovalIsOffered() {
        for status in [ApprovalActivity.Status.approved, .rejected, .expired] {
            XCTAssertTrue(QuietActivity.approvals(messages: [message(approval(status))], work: []).isEmpty)
        }
        let open = QuietActivity.approvals(messages: [message(approval(.pending))], work: []).first
        XCTAssertEqual(open?.canAllow, true)
        XCTAssertEqual(open?.canDeny, true)
        let denyOnly = QuietActivity.approvals(messages: [message(approval(.pending, choices: ["deny"]))], work: []).first
        XCTAssertEqual(denyOnly?.canAllow, false)
    }

    func testAnApprovalShownInTheChatIsNotListedAgainFromItsWork() throws {
        let item = try work("W1", status: "needs_you", approval: "r")
        XCTAssertEqual(QuietActivity.approvals(messages: [message(approval(.pending))], work: [item]).count, 1)
        XCTAssertEqual(QuietActivity.approvals(messages: [], work: [item]).map(\.id), ["r"])
    }

    func testWorkIsSortedIntoNowAndDone() throws {
        let items = [
            try work("W1", status: "running"), try work("W2", status: "done", updatedAt: 1),
            try work("W3", status: "done", updatedAt: 2), try work("W4", status: "needs_you"),
        ]
        XCTAssertEqual(QuietActivity.now(items).map(\.id), ["W1"])
        XCTAssertEqual(QuietActivity.done(items).map(\.id), ["W3", "W2"])
    }

    // MARK: Browser

    private func step(_ id: String, _ name: String, input: String? = nil, output: String? = nil,
                      running: Bool = false) -> ChatMessage {
        ChatMessage(id: id, role: .tool, content: "", timestamp: "",
                    tool: ToolActivity(id: "call-\(id)", name: name, input: input, output: output,
                                       status: running ? .running : .complete))
    }

    func testABrowsersCardNamesItsPageAndSaysHowItWent() throws {
        XCTAssertNil(QuietBrowserWork.make([step("a", "web_search")], isLive: true), "no browser, no card")
        let opened = step("a", "browser_navigate", input: #"{"url":"https://www.shop.example/x"}"#,
                          output: #"{"success":true,"url":"https://www.shop.example/x","title":"Taps"}"#)
        let work = try XCTUnwrap(QuietBrowserWork.make([opened], isLive: false))
        XCTAssertEqual(work.id, "call-a")
        XCTAssertEqual(work.state, .done)
        XCTAssertEqual(work.place, "Taps")

        let next = step("b", "browser_navigate", input: #"{"url":"https://www.other.example"}"#, running: true)
        let live = try XCTUnwrap(QuietBrowserWork.make([opened, next], isLive: true))
        XCTAssertEqual(live.state, .working)
        XCTAssertEqual(live.place, "other.example", "the last page's title isn't the next one's")

        let failed = step("c", "browser_click", output: #"{"success":false,"error":"gone"}"#)
        XCTAssertEqual(QuietBrowserWork.make([opened, failed], isLive: false)?.state, .failed)
        XCTAssertEqual(QuietBrowserWork.make([failed, opened], isLive: false)?.state, .done, "it got past that")
    }

    private func words(_ id: String, _ text: String, _ role: MessageRole = .assistant) -> ChatMessage {
        ChatMessage(id: id, role: role, content: text, timestamp: "")
    }

    /// Which rows stay folded; the steps are, as upstream has them.
    private func folded(_ messages: [ChatMessage]) -> [String] {
        let flags = QuietChatDisplay.foldingInBetween(messages.map { $0.role == .tool }, in: messages)
        return zip(messages, flags).filter { $0.0.role != .tool && $0.1 }.map(\.0.id)
    }

    func testWordsBetweenStepsFoldAndTheReplyStays() {
        let turn = [words("u", "Look it up", .user), words("a", "Let me check."), step("s", "web_search"), words("b", "Here it is.")]
        XCTAssertEqual(folded(turn), ["a"])
        XCTAssertEqual(folded(Array(turn.prefix(3))), [], "nothing came after yet: the words are all there is")
        XCTAssertEqual(folded([words("p", "Checking", .partial), step("s", "web_search")]), [], "still being read")
        XCTAssertEqual(folded([words("p", "Checking", .partial), step("s", "web_search"), words("b", "Here.")]), ["p"])
        XCTAssertEqual(folded([words("p", "Checking", .partial), step("s", "web_search"), words("q", "One more", .partial),
                               step("t", "web_search")]), [], "a second note doesn't fold the first")
        XCTAssertEqual(folded([words("a", "Done."), words("u", "Again", .user), step("s", "web_search"), words("b", "Done.")]), [],
                       "a reply isn't folded by the next turn's steps")
        var finished = words("a", "All done.")
        finished.turnDuration = 4
        XCTAssertEqual(folded([finished, step("s", "memory"), words("b", "Saved.")]), [], "a finished reply")
        XCTAssertEqual(folded([words("a", "![map](https://example.com/a.png)"), step("s", "web_search"), words("b", "Here.")]), [])
    }

    func testSettingsWithNoEffectInQuietAreLeftOut() {
        let fields = ChatSettingsDetail.fields
        XCTAssertTrue(QuietHiddenSettings.chatFields.isSubset(of: Set(fields.map(\.key))), "a renamed key would show again")
        XCTAssertEqual(QuietHiddenSettings.fields(fields, isQuiet: false).count, fields.count)
        XCTAssertEqual(QuietHiddenSettings.fields(fields, isQuiet: true).count, fields.count - QuietHiddenSettings.chatFields.count)
        let cards = Set(SettingsSearch.cards.filter { $0.page == .chat }.map(\.title))
        XCTAssertTrue(QuietHiddenSettings.chatCards.isSubset(of: cards))
    }

    func testABrowsersCardTakesTheLastScreenshot() {
        let shot = step("a", "browser_vision",
                        output: #"{"success":true,"analysis":"A shop","screenshot_path":"/home/h/.hermes/shot.png"}"#)
        XCTAssertEqual(QuietBrowserWork.make([shot], isLive: false)?.screenshot, "/home/h/.hermes/shot.png")
    }

    func testTheBrowsersAddressIsHttpsAndOpensToLookOnly() throws {
        XCTAssertNil(QuietBrowserAddress.url("http://browser.example.com"))
        XCTAssertNil(QuietBrowserAddress.url(""))
        let base = try XCTUnwrap(QuietBrowserAddress.url(" https://browser.example.com/vnc.html "))
        let page = QuietBrowserAddress.page(base).absoluteString
        XCTAssertTrue(page.hasPrefix("https://browser.example.com/vnc.html?"))
        XCTAssertTrue(page.contains("view_only=true"))
    }

    // MARK: Connections

    func testASwitchChangesOnlyItsOwnChoice() {
        var before = PhoneSyncPreferences(calendar: .readOnly, reminders: true)
        before.details = true
        before.voiceReaders = ["grok-live"]
        for share in QuietPhoneShare.allCases {
            let on = share.set(true, in: before)
            XCTAssertTrue(share.isOn(in: on), share.rawValue)
            let off = share.set(false, in: on)
            XCTAssertFalse(share.isOn(in: off), share.rawValue)
            for other in QuietPhoneShare.allCases where other != share {
                XCTAssertEqual(other.isOn(in: on), other.isOn(in: before), "\(share) moved \(other)")
                XCTAssertEqual(other.isOn(in: off), other.isOn(in: before), "\(share) moved \(other)")
            }
            XCTAssertEqual(on.voiceReaders, before.voiceReaders)
            XCTAssertTrue(on.details)
        }
    }

    func testTheCalendarKeepsItsLevelAndTheLastSwitchLeavesNothingShared() {
        let readOnly = PhoneSyncPreferences(calendar: .readOnly)
        XCTAssertEqual(QuietPhoneShare.calendar.set(true, in: readOnly).calendar, .readOnly)
        XCTAssertEqual(QuietPhoneShare.calendar.set(true, in: PhoneSyncPreferences()).calendar, .full)
        XCTAssertFalse(QuietPhoneShare.calendar.set(false, in: readOnly).sharesAnything)
    }

    func testUpstreamsRelayIsOnlyForUpstreamsApp() {
        let own = "com.example.quiet"
        XCTAssertTrue(QuietNotificationsForm.canDeliver(savedRelay: "https://push.example.com", bundleID: own))
        XCTAssertFalse(QuietNotificationsForm.canDeliver(
            savedRelay: PushNotificationService.upstreamRelayURL.absoluteString, bundleID: own
        ))
        XCTAssertTrue(QuietNotificationsForm.canDeliver(savedRelay: "", bundleID: QuietAppIdentity.upstreamBundleID))
    }

    func testAModelsNameIsReadOffItsIdWhereHermesSendsNone() {
        let names = [
            "anthropic/claude-opus-4-5-20251101": "Claude Opus 4.5", "claude-3-5-sonnet": "Claude 3.5 Sonnet",
            "gpt-5.1-codex": "GPT-5.1 Codex", "gpt-4o-2024-08-06": "GPT-4o", "o3-mini": "o3 Mini",
            "meta/llama-3-3-70b-instruct:free": "Llama 3.3 70B Instruct (free)", "deepseek-v3.2": "DeepSeek V3.2",
            "gemini-2.5-pro": "Gemini 2.5 Pro", "qwen3-max": "Qwen3 Max", "": ""
        ]
        for (id, name) in names { XCTAssertEqual(QuietModelName.title(id: id), name) }
        XCTAssertEqual(QuietModelName.title(ModelInfo(id: "small", label: "Example Small", reasoningCapable: false)), "Example Small")
        XCTAssertNil(QuietModelName.detail(id: "Custom", title: "Custom"))
    }

    @MainActor func testAModelIsFoundByTheNameShownAndByItsId() {
        let row = ProviderInfo(name: "example", models: ["claude-opus-4-5", "gpt-5"].map {
            ModelInfo(id: $0, label: nil, reasoningCapable: false)
        })
        for query in ["opus 4.5", "opus-4-5"] {
            XCTAssertEqual(QuietModelSwitch.matches(query, in: [row]).map(\.model.id), ["claude-opus-4-5"], query)
        }
        XCTAssertTrue(QuietModelSwitch.matches(" ", in: [row]).isEmpty)
    }

    @MainActor func testAModelPickedForANewAgentIsOnlyKept() {
        let row = ProviderInfo(name: "example", models: [ModelInfo(id: "small", label: nil, reasoningCapable: false)])
        let pick = QuietModelSwitch.Pick(provider: row, model: row.models[0])
        let models = QuietModelSwitch(isDraft: true)
        XCTAssertEqual(models.current.model, "")
        models.choose(pick)
        XCTAssertEqual(models.draft, pick)
        XCTAssertEqual(models.current.model, "small")
        XCTAssertNil(models.writing)
    }

    @MainActor func testCancellingAnEditGivesBackWhatWasBeingWritten() {
        let editing = QuietMessageEditing()
        let key = ComposerDraftKey(dashboard: nil, profile: "default", sessionID: "s1")
        let first = ChatMessage(id: "u1", role: .user, content: "one", timestamp: "")
        let second = ChatMessage(id: "u2", role: .user, content: "two", timestamp: "")
        editing.begin(first, key: key, keeping: ComposerDraft(text: "my draft", attachments: []), sameChat: false)
        editing.begin(second, key: key, keeping: ComposerDraft(text: "one", attachments: []), sameChat: true)
        XCTAssertEqual(editing.edit?.message, second)
        XCTAssertEqual(editing.end()?.text, "my draft", "not the first message's words")
        XCTAssertNil(editing.edit)
    }

    func testOneLineSitsInTheMiddleOfTheMessageField() {
        for size: CGFloat in [13, 17, 23, 40] {
            let font = UIFont.systemFont(ofSize: size), insets = ComposerPasteTextView.insets(for: font, isQuiet: true)
            XCTAssertEqual(insets.top, insets.bottom)
            XCTAssertGreaterThanOrEqual(insets.top, 8)
            XCTAssertEqual(insets.top * 2 + ceil(font.lineHeight), ComposerPasteTextView.minimumHeight(for: font), "\(size)")
            XCTAssertEqual(ComposerPasteTextView.insets(for: font, isQuiet: false).top, 8)
        }
    }
}
