import Foundation
import UIKit

/// What was on the card when Send was tapped. Nothing else is ever sent.
struct QuietMailLetter: Equatable {
    let draft: String
    let revision: Int
    let isEdited: Bool
    let from: QuietMailAddress
    let content: QuietMailContent
    /// In the order of `content.attachments`.
    let files: [Data]

    var messageID: String { QuietMailMIME.messageID(draft: draft, from: from, content: content) }

    /// Somebody to go to, and each file the very one the card listed.
    var isWhole: Bool {
        !content.everyone.isEmpty && files.count == content.attachments.count
            && zip(files, content.attachments).allSatisfy { $0.count == $1.size && QuietMailAttachment.hash($0) == $1.sha256 }
    }
}

/// How a letter leaves: the real servers, or the tests'.
struct QuietMailTransport {
    /// Throws `QuietMailUncertain` when it may have gone, anything else when it didn't.
    var deliver: (QuietMailAccount, QuietMailLetter, Date, @escaping () async throws -> Void) async throws -> Void
    /// A copy for the Sent folder.
    var keep: (QuietMailAccount, QuietMailLetter, Date) async throws -> Void

    static func message(_ letter: QuietMailLetter, _ date: Date) -> QuietMailMIME {
        QuietMailMIME(from: letter.from, content: letter.content, files: letter.files, messageID: letter.messageID, date: date)
    }

    static var servers: QuietMailTransport {
        QuietMailTransport(
            deliver: { account, letter, date, handingOver in
                let smtp = try await QuietMailSMTP(
                    account.smtp, login: .init(username: account.username, password: account.password)
                )
                defer { smtp.close() }
                try await smtp.send(message(letter, date).data(), from: letter.from, to: letter.content.everyone, handingOver: handingOver)
                await smtp.quit()
            },
            keep: { account, letter, date in
                let imap = try await QuietMailIMAP(
                    account.imap, usernames: account.mailboxNames, password: account.password
                )
                try await imap.saveSent(message(letter, date).data(showingBcc: true), messageID: letter.messageID, date: date)
                await imap.close()
            }
        )
    }
}

/// Sends a letter once, and remembers how far it got across a crash: what is
/// written down before the last line goes out decides what a relaunch says.
/// It never tries again by itself.
///
/// One device at a time has the host's turn to send, and keeps it by saying
/// that it is still at it. Before the last line, without which the server has
/// nothing, it asks once more: a device whose turn went to another meanwhile
/// (it slept, or its line was down) stops there, however late it wakes.
@MainActor
final class QuietMailOutbox: ObservableObject {
    struct Record: Codable, Equatable {
        enum Stage: String, Codable {
            /// On its way, and not all of it has gone: nothing was sent.
            case sending
            /// The server has all but the last line, and may have that too.
            case handedOver
            case uncertain
            case sent
        }

        var stage: Stage
        var revision: Int
        var digest: String
        var at: Date
        /// In the Sent folder; nil until that was tried.
        var isKept: Bool?
        /// The host knows.
        var isReported = false
        /// An earlier try may have gone, and this is another. However this
        /// one ends, that stays true.
        var isAnother: Bool?
    }

    /// Why nothing was sent.
    enum Problem: Error, Equatable {
        case mail(QuietMailFailure)
        case host(QuietMailHostFailure)
        /// The app was closed while it was on its way.
        case closed
        case noAccount
        case notConfirmed
        case notWhole
        /// This device couldn't write down that it is sending.
        case noRoom
    }

    /// How an email ended, for the agent of the chat it was tapped in and no
    /// other: this stays until that chat is open and has taken it.
    struct Untold: Codable, Equatable {
        var words: String
        /// As `AppState.richCardChat` named it at the tap.
        var chat: String
    }

