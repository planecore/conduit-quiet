import Foundation

/// What went wrong, for the person. A server's own words are quoted as such.
extension QuietMailOutbox.Problem {
    var words: String {
        switch self {
        case .mail(let failure): failure.words
        case .host(.unreachable): String(localized: "Not sent: your Hermes can't be reached right now.")
        case .host(.conflict): String(localized: "Not sent: the draft was changed, or is being sent from another device.")
        case .host(.gone): String(localized: "Not sent: the draft is no longer on your Hermes.")
        case .host(.elsewhere): String(localized: "Not sent: this draft belongs to another chat.")
        case .host(.noPlugin): String(localized: "Not sent: your Hermes' dashboard doesn't have the mail plugin any more.")
        case .host(.refused(let why)): String(localized: "Not sent: \(why)")
        case .closed: String(localized: "Not sent: the app was closed before it went out.")
        case .noAccount: String(localized: "Not sent: this address isn't set up on this device.")
        case .notConfirmed: String(localized: "Not sent.")
        case .notWhole: String(localized: "Not sent: a file isn't here yet.")
        case .noRoom: String(localized: "Not sent: this device has no room left.")
        }
    }
}

extension QuietMailFailure {
    var words: String {
        switch self {
        case .offline: String(localized: "Not sent: you're offline.")
        case .cannotReach(let host): String(localized: "Not sent: \(host) can't be reached.")
        case .notPrivate(let host): String(localized: "Not sent: the connection to \(host) isn't secure. Another network may help.")
        case .wrongPassword: String(localized: "Not sent: the mail server didn't take the password. Make a new app-specific password and put it in Settings > Mail.")
        case .recipientRefused(let address, let server): String(localized: "Not sent to anyone: the server doesn't take \(address). It says: \(server)")
        case .overLimit(let server): String(localized: "Not sent: your mail account is at its limit for now. The server says: \(server)")
        case .tooLarge: String(localized: "Not sent: it's larger than your mail server takes.")
        case .refused(let server): String(localized: "Not sent: the mail server said no. It says: \(server)")
        case .dropped: String(localized: "Not sent: the connection was lost.")
        case .timedOut: String(localized: "Not sent: the mail server took too long.")
        }
    }

    /// For Check connection, where there was nothing to send.
    var checkWords: String {
        switch self {
        case .offline: String(localized: "You're offline.")
        case .cannotReach(let host): String(localized: "\(host) can't be reached.")
        case .notPrivate(let host): String(localized: "The connection to \(host) isn't secure. Another network may help.")
        case .wrongPassword: String(localized: "The mail server didn't take the address and password. Use an app-specific password, not your Apple Account's own.")
        case .recipientRefused(_, let server), .overLimit(let server), .refused(let server): String(localized: "The mail server said no. It says: \(server)")
        case .tooLarge, .dropped: String(localized: "The connection was lost.")
        case .timedOut: String(localized: "The mail server took too long.")
        }
    }
}

extension QuietMailDraft.Begun {
    var words: String {
        switch self {
        case .task: String(localized: "Your bot began this draft in a side task of this chat.")
        case .chat: String(localized: "This draft was begun in the chat this task is for.")
        case .unknown: String(localized: "Your Hermes didn't note which chat this draft was begun in.")
        }
    }
}

extension QuietMailWarning {
    func words(for person: QuietMailAddress) -> String {
        switch self {
        case .nameIsAnother: String(localized: "The name says something else than the address it goes to.")
        case .foreignDomain(let shown): String(localized: "This domain is written “\(shown)” in other letters, and may only look like one you know.")
        case .foreignMailbox: String(localized: "This address has letters that may only look like ones you know.")
        case .notOnIt: String(localized: "They weren't on the email this answers.")
        case .answersElsewhere: String(localized: "That email asks for answers here, and not at the address it came from.")
        case .firstTime: String(localized: "You haven't written to them from here before.")
        }
    }

    /// Worth stopping for, not only worth knowing.
    var isSerious: Bool { self != .firstTime }
}
