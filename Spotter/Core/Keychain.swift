import Foundation
import Security

/// Stores secrets in the iOS Keychain (never in the app's JSON file or backups of it):
/// the user's own Claude API key, and this phone's family-server token.
enum Keychain {
    private static let service = "spotter.claude-api-key"

    private static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            return nil
        }
        return value
    }

    private static func write(_ account: String, _ newValue: String?) {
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

    /// The user's own Claude API key, if they entered one.
    static var apiKey: String? {
        get { read("default") }
        set { write("default", newValue) }
    }

    /// This phone's token for the family server, issued when it joined.
    static var familyToken: String? {
        get { read("family-token") }
        set { write("family-token", newValue) }
    }

    /// True when the user has entered their own key on this phone.
    static var hasOwnKey: Bool { apiKey != nil }

    /// True when AI requests can go through the family server.
    static var canUseFamilyServer: Bool { familyToken != nil && ServerConfig.url != nil }

    /// A key held on this phone: the user's own if they've entered one, else the one built into the app.
    static var effectiveKey: String? { apiKey ?? BuiltInKey.value }

    /// True when the AI coach can be used at all.
    static var hasKey: Bool { effectiveKey != nil || canUseFamilyServer }
}
