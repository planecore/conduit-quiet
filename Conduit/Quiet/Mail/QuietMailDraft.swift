import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A file that goes with an email. The name is as it will arrive, and the
/// size and hash are of the bytes this device holds.
struct QuietMailAttachment: Codable, Equatable, Identifiable {
    var index: Int
    var name: String
    var size: Int
    var sha256: String

    var id: Int { index }

    /// By the name's ending, as the person's Mail would see it: never what
    /// the host says it is.
    var type: String {
        let type = UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return type.hasPrefix("multipart/") || type.hasPrefix("message/") ? "application/octet-stream" : type
    }

    /// What kind of file the person's Mail would open it as, in words.
    var kind: String {
        let type = UTType(filenameExtension: (name as NSString).pathExtension)
        guard let type, !type.isDynamic, let words = type.localizedDescription else { return String(localized: "Unknown kind of file") }
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// A picture or a PDF by its name, with something else in it.
    func isOtherThanNamed(_ data: Data) -> Bool {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return false }
        if type.conforms(to: .pdf) { return data.prefix(1024).range(of: Data("%PDF".utf8)) == nil }
        guard type.conforms(to: .image), !type.conforms(to: .svg) else { return false }
        return CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType) == nil
    }

    static func safeName(_ text: String) -> String {
        // A quote is a letter of everyday names, as in the Hebrew for Report.
        let shown = QuietMailText.visible(text).text
            .components(separatedBy: CharacterSet(charactersIn: "/\\\n\t")).filter { !$0.isEmpty }.last?
            .replacingOccurrences(of: ":", with: "-") ?? ""
        let name = shown.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        guard name.count > 100 else { return name.isEmpty ? "file" : name }
        let ending = (name as NSString).pathExtension
        return ending.isEmpty || ending.count > 10 ? String(name.prefix(100)) : "\(name.prefix(99 - ending.count)).\(ending)"
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Everything in an email the person reads before Send. What is sent is a
/// value of this, the very one that was on screen: nothing is read again from
/// the host on the way out.
struct QuietMailContent: Codable, Equatable {
    var to: [QuietMailAddress] = []
    var cc: [QuietMailAddress] = []
    var bcc: [QuietMailAddress] = []
    var subject = ""
    var body = ""
    var inReplyTo: String?
    var attachments: [QuietMailAttachment] = []

    /// Once each, as the server is told them.
    var everyone: [QuietMailAddress] {
        (to + cc + bcc).reduce(into: []) { all, next in
            if !all.contains(where: { $0.isSame(next) }) { all.append(next) }
        }
    }

    /// Of all of it and who it is from: the same only for the same email.
    func digest(from: QuietMailAddress) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        struct All: Encodable { var from: QuietMailAddress; var content: QuietMailContent }
        return QuietMailAttachment.hash((try? encoder.encode(All(from: from, content: self))) ?? Data())
    }
}

/// The email a draft answers, as the agent says it read it. Shown beside the
/// draft and never sent: only its id goes along, and that is in the draft's
/// content too.
struct QuietMailAnswered: Equatable {
    /// To everyone on it, rather than only to who wrote it.
    var toAll = false
    var from = ""
    var subject = ""
    var date = ""
    var quote = ""
    var messageID: String?
    /// Characters that don't show, taken out of their email.
    var hidden = 0
    var sender: QuietMailAddress?
    /// Where its writer asks for answers.
    var replyTo: QuietMailAddress?
    /// Everyone else who was on it.
    var others: [QuietMailAddress] = []

    init?(_ json: [String: Any]?) {
        guard let json else { return nil }
        var hidden = (json["hidden"] as? Int).map { max(0, $0) } ?? 0
        func clean(_ key: String) -> String {
            let seen = QuietMailText.visible(json[key] as? String ?? "")
            hidden += seen.hidden
            return seen.text
        }
        func line(_ key: String) -> String { clean(key).components(separatedBy: .newlines).joined(separator: " ") }
        toAll = json["all"] as? Bool ?? false
        from = line("from")
        subject = line("subject")
        date = line("date")
        quote = clean("quote").trimmingCharacters(in: .whitespacesAndNewlines)
        messageID = (json["message_id"] as? String).flatMap(QuietMailMIME.reference)
        sender = QuietMailAddress(from)
        replyTo = QuietMailAddress(line("reply_to"))
        others = ["to", "cc"].flatMap { json[$0] as? [String] ?? [] }.compactMap(QuietMailAddress.init)
        self.hidden = hidden
    }

