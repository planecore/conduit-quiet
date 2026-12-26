import XCTest
@testable import Conduit

@MainActor
final class QuietReactionReplyTests: XCTestCase {
    private let warning = "⚠️ The model returned only a silence marker for a message that needed a reply. Try again or rephrase."

    override func setUp() async throws { UserDefaults.standard.set(true, forKey: QuietPreference.key) }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: QuietPreference.key) }

    private func history(_ json: String) throws -> [ChatMessage] {
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Any])
        return MessageNormalizer.normalizeMessages(rows.map { AnyCodable.from($0) })
    }

    private func finalText(_ events: [StreamEvent]) -> String? {
        var filter = SilenceMarkerStreamFilter()
        let last = events.flatMap { filter.filter($0) }.last
        guard case .messageComplete(_, _, let content, _, _) = last else { return nil }
        return content
    }

    func testAReactionIsTheWholeReply() throws {
        let rows = try history(#"""
        [{"id": 1, "role": "user", "content": "Thanks", "display_metadata": {"reactions": [{"emoji": "👍", "author": "agent"}]}},
         {"id": 2, "role": "assistant", "content": "\#(warning)"}]
        """#)
        XCTAssertFalse(rows.contains { $0.content.contains("silence marker") })
        XCTAssertEqual(rows.first?.reactions.map(\.emoji), ["👍"])
    }

    func testTheWarningStaysWithoutAReaction() throws {
        let rows = try history(#"""
        [{"id": 1, "role": "user", "content": "Thanks", "display_metadata": {"reactions": [{"emoji": "👍", "author": "agent"}]}},
         {"id": 2, "role": "assistant", "content": "Any time."},
         {"id": 3, "role": "user", "content": "And the train?"},
         {"id": 4, "role": "assistant", "content": "\#(warning)"}]
        """#)
        XCTAssertEqual(rows.last?.content, warning)
    }

    func testLiveTurns() {
        let end = StreamEvent.messageComplete(sessionId: "a", messageId: nil, content: warning, reasoning: nil)
        let reaction = StreamEvent.toolStart(sessionId: "a", toolName: "react_to_message", toolInput: nil)
        XCTAssertEqual(finalText([.messageStart(sessionId: "a"), reaction, end]), "")
        XCTAssertEqual(finalText([.messageReaction(
            sessionId: "a", rowId: 4, reactions: [.init(emoji: "👍", author: "agent", at: nil)], role: "user"
        ), end]), "")
        XCTAssertEqual(finalText([end]), warning)
        // Another chat's reaction, and the turn before's.
        XCTAssertEqual(finalText([.toolStart(sessionId: "b", toolName: "react_to_message", toolInput: nil), end]), warning)
        XCTAssertEqual(finalText([reaction, end, end]), warning)
        // Words beside a reaction are a reply.
        XCTAssertEqual(finalText([reaction, .messageComplete(sessionId: "a", messageId: nil, content: "Any time.", reasoning: nil)]), "Any time.")
    }

    // MARK: - Notes an edit left

    private func row(_ id: String, _ role: MessageRole, _ content: String, _ time: String) -> ChatMessage {
        ChatMessage(id: id, role: role, content: content, timestamp: time)
    }

    func testAnEditsNoteIsStaleAndAnUndosOnlyOnceTheChatGoesOn() {
        let edited = row("slash-1", .system, "Took back your message. It's in the composer to edit.", "2026-12-25T10:00:00Z")
        let undone = row("slash-2", .system, "Took back your last message. It's in the composer to edit.", "2026-12-25T10:00:00Z")
        let other = row("slash-3", .system, "Session compressed.", "2026-12-25T10:00:00Z")
        let before = row("1", .user, "Hi", "2026-12-25T09:00:00Z")
        let after = row("2", .user, "Hello", "2026-12-25T10:01:00Z")
        XCTAssertEqual(AppState.quietStaleNotes(in: [before, edited, other]), ["slash-1"])
        XCTAssertEqual(AppState.quietStaleNotes(in: [before, undone]), [])
        XCTAssertEqual(AppState.quietStaleNotes(in: [before, undone, after]), ["slash-2"])
        // Placed under the message sent after it.
        XCTAssertEqual(AppState.quietStaleNotes(in: [before, after, undone]), ["slash-2"])
    }
}
