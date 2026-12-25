import Contacts
import Foundation

/// Contacts shared whole, instead of one by one. Everyone goes in as
/// upstream's picked people, so the host and the sync see nothing new. The
/// host keeps 200 people at most, so past that the fullest cards go.
enum QuietEveryone {
    static let key = "quiet.contacts.everyone"
    /// Who this added, so going back leaves the people picked by hand.
    static let addedKey = "quiet.contacts.added"
    static let totalKey = "quiet.contacts.total"

    /// `people` with everyone in Contacts beside those picked by hand. An
    /// added person who has since been given a relation counts as picked.
    static func merged(_ all: [PhonePerson], into people: [PhonePerson],
                       added: Set<String>) -> (people: [PhonePerson], added: Set<String>) {
        let picked = withoutAdded(people, added: added)
        let pickedIDs = Set(picked.map(\.id))
        var seen = pickedIDs
        let rest = all.filter { seen.insert($0.id).inserted }
            .sorted { (fullness($0), $1.name) > (fullness($1), $0.name) }
            .prefix(max(0, PhonePerson.maximum - picked.count))
        return (picked + rest, Set(rest.map(\.id)))
    }

    static func withoutAdded(_ people: [PhonePerson], added: Set<String>) -> [PhonePerson] {
        people.filter { !added.contains($0.id) || $0.relation?.isEmpty == false }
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
        let next = QuietEveryone.merged(all, into: phoneSync.people, added: added)
        defaults.set(next.added.sorted(), forKey: QuietEveryone.addedKey)
        defaults.set(all.count, forKey: QuietEveryone.totalKey)
        guard next.people != phoneSync.people else { return }
        phoneSync.savePeople(next.people)
        await runPhoneSync(reason: .manual)
    }
}
