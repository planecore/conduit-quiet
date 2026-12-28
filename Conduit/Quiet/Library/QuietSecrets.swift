import Foundation
import Security

/// Small secrets by name, in the Keychain: this device's only, or iCloud's,
/// which Apple passes between the person's own devices end to end encrypted.
struct QuietSecrets {
    let service: String
    var syncs = false

    private func query(_ name: String, synced: Any) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: name, kSecAttrSynchronizable as String: synced]
    }

    private func read(_ name: String, synced: Bool) -> String? {
        var query = query(name, synced: synced)
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private func add(_ value: String, _ name: String, synced: Bool) -> Bool {
        var item = query(name, synced: synced)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = synced
            ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    subscript(name: String) -> String? {
        get {
            if syncs, let value = read(name, synced: true) { return value }
            guard let value = read(name, synced: false) else { return nil }
            // Kept here before these went to the other devices.
            if syncs, add(value, name, synced: true) { SecItemDelete(query(name, synced: false) as CFDictionary) }
            return value
        }
        nonmutating set {
            SecItemDelete(query(name, synced: kSecAttrSynchronizableAny) as CFDictionary)
            guard let newValue else { return }
            if syncs, add(newValue, name, synced: true) { return }
            add(newValue, name, synced: false)
        }
    }
}