    private struct Journal: Codable {
        var device = UUID().uuidString
        var records: [String: Record] = [:]
        /// Addresses something was sent to.
        var known: Set<String> = []
        /// What the agents are still to hear, by draft.
        var untold: [String: Untold] = [:]

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            device = try values.decode(String.self, forKey: .device)
            records = try values.decode([String: Record].self, forKey: .records)
            known = try values.decode(Set<String>.self, forKey: .known)
            // Once without their chat: then nobody can be told.
            untold = (try? values.decode([String: Untold].self, forKey: .untold)) ?? [:]
        }
    }

    static let shared: QuietMailOutbox = {
        #if DEBUG
        if let sample = QuietSampleMail.outbox { return sample }
        #endif
        return QuietMailOutbox()
    }()

    @Published private(set) var records: [String: Record] = [:]
    @Published private(set) var problems: [String: Problem] = [:]
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var untold: [String: Untold] = [:]
    /// Goes up with each thing there is to say.
    @Published private(set) var held = 0
    private var journal: Journal
    private let file: URL
    private let transport: QuietMailTransport
    private let account: () -> QuietMailAccount?
    private let confirm: () async -> Bool
    /// How often a send says that it is under way.
    private let renewal: Duration
    /// How old the host's yes to the last line may be. Well within what the
    /// host waits (`STALE` in the plugin), with the server's answer to come.
    private let lasts: Duration

    var device: String { journal.device }
    var known: Set<String> { journal.known }

    init(
        file: URL = URL.applicationSupportDirectory.appending(path: "QuietMail/journal.json"),
        transport: QuietMailTransport = .servers,
        account: @escaping () -> QuietMailAccount? = { QuietMailKeychain().load() },
        confirm: @escaping () async -> Bool = QuietMailOutbox.askWhoItIs,
        renewal: Duration = .seconds(30),
        lasts: Duration = .seconds(60)
    ) {
        self.file = file
        self.transport = transport
        self.account = account
        self.confirm = confirm
        self.renewal = renewal
        self.lasts = lasts
        journal = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Journal.self, from: $0) } ?? Journal()
        for (id, record) in journal.records {
            switch record.stage {
            case .sending where record.isAnother == true:
                journal.records[id]?.stage = .uncertain
                problems[id] = .closed
            case .sending:
                journal.records[id] = nil
                problems[id] = .closed
            case .handedOver:
                journal.records[id]?.stage = .uncertain
            case .uncertain, .sent: break
            }
        }
        // The oldest are long settled on the host.
        for old in journal.records.sorted(by: { $0.value.at > $1.value.at }).dropFirst(500) { journal.records[old.key] = nil }
        records = journal.records
        untold = journal.untold
    }

    /// Sends `letter`, unless it was sent, is being sent or may have been.
    /// `again` is the person's own word about one that may have been. `chat`
    /// is the one it was tapped in, whichever is open when it ends.
    func send(_ letter: QuietMailLetter, in chat: String?, through host: QuietMailHost, again: Bool = false) async {
        let id = letter.draft
        let before = records[id]
        guard !busy.contains(id), before?.stage != .sent, before == nil || again else { return }
        busy.insert(id)
        problems[id] = nil
        let background = Background()
        defer {
            busy.remove(id)
            background.end()
        }
        guard let account = account(), account.senders.contains(letter.from) else { return problems[id] = .noAccount }
        guard letter.isWhole else { return problems[id] = .notWhole }
        guard await confirm() else { return problems[id] = .notConfirmed }

        let date = Date()
        guard note(id, Record(stage: .sending, revision: letter.revision, digest: letter.content.digest(from: letter.from), at: date,
                              isAnother: before == nil ? nil : true)) else {
            note(id, before)
            return problems[id] = .noRoom
        }
        do {
            try await host.claim(id, revision: letter.revision, device: device, again: again)
        } catch {
            note(id, before)
            problems[id] = .host(error as? QuietMailHostFailure ?? .unreachable)
            // It may have got the turn, and its answer was lost.
            if problems[id] == .host(.unreachable) { try? await host.settle(id, as: again ? .uncertain : .draft, device: device) }
            return
        }
        do {
            try await deliver(letter, as: account, date: date, through: host)
        } catch is QuietMailUncertain {
            change(id) { $0.stage = .uncertain }
            await report(id, to: host)
            return
        } catch {
            note(id, before)
            problems[id] = error as? Problem ?? .mail(error as? QuietMailFailure ?? .dropped)
            try? await host.settle(id, as: again ? .uncertain : .draft, device: device)
            return
        }
        journal.known.formUnion(letter.content.everyone.map(\.key))
        hold(Self.words(for: letter), about: id, for: chat)
        change(id) { $0.stage = .sent }
        await report(id, to: host)
        let kept: Void? = try? await transport.keep(account, letter, date)
        change(id) { $0.isKept = kept != nil }
    }

    /// Hands it to the server while the host keeps this device's turn. An
    /// error other than `QuietMailUncertain` means that nothing was sent.
    private func deliver(_ letter: QuietMailLetter, as account: QuietMailAccount, date: Date, through host: QuietMailHost) async throws {
        let id = letter.draft
        var isOver = false
        var renewing: Task<Void, Never>?
        let delivery = Task {
            try await transport.deliver(account, letter, date) { [weak self] in
                renewing?.cancel()
                // Without somebody to ask there is no yes.
                guard let self else { throw Problem.closed }
                try await askForTheLastLine(id, of: host)
            }
        }
        renewing = Task {
            while (try? await Task.sleep(for: renewal)) != nil {
                do {
                    try await host.renew(id, device: device, last: false)
                } catch QuietMailHostFailure.conflict where !Task.isCancelled {
                    isOver = true
                    return delivery.cancel()
                } catch {
                    // Out of reach for now. The last line needs its yes.
                }
            }
        }
        defer { renewing?.cancel() }
        do {
            try await delivery.value
        } catch where isOver && !(error is QuietMailUncertain) {
            throw Problem.host(.conflict)
        }
    }

    private func askForTheLastLine(_ id: String, of host: QuietMailHost) async throws {
        for wait in [0.0, 2, 5] {
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            // It goes on while the device sleeps.
            let asked = ContinuousClock.now
            do {
                try await host.renew(id, device: device, last: true)
            } catch QuietMailHostFailure.unreachable {
                continue
            } catch {
                throw Problem.host(error as? QuietMailHostFailure ?? .unreachable)
            }
            guard handOver(id) else { throw Problem.noRoom }
            if ContinuousClock.now - asked < lasts { return }
        }
        throw Problem.host(.unreachable)
    }

    /// When a row's email went from this device. The host keeps its text for
    /// a week, and the chat is there for longer.
    func sentHere(_ row: QuietMailRow) -> Date? {
        guard case .draft(let id) = row, let record = records[id], record.stage == .sent else { return nil }
        return record.at
    }

    /// The person found one that may have been sent: it did arrive.
    func arrived(_ draft: QuietMailDraft, in chat: String?, through host: QuietMailHost) async {
        let id = draft.id, before = records[id]
        guard !busy.contains(id), before?.stage == .uncertain || before == nil && draft.state == .uncertain else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        problems[id] = nil
        journal.known.formUnion(draft.content.everyone.map(\.key))
        let people = draft.content.everyone.map(\.address).formatted(.list(type: .and)), subject = Self.named(draft.content.subject)
        hold(subject.isEmpty
            ? String(localized: "The email to \(people) did arrive.")
            : String(localized: "The email “\(subject)” to \(people) did arrive."), about: id, for: chat)
        note(id, Record(stage: .sent, revision: before?.revision ?? draft.revision, digest: before?.digest ?? "", at: before?.at ?? draft.since ?? Date()))
        await report(id, to: host)
    }

    /// The person's No. Nothing was sent, and the agent hears so.
    func decline(_ draft: QuietMailDraft, in chat: String?, through host: QuietMailHost) async {
        guard !busy.contains(draft.id), records[draft.id] == nil else { return }
        busy.insert(draft.id)
        defer { busy.remove(draft.id) }
        problems[draft.id] = nil
        do {
            try await host.settle(draft.id, as: .declined, device: device)
            let subject = Self.named(draft.content.subject)
            hold(subject.isEmpty
                ? String(localized: "I won't send that email.")
                : String(localized: "I won't send the email “\(subject)”."), about: draft.id, for: chat)
            save()
        } catch {
            problems[draft.id] = .host(error as? QuietMailHostFailure ?? .unreachable)
        }
    }

    /// After a relaunch or a lost answer: the host hears what this device
    /// knows. True when it was told something: `draft` is from before that.
    @discardableResult
    func reconcile(_ draft: QuietMailDraft, with host: QuietMailHost) async -> Bool {
        guard !busy.contains(draft.id) else { return false }
        if let record = records[draft.id] {
            guard !record.isReported || record.stage == .sent && draft.state != .sent else { return false }
            await report(draft.id, to: host)
            return true
        } else if draft.claimedBy == device, draft.state == .sending || draft.state == .uncertain && problems[draft.id] != nil {
            // It ended here with nothing sent, and the host didn't hear. Of an
            // earlier try that may have gone, the host knows itself.
            try? await host.settle(draft.id, as: .draft, device: device)
            return true
        }
        return false
    }

    /// Written down with the next `save`.
    private func hold(_ words: String, about id: String, for chat: String?) {
        guard let chat else { return }
        untold[id] = Untold(words: words, chat: chat)
        held += 1
    }

    /// Says one of the things the open chat's agent is still to hear. Taken
    /// off the disk first, so it is never said twice, and put back when
    /// `say` answers that the chat didn't take it.
    func tell(in chat: String, isSame: (String, String) -> Bool = { $0 == $1 }, _ say: (String) async -> Bool) async {
        guard !isTelling, let (id, next) = untold.first(where: { isSame($0.value.chat, chat) }) else { return }
        isTelling = true
        defer { isTelling = false }
        untold[id] = nil
        // What can't be taken off would be said again at the next launch.
        guard save() else { return untold[id] = next }
        if await !say(next.words), untold[id] == nil {
            untold[id] = next
            save()
        }
    }
    private var isTelling = false

    func forgetProblem(_ id: String) { problems[id] = nil }

    /// The subject, in a message the person is the one to say. The agent wrote
    /// it, maybe from someone else's email, so it can't end its own quotes or
    /// go on for long. One between two letters ends nothing: it is how Hebrew
    /// shortens words.
    static func named(_ subject: String) -> String {
        let letters = Array(subject)
        let plain = String(letters.enumerated().filter { index, letter in
            guard "“”„\"״".contains(letter) else { return true }
            return "\"״”".contains(letter) && index > 0 && index + 1 < letters.count && letters[index - 1].isHebrew && letters[index + 1].isHebrew
        }.map(\.element)).replacingOccurrences(of: "”", with: "״")
        return plain.count > 80 ? plain.prefix(79) + "…" : plain
    }

    private static func words(for letter: QuietMailLetter) -> String {
        let people = letter.content.everyone.map(\.address).formatted(.list(type: .and))
        let subject = named(letter.content.subject)
        switch (subject.isEmpty, letter.isEdited) {
        case (false, false): return String(localized: "I sent the email “\(subject)” to \(people).")
        case (false, true): return String(localized: "I sent the email “\(subject)” to \(people), with my own changes.")
        case (true, false): return String(localized: "I sent the email to \(people).")
        case (true, true): return String(localized: "I sent the email to \(people), with my own changes.")
        }
    }

    private func report(_ id: String, to host: QuietMailHost) async {
        guard let record = records[id], record.stage == .sent || record.stage == .uncertain else { return }
        for wait in [0.0, 1, 3] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            do {
                try await host.settle(id, as: record.stage == .sent ? .sent : .uncertain, device: device)
                return change(id) { $0.isReported = true }
            } catch QuietMailHostFailure.unreachable {
                continue
            } catch {
                return
            }
        }
    }

    private func handOver(_ id: String) -> Bool {
        guard var record = records[id] else { return false }
        record.stage = .handedOver
        return note(id, record)
    }

    private func change(_ id: String, _ work: (inout Record) -> Void) {
        guard var record = records[id] else { return }
        work(&record)
        note(id, record)
    }

    @discardableResult
    private func note(_ id: String, _ record: Record?) -> Bool {
        records[id] = record
        journal.records[id] = record
        return save()
    }

    /// On the disk, not only on its way there, before it says so.
    @discardableResult
    private func save() -> Bool {
        journal.untold = untold
        do {
            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Another device's copy of this one would say what it never did.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            try JSONEncoder().encode(journal).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.synchronize()
            return true
        } catch {
            return false
        }
    }

    /// Face ID, Touch ID or the passcode, when Settings asks for it.
    static func askWhoItIs() async -> Bool {
        guard UserDefaults.standard.bool(forKey: QuietMailIdentity.asksKey) else { return true }
        return await BiometricAuth.authenticate(reason: String(localized: "Send the email"))
    }

    /// Time to finish with the app put aside. When iOS wants it back the app
    /// is only stopped, not ended, and the connection says how it went.
    private final class Background {
        private var task = UIBackgroundTaskIdentifier.invalid

        init() {
            task = UIApplication.shared.beginBackgroundTask(withName: "quiet.mail") { [weak self] in self?.end() }
        }

        func end() {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
    }
}

/// What a card says of its draft, from what this device did and what the host
/// says. This device's own word goes first: a host can't make a sent email
/// one to send.
enum QuietMailStanding: Equatable {
    case waiting
    case sending
    case sendingElsewhere
    case sent(Date?, here: Bool)
    case uncertain(here: Bool)
    case declined

    static func of(_ draft: QuietMailDraft, record: QuietMailOutbox.Record?, isBusy: Bool, device: String) -> QuietMailStanding {
        if record?.stage == .sent { return .sent(record?.at, here: true) }
        if isBusy { return .sending }
        if let record, record.stage != .sending {
            return draft.state == .sent ? .sent(draft.since, here: draft.claimedBy == device) : .uncertain(here: true)
        }
        switch draft.state {
        case .draft: return .waiting
        case .declined: return .declined
        case .sending: return draft.claimedBy == device ? .waiting : .sendingElsewhere
        case .sent: return .sent(draft.since, here: false)
        case .uncertain: return .uncertain(here: false)
        }
    }
}

private extension Character {
    var isHebrew: Bool { unicodeScalars.first.map { (0x05D0...0x05EA).contains($0.value) } ?? false }
}
