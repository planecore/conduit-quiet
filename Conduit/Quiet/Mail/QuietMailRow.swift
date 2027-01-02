import SwiftUI

/// Which of a chat's tool rows is an email draft's card: the newest row that
/// saved each draft. The ones before it are steps, and so is asking how a
/// draft stands.
enum QuietMailRow: Equatable {
    case draft(String)
    /// Hermes' short copy of the chat leaves answers out: the chat's newest draft.
    case newest

    static let tool = "quiet_mail_draft"
    private static let memo = FinishedToolMemo<QuietMailRow?>()

    static func of(_ message: ChatMessage) -> QuietMailRow? {
        guard QuietPreference.isOn, message.role == .tool, let tool = message.tool, tool.status == .complete,
              tool.name == Self.tool || ToolSearchBridge.isWrapper(tool.name) else { return nil }
        return memo.value(for: tool, id: message.id) { read(tool) }
    }

    static func read(_ tool: ToolActivity) -> QuietMailRow? {
        guard let output = tool.output, output.contains(where: { !$0.isWhitespace }) else {
            return tool.name == Self.tool ? .newest : nil
        }
        // Only a save's answer has a revision of its own.
        guard let answer = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any],
              answer["ok"] as? Bool == true, answer["revision"] is Int,
              let id = answer["draft_id"] as? String, QuietMailDraft.isID(id) else { return nil }
        return .draft(id)
    }

    /// The rows a later one took the place of.
    static func superseded(in messages: [ChatMessage]) -> Set<String> {
        var seen: [QuietMailRow] = [], found: Set<String> = []
        for message in messages.reversed() where message.role == .tool {
            guard let row = of(message) else { continue }
            if seen.contains(row) || row == .newest && !seen.isEmpty { found.insert(message.id) } else { seen.append(row) }
        }
        return found
    }

    /// What the agent wrote, from the call itself, to show in the card's
    /// place until the host has answered. Never sent.
    static func preview(_ tool: ToolActivity?) -> QuietMailDraft? {
        guard let text = tool?.input, var json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              json["draft_id"] == nil, json["body"] is String, json["to"] is [String] else { return nil }
        json["id"] = "draft-00000000000000000000"
        json["revision"] = 0
        json["attachments"] = nil
        return QuietMailDraft(json)
    }
}

/// One draft's card: what it shows, and what it has read from the host. Kept
/// while the app runs, so a row that scrolls away comes back as it was.
@MainActor
final class QuietMailCardModel: ObservableObject {
    private static var kept: [String: QuietMailCardModel] = [:]

    /// The main window and a panel can each draw the same draft: what was
    /// read on one of the cards was not read on the other.
    static func of(_ key: String, besideOpenChat: Bool = false) -> QuietMailCardModel {
        let key = besideOpenChat ? "beside \(key)" : key
        if let model = kept[key] { return model }
        let model = QuietMailCardModel()
        kept[key] = model
        return model
    }

    /// On the screen. Only this can be sent.
    @Published private(set) var shown: QuietMailDraft?
    /// The agent has changed it since, or another device has.
    @Published private(set) var newer: QuietMailDraft?
    @Published private(set) var files: [Int: Data] = [:]
    @Published private(set) var filesFailed = false
    @Published private(set) var failure: QuietMailHostFailure?
    /// A long email, opened whole. Send then stands where Show all did, for
    /// a second tap to land on.
    @Published var showsAll = false { didSet { if showsAll { changed = Date() } } }
    /// A settled card, opened again.
    @Published var isOpen = false { didSet { if isOpen { changed = Date() } } }
    /// When the words on the screen last became others.
    private var changed = Date.distantPast
    /// A tap this soon after was meant for what stood there before.
    static let glance: TimeInterval = 0.7
    /// The row it was last drawn in: a new row has shown nothing yet.
    private var row = ""
    private var loading: Task<Void, Never>?

