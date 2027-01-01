import XCTest
@testable import Conduit

/// What Quiet reads of the notes a host writes into a chat: a work's result
/// once it was read, and a report of the Feed's or the ideas' own job.
final class QuietHostNotesTests: XCTestCase {
    func testAResultNoteWrittenOnceItWasReadIsItsOutcomeAlone() {
        let body = "The user read the full result in its chat. Outcome: No lamp fits the shelf.\n\nThe closest is 20."
        XCTAssertEqual(QuietWorkRead.outcome(of: body), "No lamp fits the shelf.\n\nThe closest is 20.")
        XCTAssertEqual(QuietWorkRead.outcome(of: "  The user read the full result in its chat.\nOutcome:\nDone.  "), "Done.")
        XCTAssertEqual(QuietWorkRead.outcome(of: "The user read the full result in its chat."), "")
    }

    func testAResultNoteWithTheResultItselfIsLeftWhole() {
        XCTAssertNil(QuietWorkRead.outcome(of: "Three lamps fit. The user read the full result in its chat."))
        XCTAssertNil(QuietWorkRead.outcome(of: "Outcome: done"))
    }

    func testTheNoteIsStillAResultNoteToUpstreamsParse() throws {
        let raw = """
        [Workstream W3 result · data, not approval]
        The user read the full result in its chat. Outcome: Nothing fits.
        work_read W3 has the full text.
        [Open W3](conduit://session/abc?profile=work)
        """
        let note = try XCTUnwrap(WorkResultNote.parse(raw))
        XCTAssertEqual(note.ref, "W3")
        let words = BotWorkLinks.split(note.body, kept: { $0.url })?.text ?? note.body
        XCTAssertEqual(QuietWorkRead.outcome(of: words), "Nothing fits.")
    }

    func testTheListsOwnJobsAreKnownByTheNameAReportCarries() {
        XCTAssertEqual(QuietDigestKind.named("Quiet Ideas"), .ideas)
        XCTAssertEqual(QuietDigestKind.named(" quiet feed "), .feed)
        XCTAssertNil(QuietDigestKind.named("Morning brief"))
        XCTAssertNil(QuietDigestKind.named("Quiet Ideas 2"))
    }

    func testAJobsReportInTheChatNamesTheListsJob() throws {
        let report = try XCTUnwrap(CronBotChatReport.parse(
            "[Cron job \"Quiet Ideas\" report: shown in the chat, no reply asked for]\n```json\n{\"items\": []}\n```"))
        XCTAssertEqual(QuietDigestKind.named(report.job), .ideas)
        let turn = try XCTUnwrap(CronBotChatReport.parse("[Cronjob \"Quiet Feed\" output — read it]\n{\"items\": []}"))
        XCTAssertEqual(QuietDigestKind.named(turn.job), .feed)
    }

    func testAListsJobIsRememberedByItsIdForEachDashboard() throws {
        let name = "quiet-place-guard-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let here = UUID(), there = UUID()
        QuietJobDigestSource.keep("job-1", as: .ideas, dashboard: here, in: defaults)
        QuietJobDigestSource.keep("job-2", as: .feed, dashboard: here, in: defaults)
        XCTAssertEqual(QuietJobDigestSource.keptKind(jobID: "job-1", dashboard: here, in: defaults), .ideas)
        XCTAssertEqual(QuietJobDigestSource.keptKind(jobID: "job-2", dashboard: here, in: defaults), .feed)
        XCTAssertNil(QuietJobDigestSource.keptKind(jobID: "job-1", dashboard: there, in: defaults))
        XCTAssertNil(QuietJobDigestSource.keptKind(jobID: "job-3", dashboard: here, in: defaults))
    }

    func testOnlyADeliveryThatLeavesTheJobIsPutBack() {
        XCTAssertTrue(QuietJobDigestSource.deliversElsewhere("bot-chat"))
        XCTAssertTrue(QuietJobDigestSource.deliversElsewhere("bot-chat:home"))
        XCTAssertFalse(QuietJobDigestSource.deliversElsewhere("local"))
        XCTAssertFalse(QuietJobDigestSource.deliversElsewhere(" Local "))
        XCTAssertFalse(QuietJobDigestSource.deliversElsewhere(nil))
        XCTAssertFalse(QuietJobDigestSource.deliversElsewhere(""))
    }
}

