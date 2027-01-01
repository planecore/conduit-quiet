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
