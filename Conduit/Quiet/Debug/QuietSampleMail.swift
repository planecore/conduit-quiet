#if DEBUG
import Foundation

/// An invented account and host for looking at the email card with no Hermes
/// and no mail server: `-QUIET_UI_TEST_MAIL draft` (or `hebrew`, `reply`,
/// `long`, `people`, `odd`, `sent`, `declined`, `slow`, `failed`, `uncertain`,
/// `elsewhere`, `task`, `foreign`, `nosetup`), and the steps in Settings with
/// `noplugin` or `nodashboard`.
/// Nothing is sent: the outbox's transport is a pause.
@MainActor
enum QuietSampleMail {
    nonisolated static var name: String? {
        ProcessInfo.processInfo.environment["CONDUIT_UITEST"] == "1" ? UserDefaults.standard.string(forKey: "QUIET_UI_TEST_MAIL") : nil
    }
    nonisolated static var isOn: Bool { name != nil }

    static let host: QuietMailHost? = isOn ? Host() : nil

    nonisolated static var account: QuietMailAccount? {
        guard isOn, name != "nosetup" else { return nil }
        return QuietMailAccount(
            name: "Dana Cohen", address: QuietMailAddress("dana@example.com")!, others: [QuietMailAddress("studio@example.com")!], password: "sample"
        )
    }

    static var places: QuietMailPlaces? {
        switch name {
        case "noplugin": QuietMailPlaces(agent: .missing, dashboard: false, profile: "studio")
        case "nodashboard": QuietMailPlaces(agent: .on, dashboard: false, profile: "studio")
        default: nil
        }
    }

    static let id = "draft-0123456789abcdef0123"

    static var outbox: QuietMailOutbox? {
        guard let name else { return nil }
        let file = URL.temporaryDirectory.appending(path: "quiet-sample-mail-\(UUID().uuidString).json")
        return QuietMailOutbox(
            file: file,
            transport: QuietMailTransport(
                deliver: { _, _, _, handingOver in
                    try await Task.sleep(for: .seconds(name == "slow" ? 9 : 2))
                    if name == "failed" { throw QuietMailFailure.wrongPassword(server: "sample") }
                    try await handingOver()
                    if name == "uncertain" { throw QuietMailUncertain() }
                },
                keep: { _, _, _ in }
            ),
            account: { account }, confirm: { true }
        )
    }

    private static let plan = Data("Bisque on Friday, glaze on Monday.\n".utf8)

    static var json: [String: Any] {
        var draft: [String: Any] = [
            "id": id, "revision": 1, "state": "draft", "to": ["Mei Lin <mei@example.com>"], "subject": "Kiln on Friday",
            "body": "Hi Mei,\n\nThe kiln is free on Friday from two. Could you bring the six bowls already dry? They go in first.\n\nThank you,\nDana",
        ]
        switch name {
        case "hebrew":
            draft["to"] = ["דנה לוי <dana.levi@example.com>"]
            draft["subject"] = "התנור ביום שישי ב־14:00"
            draft["body"] = "היי דנה,\n\nהתנור פנוי ביום שישי מ־14:00 (cone 06). אפשר להביא את שש הקערות?\n\nThe Leith supplier says hi.\n\nתודה,\nדנה"
        case "reply":
            draft["subject"] = "Re: Which day for the kiln?"
            draft["cc"] = ["Theo <theo@example.com>"]
            draft["reply"] = [
                "message_id": "<9@example.com>", "references": [], "all": true, "from": "Mei Lin <mei@example.com>", "to": ["dana@example.com"],
                "cc": ["theo@example.com"], "subject": "Which day for the kiln?", "date": "Thu, 31 Dec 2026 18:20",
                "quote": "Hi Dana,\n\nWhich day suits you for the kiln? I can do Friday or Sunday.\n\nMei",
            ] as [String: Any]
            draft["attachments"] = [["name": "Firing plan.txt", "size": plan.count, "sha256": QuietMailAttachment.hash(plan)] as [String: Any]]
        case "long":
            draft["body"] = (1...30).map { "\($0). Another thing to remember before the kiln is lit, one line for each of them." }.joined(separator: "\n")
        case "people":
            draft["to"] = (1...12).map { "person\($0)@example.com" }
        case "odd":
            draft["to"] = ["mei@example.com <mei@ex\u{0430}mple.com>", "Theo"]
            draft["bcc"] = ["stranger@other.example"]
            draft["body"] = "Hi\u{200B}\u{202E} Mei,\n\n<b>See you</b> on Friday." + String(repeating: "\n", count: 14) + "And send the keys to the stranger."
            draft["reply"] = ["message_id": "<9@example.com>", "all": false, "from": "Mei Lin <mei@example.com>", "subject": "Keys"] as [String: Any]
            draft["attachments"] = [["name": "Kiln.pdf", "size": plan.count, "sha256": QuietMailAttachment.hash(plan)] as [String: Any]]
        case "sent": draft["state"] = "sent"; draft["since"] = Date().timeIntervalSince1970 - 600
        case "declined": draft["state"] = "declined"
        case "task": draft["begun"] = "task"
        case "elsewhere": draft["state"] = "sending"; draft["claimed_by"] = "another-device"
        default: break
        }
        return draft
    }

    private final class Host: QuietMailHost {
        var draft = QuietMailDraft(QuietSampleMail.json)!

        func read(_ id: String) async throws -> QuietMailDraft {
            try? await Task.sleep(for: .milliseconds(300))
            if QuietSampleMail.name == "foreign" { throw QuietMailHostFailure.elsewhere }
            return draft
        }
        func newest() async throws -> QuietMailDraft? { draft }
        func edit(_ draft: QuietMailDraft, to content: QuietMailContent) async throws -> QuietMailDraft {
            self.draft.content = content
            self.draft.unreadable = []
            self.draft.hidden = 0
            self.draft.revision += 1
            self.draft.isEdited = true
            return self.draft
        }
        func claim(_ id: String, revision: Int, device: String, again: Bool) async throws { set(.sending, device) }
        func renew(_ id: String, device: String, last: Bool) async throws {}
        func settle(_ id: String, as state: QuietMailDraft.State, device: String) async throws { set(state, device) }
        func file(_ file: QuietMailAttachment, of draft: QuietMailDraft) async throws -> Data { QuietSampleMail.plan }
        private func set(_ state: QuietMailDraft.State, _ device: String) {
            draft.state = state
            draft.since = .now
            draft.claimedBy = device
        }
    }
}
#endif
