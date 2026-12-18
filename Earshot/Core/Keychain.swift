import Foundation
import Security

/// Stores API keys in the iOS Keychain (never in the app's files or their backups).
enum Keychain {
    static var claudeKey: String? {
        get { read("earshot.claude-api-key") }
        set { write("earshot.claude-api-key", newValue) }
    }

    static var mailKey: String? {
        get { read("earshot.mail-api-key") }
        set { write("earshot.mail-api-key", newValue) }
    }

    /// The published link to a work calendar. Anyone holding it can read the calendar, so it's kept here.
    static var calendarLink: String? {
        get { read("earshot.work-calendar-link") }
        set { write("earshot.work-calendar-link", newValue) }
    }

    private static func read(_ service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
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

    private static func write(_ service: String, _ value: String?) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
        ]
        SecItemDelete(base as CFDictionary)
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        // Readable while the phone is locked (after its first unlock), because notes are made in the background.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
