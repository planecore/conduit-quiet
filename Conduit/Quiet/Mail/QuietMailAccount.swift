import Foundation
import Security

/// The person's mail account, as this device alone knows it.
struct QuietMailAccount: Codable, Equatable, CustomStringConvertible, CustomReflectable {
    /// As the people written to see it.
    var name = ""
    /// The address an email is from, unless another one is picked.
    var address: QuietMailAddress
    /// Aliases and a custom domain's addresses, which the same account sends from.
    var others: [QuietMailAddress] = []
    /// The iCloud Mail address it signs in with, when `address` isn't that.
    var signIn: String?
    /// App-specific, made for this app at account.apple.com.
    var password: String
    var smtp = QuietMailServer.iCloudSMTP
    var imap = QuietMailServer.iCloudIMAP

    var username: String { signIn ?? address.address }
    /// Apple's pages say the part before the @ for reading mail, and the
    /// whole address where that doesn't work.
    var mailboxNames: [String] {
        let short = username.split(separator: "@").first.map(String.init) ?? username
        return short == username ? [username] : [short, username]
    }
    /// Everyone it can send as, each with the person's name.
    var senders: [QuietMailAddress] {
        ([address] + others).compactMap { QuietMailAddress(name: name, address: $0.address) }
    }

    /// Never the password, in a log or a crash report.
    var description: String { "QuietMailAccount" }
    var customMirror: Mirror { Mirror(self, children: []) }

    /// Apple shows it in four groups; pasted with spaces it is the same one.
    static func password(from typed: String) -> String {
        typed.components(separatedBy: .whitespacesAndNewlines).joined()
    }
}

/// One Keychain item for it: this device's only, readable while the device is
/// unlocked, in no backup that another device can open and never in iCloud.
struct QuietMailKeychain {
    var service = "com.matan.quiet.mail"
    private static let account = "account"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: Self.account,
         kSecAttrSynchronizable as String: false]
    }

    func load() -> QuietMailAccount? {
        var query = query
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(QuietMailAccount.self, from: data)
    }

    func save(_ account: QuietMailAccount) -> Bool {
        guard let data = try? JSONEncoder().encode(account) else { return false }
        let values: [String: Any] = [
            kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    func remove() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// What the cards and Settings show of the account. The password stays in the
/// Keychain and is read for a send or a check, never kept here.
@MainActor
final class QuietMailIdentity: ObservableObject {
    static let shared = QuietMailIdentity()

    static let asksKey = "quiet.mail.asks"

    @Published private(set) var senders: [QuietMailAddress] = []
    /// The address picked last on a card.
    @Published var chosen: QuietMailAddress?
    let keychain: QuietMailKeychain

    init(keychain: QuietMailKeychain = QuietMailKeychain()) {
        self.keychain = keychain
        refresh()
    }

    var isSetUp: Bool { !senders.isEmpty }
    var sender: QuietMailAddress? { chosen.flatMap { senders.contains($0) ? $0 : nil } ?? senders.first }

    func refresh() {
        #if DEBUG
        if let sample = QuietSampleMail.account {
            senders = sample.senders
            return
        }
        #endif
        senders = keychain.load()?.senders ?? []
    }

    func save(_ account: QuietMailAccount) -> Bool {
        defer { refresh() }
        return keychain.save(account)
    }

    func remove() {
        keychain.remove()
        refresh()
    }
}
