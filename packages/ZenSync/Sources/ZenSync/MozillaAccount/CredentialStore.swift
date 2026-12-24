import Foundation
import Security

/// Keeps the account sign-in in the Keychain. The refresh token and the Sync key together
/// decrypt everything the account syncs, so they never touch a plain file.
public enum CredentialStore {
    private static let service = "zen-mobile.mozilla-account"
    private static let account = "default"

    public static func load() -> AccountCredentials? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return try? JSONDecoder().decode(AccountCredentials.self, from: data)
    }

    public static func save(_ credentials: AccountCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        SecItemDelete(baseQuery as CFDictionary)
        var attributes = baseQuery
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw ZenSyncError.malformed("the Keychain refused to store the sign-in (status \(status))")
        }
    }

    public static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
