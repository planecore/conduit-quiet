import Foundation
import Security

/// Small secrets by name, in this device's Keychain only.
struct QuietSecrets {
    let service: String

    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: name]
    }

    subscript(name: String) -> String? {
        get {
            var query = query(name)
            query[kSecReturnData as String] = true
            var found: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        nonmutating set {
            SecItemDelete(query(name) as CFDictionary)
            guard let newValue else { return }
            var item = query(name)
            item[kSecValueData as String] = Data(newValue.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