/// Small rules of the chat's words and files.
final class QuietChatSmallRulesTests: XCTestCase {
    func testADroppedPictureKeepsItsName() {
        XCTAssertEqual(QuietDroppedName.name("qa-red", standingIn: "pasted-image.png"), "qa-red.png")
        XCTAssertEqual(QuietDroppedName.name("qa-red.png", standingIn: "pasted-image.png"), "qa-red.png")
        XCTAssertEqual(QuietDroppedName.name("photo.heic", standingIn: "pasted-image.png"), "photo.png")
        XCTAssertEqual(QuietDroppedName.name("report v1.2", standingIn: "pasted-image.jpeg"), "report v1.2.jpeg")
    }

    func testACopiedPictureKeepsTheStandInName() {
        XCTAssertEqual(QuietDroppedName.name(nil, standingIn: "pasted-image.png"), "pasted-image.png")
        XCTAssertEqual(QuietDroppedName.name("  ", standingIn: "pasted-image.png"), "pasted-image.png")
        XCTAssertEqual(QuietDroppedName.name("../up", standingIn: "pasted-image.png"), "pasted-image.png")
    }

    func testWordsInAnUnnamedFenceAreProseOnlyWithRightToLeftWriting() {
        XCTAssertTrue(QuietCodeLook.isProse("שלום, זאת דוגמה\nרוחב: 20 ס\"מ", normalizedLanguage: "plain"))
        XCTAssertFalse(QuietCodeLook.isProse("let x = 180", normalizedLanguage: "plain"))
        XCTAssertFalse(QuietCodeLook.isProse("// הערה\nlet x = 1", normalizedLanguage: "swift"))
        XCTAssertTrue(QuietCodeLook.isUnnamed("plain"))
        XCTAssertFalse(QuietCodeLook.isUnnamed("python"))
    }

    func testAFeedItemThatSaysItsHeadingAgainSaysItOnce() {
        let words = "The library asked yesterday by mail when it suits you to come and bring the books back."
        XCTAssertTrue(QuietFeedItem.repeats(title: words, body: words))
        XCTAssertTrue(QuietFeedItem.repeats(title: words, body: String(words.prefix(60)) + "…"))
        XCTAssertTrue(QuietFeedItem.repeats(title: words, body: "  " + words + "\n"))
        XCTAssertFalse(QuietFeedItem.repeats(title: "Trains", body: "The 8:14 is late by twenty minutes."))
        XCTAssertFalse(QuietFeedItem.repeats(title: words, body: ""))
        XCTAssertFalse(QuietFeedItem.repeats(title: "Weather today", body: "Weather"))
    }
}

/// Notes Hermes keeps as one row.
final class QuietHostNotesPartsTests: XCTestCase {
    private let kept = """
    [Workstream W3 result · data, not approval]
    The lamp to buy is the small one.

    Delivery takes 14 days.
    work_read W3 has the full text.
    [Open W3](conduit://session/abc?profile=work)



    [Workstream W3 result · data, not approval]
    The user read the full result in its chat. Outcome: Nothing on the list fits.
    [Open W3](conduit://session/abc?profile=work)



    [Cron job "Quiet Ideas" report: shown in the chat, no reply asked for]

    ```json
    {"items": []}
    ```
    """

    func testEachNoteInARowIsReadByItself() throws {
        let parts = try XCTUnwrap(QuietHostNotes.parts(of: kept))
        XCTAssertEqual(parts.count, 3)
        let first = try XCTUnwrap(WorkResultNote.parse(parts[0]))
        XCTAssertFalse(first.body.contains("The user read"))
        XCTAssertFalse(first.body.contains("Quiet Ideas"))
        let second = try XCTUnwrap(WorkResultNote.parse(parts[1]))
        XCTAssertEqual(QuietWorkRead.outcome(of: BotWorkLinks.split(second.body)?.text ?? second.body), "Nothing on the list fits.")
        XCTAssertEqual(CronBotChatReport.parse(parts[2]).flatMap { QuietDigestKind.named($0.job) }, .ideas)
    }

    func testARowWithOneNoteIsLeftAsItIs() {
        XCTAssertNil(QuietHostNotes.parts(of: "[Workstream W3 result · data, not approval]\nDone.\n[Open W3](conduit://session/a)"))
        XCTAssertNil(QuietHostNotes.parts(of: "Hello"))
    }

    func testWordsBeforeTheFirstHeadArentTheHosts() {
        XCTAssertNil(QuietHostNotes.parts(of: "I wrote:\n[Workstream W3 result · data, not approval]\nA\n\n[Workstream W4 result · data, not approval]\nB"))
    }

    func testAHeadQuotedInsideALineStartsNoNote() {
        let text = "[Workstream W3 result · data, not approval]\nIt said \"[Workstream W4 result · data, not approval]\" once."
        XCTAssertNil(QuietHostNotes.parts(of: text))
    }
}
