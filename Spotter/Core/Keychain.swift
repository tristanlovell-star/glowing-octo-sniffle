import Foundation
import Security

/// Stores the Claude API key in the iOS Keychain (never in the app's JSON file or backups of it).
enum Keychain {
    private static let service = "spotter.claude-api-key"
    private static let account = "default"

    static var apiKey: String? {
        get {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
                return nil
            }
            return key
        }
        set {
            let base: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(base as CFDictionary)
            guard let newValue, !newValue.isEmpty, let data = newValue.data(using: .utf8) else { return }
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    /// True when the user has entered their own key on this phone.
    static var hasOwnKey: Bool { apiKey != nil }

    /// The key to use: the user's own if they've entered one, else the one built into the app.
    static var effectiveKey: String? { apiKey ?? BuiltInKey.value }

    /// True when the AI coach can be used at all.
    static var hasKey: Bool { effectiveKey != nil }
}
