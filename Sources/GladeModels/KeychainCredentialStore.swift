import Foundation
import Security

/// Stores the outside-model API key in this device's Keychain: service
/// `glade.outside-model`, account = base URL, accessible after first unlock
/// this-device-only, not synchronizable. Keys never enter Core Data or iCloud.
///
/// Uses the data-protection keychain when the app is provisioned for it, and
/// falls back to the login keychain (also never synchronized) for ad-hoc
/// signed development builds, which get `errSecMissingEntitlement`.
public struct KeychainCredentialStore: Sendable {
    public static let service = "glade.outside-model"
    let service: String

    public init(service: String = KeychainCredentialStore.service) { self.service = service }

    public enum KeychainError: Error, Equatable { case status(OSStatus) }

    private func baseQuery(account: String, dataProtection: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
        if dataProtection { q[kSecUseDataProtectionKeychain as String] = true }
        return q
    }

    public func save(_ key: String, for baseURL: URL) throws {
        let account = baseURL.absoluteString
        var status = add(key, account: account, dataProtection: true)
        if status == errSecMissingEntitlement {
            status = add(key, account: account, dataProtection: false)
        }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    private func add(_ key: String, account: String, dataProtection: Bool) -> OSStatus {
        SecItemDelete(baseQuery(account: account, dataProtection: dataProtection) as CFDictionary)
        var q = baseQuery(account: account, dataProtection: dataProtection)
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil)
    }

    public func read(for baseURL: URL) -> String? {
        for dp in [true, false] {
            var q = baseQuery(account: baseURL.absoluteString, dataProtection: dp)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data {
                return String(data: data, encoding: .utf8)
            }
        }
        return nil
    }

    public func delete(for baseURL: URL) {
        for dp in [true, false] {
            SecItemDelete(baseQuery(account: baseURL.absoluteString, dataProtection: dp) as CFDictionary)
        }
    }
}
