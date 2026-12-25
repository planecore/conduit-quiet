import Contacts
import Foundation

/// Contacts shared whole, instead of one by one. Everyone goes in as
/// upstream's picked people, so the host and the sync see nothing new. The
/// host keeps 200 people at most, so past that go whoever a message named
/// lately, then the fullest cards.
enum QuietEveryone {
    static let key = "quiet.contacts.everyone"
    /// Who this added, so going back leaves the people picked by hand.
    static let addedKey = "quiet.contacts.added"
    static let totalKey = "quiet.contacts.total"
    /// Whoever a message named, latest first.
    static let namedKey = "quiet.contacts.named"
    /// At most this many places go to them.
    static let namedLimit = 60
    /// Everyone the host has no room for, as last read.
    @MainActor static var leftOut: [PhonePerson] = []

    /// `people` with everyone in Contacts beside those picked by hand. An
    /// added person who has since been given a relation counts as picked.
    static func merged(_ all: [PhonePerson], into people: [PhonePerson],
                       added: Set<String>, named: [String] = []) -> (people: [PhonePerson], added: Set<String>) {
        let picked = withoutAdded(people, added: added)
        let pickedIDs = Set(picked.map(\.id))
        var seen = pickedIDs
        let rest = all.filter { seen.insert($0.id).inserted }
            .sorted { (rank($0, named), fullness($0), $1.name) > (rank($1, named), fullness($1), $0.name) }
            .prefix(max(0, PhonePerson.maximum - picked.count))
        return (picked + rest, Set(rest.map(\.id)))
    }

    static func withoutAdded(_ people: [PhonePerson], added: Set<String>) -> [PhonePerson] {
        people.filter { !added.contains($0.id) || $0.relation?.isEmpty == false }
    }

    private static func rank(_ person: PhonePerson, _ named: [String]) -> Int {
        named.firstIndex(of: person.id).map { named.count - $0 } ?? 0
    }

    /// The people a message may be about, the surest first. A Hebrew word
    /// can carry small words at its front ("לפלוני", "ושל"), so it is looked for
    /// without them too.
    static func named(in text: String, among people: [PhonePerson], limit: Int = 10) -> [PhonePerson] {
        var said: Set<String> = []
        for word in words(text) {
            said.insert(word)
            var rest = Substring(word)
            for _ in 0..<2 {
                guard let first = rest.first, "ולבכמשה".contains(first), rest.count > 2 else { break }
                rest = rest.dropFirst()
                said.insert(String(rest))
            }
        }
        guard !said.isEmpty else { return [] }
        let matches = people.compactMap { person -> (person: PhonePerson, share: Double, count: Int)? in
            let name = words(person.name)
            let found = name.filter { said.contains($0) }.count
            let nickname = person.nickname.map(words) ?? []
            if !nickname.isEmpty, nickname.allSatisfy(said.contains) { return (person, 1, nickname.count) }
            guard found > 0, found == name.count || name.contains(where: { $0.count > 2 && said.contains($0) }) else {
                return nil
            }
            return (person, Double(found) / Double(name.count), found)
        }
        return matches.sorted { ($0.count, $0.share, $1.person.name) > ($1.count, $1.share, $0.person.name) }
            .prefix(limit).map(\.person)
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 }
    }

    private static func fullness(_ person: PhonePerson) -> Int {
        (person.phones.isEmpty ? 0 : 4) + (person.birthday == nil ? 0 : 2) + (person.nickname == nil ? 0 : 2)
            + (person.emails.isEmpty ? 0 : 1)
    }

    /// Everyone Contacts lets the app read; nil when it can't be read.
    static func readAll() async -> [PhonePerson]? {
        await Task.detached(priority: .utility) { () -> [PhonePerson]? in
            let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
                + [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactOrganizationNameKey,
                   CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactBirthdayKey].map { $0 as CNKeyDescriptor }
            var people: [PhonePerson] = []
            do {
                try CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
                    // A card with no way to reach anyone says nothing.
                    if let person = PhonePerson(contact: contact), !(person.phones.isEmpty && person.emails.isEmpty) {
                        people.append(person)
                    }
                }
            } catch {
                return nil
            }
            return people
        }.value
    }

    struct NoAccess: Error {}
}

extension AppState {
    /// Shares everyone in Contacts, or goes back to the people picked.
    func quietShareEveryone(_ on: Bool) async throws {
        let defaults = UserDefaults.standard
        if on {
            await phoneSync.requestContactsAccess()
            guard phoneSync.contactsAccess.canRead else { throw QuietEveryone.NoAccess() }
            defaults.set(true, forKey: QuietEveryone.key)
            await quietRefreshEveryone()
        } else {
            let added = Set(defaults.stringArray(forKey: QuietEveryone.addedKey) ?? [])
            defaults.set(false, forKey: QuietEveryone.key)
            defaults.removeObject(forKey: QuietEveryone.addedKey)
            defaults.removeObject(forKey: QuietEveryone.totalKey)
            defaults.removeObject(forKey: QuietEveryone.namedKey)
            QuietEveryone.leftOut = []
            phoneSync.savePeople(QuietEveryone.withoutAdded(phoneSync.people, added: added))
            await runPhoneSync(reason: .manual)
        }
    }

    /// Brings in who was added to Contacts since, and drops who was deleted.
    func quietRefreshEveryone() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: QuietEveryone.key), phoneSync.preferences.contacts,
              let all = await QuietEveryone.readAll() else { return }
        // Read again: the switch may have gone off while Contacts was read.
        guard defaults.bool(forKey: QuietEveryone.key) else { return }
        let added = Set(defaults.stringArray(forKey: QuietEveryone.addedKey) ?? [])
        let named = defaults.stringArray(forKey: QuietEveryone.namedKey) ?? []
        let next = QuietEveryone.merged(all, into: phoneSync.people, added: added, named: named)
        let shared = Set(next.people.map(\.id))
        QuietEveryone.leftOut = all.filter { !shared.contains($0.id) }
        defaults.set(next.added.sorted(), forKey: QuietEveryone.addedKey)
        defaults.set(all.count, forKey: QuietEveryone.totalKey)
        guard next.people != phoneSync.people else { return }
        phoneSync.savePeople(next.people)
        await runPhoneSync(reason: .manual)
    }

    /// Someone the message names, whom the host had no room for, is shared
    /// before it goes, so the agent finds them. Waits a moment at most: the
    /// message matters more.
    func quietShareNamed(in text: String) async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: QuietEveryone.key), phoneSync.preferences.contacts else { return }
        let found = QuietEveryone.named(in: text, among: QuietEveryone.leftOut).map(\.id)
        guard !found.isEmpty else { return }
        let before = (defaults.stringArray(forKey: QuietEveryone.namedKey) ?? []).filter { !found.contains($0) }
        defaults.set(Array((found + before).prefix(QuietEveryone.namedLimit)), forKey: QuietEveryone.namedKey)
        let sharing = Task { await quietRefreshEveryone() }
        await HermesFocusFilter.bounded(timeout: 3) { await sharing.value }
    }
}