    /// One at a time, each to its end: a card drawn anew (a turn that ended,
    /// say) lets go of the load it began, and the next would find it half done.
    func load(_ which: QuietMailRow, row: String, from host: QuietMailHost) async {
        while let loading { await loading.value }
        guard !Task.isCancelled else { return }
        let load = Task {
            await read(which, row: row, from: host)
            loading = nil
        }
        loading = load
        await load.value
    }

    private func read(_ which: QuietMailRow, row: String, from host: QuietMailHost) async {
        do {
            var found: QuietMailDraft
            switch which {
            case .draft(let id): found = try await host.read(id)
            case .newest:
                guard let draft = try await host.newest() else { throw QuietMailHostFailure.gone }
                found = draft
            }
            failure = nil
            // Conduit closed in the middle of Send: the draft waits again once
            // the host hears so. Shown as it was read, it was still being
            // sent: its files stayed away, and Send off with them.
            if await QuietMailOutbox.shared.reconcile(found, with: host), let now = try? await host.read(found.id) { found = now }
            take(found, isNewRow: self.row != row)
            self.row = row
            tellOthers(found)
        } catch {
            failure = error as? QuietMailHostFailure ?? .unreachable
        }
        await fetchFiles(from: host)
    }

    /// The same words in a new state are shown at once; other words only when
    /// the person asks for them, so nothing changes under their finger.
    func take(_ draft: QuietMailDraft, isNewRow: Bool = false) {
        guard let shown, !isNewRow, shown.content != draft.content || shown.unreadable != draft.unreadable else {
            // Those still on it are here already, if under another number.
            let had = shown?.content.attachments.filter { files[$0.index] != nil } ?? []
            files = draft.content.attachments.reduce(into: [:]) { kept, file in
                if let same = had.first(where: { $0.sha256 == file.sha256 && $0.size == file.size }) { kept[file.index] = files[same.index] }
            }
            if let shown, shown.content != draft.content { changed = Date() }
            shown = draft
            newer = nil
            return
        }
        newer = draft
    }

    /// Its other card hears of a new version, or of an end, without asking.
    private func tellOthers(_ draft: QuietMailDraft) {
        for other in Self.kept.values where other !== self {
            guard let shown = other.shown, shown.id == draft.id, shown.revision <= draft.revision, shown != draft else { continue }
            other.take(draft)
        }
    }

    func canBeSeen(at now: Date = Date()) -> Bool { now.timeIntervalSince(changed) > Self.glance }

    func showNewer(from host: QuietMailHost) async {
        guard let newer else { return }
        take(newer, isNewRow: true)
        await fetchFiles(from: host)
    }

    /// The person's own version, from Edit, shown whole again.
    func edited(_ draft: QuietMailDraft, from host: QuietMailHost) async {
        take(draft, isNewRow: true)
        tellOthers(draft)
        await fetchFiles(from: host)
    }

    func fetchFiles(from host: QuietMailHost) async {
        guard let draft = shown, [.draft, .declined, .uncertain].contains(draft.state) else { return }
        filesFailed = false
        for file in draft.content.attachments where files[file.index] == nil {
            let data = try? await host.file(file, of: draft)
            // Another version by now, which has its own fetched.
            guard shown?.revision == draft.revision else { return }
            guard let data else { return filesFailed = true }
            files[file.index] = data
        }
    }

    /// Exactly what the card shows, or nil while it can't be sent.
    func letter(from sender: QuietMailAddress?) -> QuietMailLetter? {
        guard let shown, newer == nil, shown.unreadable.isEmpty, let sender else { return nil }
        let letter = QuietMailLetter(
            draft: shown.id, revision: shown.revision, isEdited: shown.isEdited, from: sender, content: shown.content,
            files: shown.content.attachments.compactMap { files[$0.index] }
        )
        return letter.files.count == shown.content.attachments.count && !letter.content.everyone.isEmpty ? letter : nil
    }
}
