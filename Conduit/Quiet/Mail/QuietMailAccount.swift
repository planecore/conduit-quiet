import Combine
import Foundation
import Security
import UIKit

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
    enum Found: Equatable {
        case account(QuietMailAccount)
        case none
        /// The Keychain didn't say: the device is locked, for one.
        case refused
    }

    var service = "com.matan.quiet.mail"
    /// The app's alone. On an iPhone its widgets and notifications have a
    /// Keychain of their own anyway; a Mac's share one, for the sign-in.
    var group = Self.ownGroup
    var copy: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
    private static let account = "account"

    private static var ownGroup: String? {
        #if targetEnvironment(macCatalyst)
        Bundle.main.object(forInfoDictionaryKey: "QuietMailKeychainGroup") as? String
        #else
        nil
        #endif
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: Self.account,
         kSecAttrSynchronizable as String: false]
    }

    func load() -> QuietMailAccount? { if case .account(let account) = read() { account } else { nil } }

    func read() -> Found {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        let status = copy(query as CFDictionary, &found)
        guard status == errSecSuccess, let item = found as? [String: Any] else { return status == errSecItemNotFound ? .none : .refused }
        guard let data = item[kSecValueData as String] as? Data, let account = try? JSONDecoder().decode(QuietMailAccount.self, from: data)
        else { return .none }
        // Saved before it had a group of its own. Where it can't be moved (a
        // build without a team) it stays as it was.
        if let group, item[kSecAttrAccessGroup as String] as? String != group {
            SecItemUpdate(self.query as CFDictionary, [kSecAttrAccessGroup as String: group] as CFDictionary)
        }
        return .account(account)
    }

    func save(_ account: QuietMailAccount) -> Bool {
        guard let data = try? JSONEncoder().encode(account) else { return false }
        let values: [String: Any] = [
            kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        let item = query.merging(values) { $1 }
        if let group {
            let status = SecItemAdd(item.merging([kSecAttrAccessGroup as String: group]) { $1 } as CFDictionary, nil)
            guard status == errSecMissingEntitlement else { return status == errSecSuccess }
        }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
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
    /// The Keychain has said that there is none. While it hasn't, nobody is
    /// asked to set up what may be there.
    @Published private(set) var isMissing = false
    /// The address picked last on a card.
    @Published var chosen: QuietMailAddress?
    let keychain: QuietMailKeychain

    init(keychain: QuietMailKeychain = QuietMailKeychain()) {
        self.keychain = keychain
        refresh()
        // First needed while the device was locked, it couldn't be read then.
        let times = [UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification]
        unlocks = Publishers.MergeMany(times.map { NotificationCenter.default.publisher(for: $0) })
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }
    private var unlocks: AnyCancellable?

    var sender: QuietMailAddress? { chosen.flatMap { senders.contains($0) ? $0 : nil } ?? senders.first }

    func refresh() {
        #if DEBUG
        if let sample = QuietSampleMail.account {
            senders = sample.senders
            return
        }
        if QuietSampleMail.isOn { return isMissing = true }
        #endif
        let found = keychain.read()
        guard found != .refused else { return }
        let senders = if case .account(let account) = found { account.senders } else { [QuietMailAddress]() }
        if self.senders != senders { self.senders = senders }
        if isMissing != senders.isEmpty { isMissing = senders.isEmpty }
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