    /// What is odd about answering it to `person`.
    func warning(for person: QuietMailAddress) -> QuietMailWarning? {
        if sender?.isSame(person) == true || others.contains(where: { $0.isSame(person) }) { return nil }
        return replyTo?.isSame(person) == true ? .answersElsewhere : .notOnIt
    }
}

/// A draft as the host keeps it (host/hermes-plugin-conduit-quiet-mail), read
/// without trusting it: what can't be shown is taken out and counted, and a
/// recipient that can't be read stops Send until the person has put it right.
struct QuietMailDraft: Equatable, Identifiable {
    enum State: String { case draft, sending, sent, declined, uncertain }
    enum Field: String { case to, cc, bcc }
    /// Where it was begun, when that wasn't in the chat it is shown in.
    enum Begun: String { case task, chat, unknown }
    struct Unreadable: Equatable {
        var field: Field
        var text: String
    }

    let id: String
    var revision: Int
    var state: State = .draft
    /// When it took on that state.
    var since: Date?
    /// The device whose Send is under way, as it named itself.
    var claimedBy: String?
    /// Who wrote this revision: the person, in Edit, or the agent.
    var isEdited = false
    var content = QuietMailContent()
    var answered: QuietMailAnswered?
    /// Recipients as written, that aren't addresses, and where they were.
    var unreadable: [Unreadable] = []
    /// Characters that don't show, taken out of what the agent wrote: by the
    /// host, and by this app of what the host let through.
    var hidden = 0
    var begun: Begun?

    static let idPattern = "draft-[0-9a-f]{20}"

    static func isID(_ text: String) -> Bool { text.range(of: "^\(idPattern)$", options: .regularExpression) != nil }

    init(id: String, revision: Int, content: QuietMailContent) {
        self.id = id
        self.revision = revision
        self.content = content
    }

    init?(_ json: [String: Any]) {
        guard let id = json["id"] as? String, Self.isID(id), let revision = json["revision"] as? Int else { return nil }
        self.id = id
        self.revision = revision
        // A state this version doesn't know can't be sent from.
        state = State(rawValue: json["state"] as? String ?? "") ?? .uncertain
        since = (json["since"] as? Double).map(Date.init(timeIntervalSince1970:))
        claimedBy = json["claimed_by"] as? String
        isEdited = json["edited_by_person"] as? Bool ?? false
        begun = (json["begun"] as? String).flatMap(Begun.init)

        var hidden = (json["hidden"] as? Int).map { max(0, $0) } ?? 0
        func clean(_ text: String) -> String {
            let seen = QuietMailText.visible(text)
            hidden += seen.hidden
            return seen.text
        }
        var unreadable: [Unreadable] = []
        func people(_ field: Field) -> [QuietMailAddress] {
            (json[field.rawValue] as? [Any] ?? []).reduce(into: []) { found, next in
                let text = next as? String ?? ""
                let shown = clean(text)
                if let person = QuietMailAddress(text) ?? (shown.contains("\n") ? nil : QuietMailAddress(shown)) {
                    if !found.contains(where: { $0.isSame(person) }) { found.append(person) }
                } else {
                    unreadable.append(.init(field: field, text: shown.replacingOccurrences(of: "\n", with: "⏎")))
                }
            }
        }
        content.to = people(.to)
        content.cc = people(.cc)
        content.bcc = people(.bcc)
        content.subject = clean(json["subject"] as? String ?? "")
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        content.body = clean(json["body"] as? String ?? "")
        let reply = json["reply"] as? [String: Any]
        answered = QuietMailAnswered(reply)
        content.inReplyTo = answered?.messageID
        content.attachments = (json["attachments"] as? [[String: Any]] ?? []).enumerated().map { index, file in
            QuietMailAttachment(
                index: index, name: QuietMailAttachment.safeName(clean(file["name"] as? String ?? "")),
                size: file["size"] as? Int ?? 0, sha256: file["sha256"] as? String ?? ""
            )
        }
        self.unreadable = unreadable
        self.hidden = hidden
    }

    /// A field as Edit begins with it. What couldn't be read stays where it
    /// was, to be put right there: nobody hidden comes to stand under To.
    func typed(_ field: Field) -> String {
        let people = switch field {
        case .to: content.to
        case .cc: content.cc
        case .bcc: content.bcc
        }
        return (people.map(\.typed) + unreadable.filter { $0.field == field }.map(\.text)).joined(separator: ", ")
    }

    /// For the host: the person's own version of it.
    static func json(_ content: QuietMailContent) -> [String: Any] {
        ["to": content.to.map(\.typed), "cc": content.cc.map(\.typed), "bcc": content.bcc.map(\.typed),
         "subject": content.subject, "body": content.body, "attachments": content.attachments.map(\.index)]
    }
}
