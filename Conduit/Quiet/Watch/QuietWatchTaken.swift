import Foundation

/// What the Watch gave the iPhone to send, and what became of it, kept past
/// the app's own life. iOS can end Conduit right after a recording went out:
/// what was heard in it was in memory alone, so the Watch kept "Not sent"
/// beside a message that went, and the person recorded it again.
///
/// It holds a person's words, so for no longer than the Watch may ask, not
/// past a sign-out, and out of any backup.
struct QuietWatchTaken {
    struct Entry: Codable, Equatable {
        let id: String
        var at: Date
        /// A recording's words, kept before they go out.
        var heard: String?
        /// Nil while it goes out: cut short there, nobody knows.
        var ended: QuietWatchWire.Sending?
    }

    static let keptFor: TimeInterval = 24 * 3600
    private static let most = 10

    let file: URL

    init(folder: URL = .cachesDirectory) { file = folder.appending(path: "quiet-watch-taken.json") }

    func entry(_ id: String, now: Date = Date()) -> Entry? { entries(now).first { $0.id == id } }

    func note(_ id: String, heard: String, now: Date = Date()) {
        change(id, now) { $0.heard = heard }
    }

    func note(_ id: String, ended: QuietWatchWire.Sending, now: Date = Date()) {
        change(id, now) { $0.ended = ended }
    }

    func forget() { try? FileManager.default.removeItem(at: file) }

    /// Run at launch: words past their day go though the Watch never asks.
    func tidy(now: Date = Date()) {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        write(entries(now))
    }

    private func entries(_ now: Date) -> [Entry] {
        guard let data = try? Data(contentsOf: file),
              let all = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return all.filter { abs(now.timeIntervalSince($0.at)) < Self.keptFor }
    }

    private func change(_ id: String, _ now: Date, _ change: (inout Entry) -> Void) {
        var all = entries(now)
        var entry = all.first { $0.id == id } ?? Entry(id: id, at: now)
        change(&entry)
        entry.at = now
        all.removeAll { $0.id == id }
        write(Array(([entry] + all).prefix(Self.most)))
    }

    private func write(_ entries: [Entry]) {
        guard !entries.isEmpty, let data = try? JSONEncoder().encode(entries) else { return forget() }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
