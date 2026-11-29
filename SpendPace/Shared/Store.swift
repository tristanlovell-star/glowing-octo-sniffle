import Foundation
import Security

/// Everything the app remembers lives in the Keychain: the PocketSmith key, your
/// settings and the last snapshot (which holds dollar amounts). Nothing is written
/// to UserDefaults or to disk in the clear.
///
/// The app and its widget share one Keychain group, so the widget can read the key
/// and refresh by itself. Items are readable after the first unlock following a
/// restart, which lets the widget update while the phone is locked.
enum Store {
    private static let service = "spendpace"

    /// The shared group, from Info.plist ("<TeamID>.<bundle id>.shared"). Empty in
    /// unsigned simulator builds, where each target just uses its own keychain.
    private static let accessGroup: String? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SpendPaceKeychainGroup") as? String,
              !group.isEmpty, !group.hasPrefix("."), !group.contains("$(") else { return nil }
        return group
    }()

    private static func baseQuery(_ key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    static func data(for key: String) -> Data? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    static func set(_ data: Data?, for key: String) -> Bool {
        let query = baseQuery(key)
        guard let data else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        data(for: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private static func save<T: Encodable>(_ value: T?, _ key: String) {
        set(value.flatMap { try? JSONEncoder().encode($0) }, for: key)
    }

    static var apiKey: String? {
        get { data(for: "apiKey").flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : $0 } }
        set { set(newValue.flatMap { $0.isEmpty ? nil : Data($0.utf8) }, for: "apiKey") }
    }

    static var settings: SpendSettings {
        get { load(SpendSettings.self, "settings") ?? SpendSettings() }
        set { save(newValue, "settings") }
    }

    static var snapshot: SpendSnapshot? {
        get { load(SpendSnapshot.self, "snapshot") }
        set { save(newValue, "snapshot") }
    }

    /// Why the last refresh failed, if it did.
    static var lastError: String? {
        get { data(for: "lastError").flatMap { String(data: $0, encoding: .utf8) } }
        set { set(newValue.map { Data($0.utf8) }, for: "lastError") }
    }

    static func eraseEverything() {
        for key in ["apiKey", "settings", "snapshot", "lastError"] { set(nil, for: key) }
    }
}

/// Fetches fresh numbers and saves them for the app and widget to share.
enum SnapshotLoader {
    enum LoadError: LocalizedError {
        case notSetUp
        var errorDescription: String? { "Open Spend Pace to connect PocketSmith." }
    }

    @discardableResult
    static func refresh(now: Date = Date()) async -> Result<SpendSnapshot, Error> {
        guard let key = Store.apiKey else { return .failure(LoadError.notSetUp) }
        let client = PocketSmithClient(apiKey: key)
        var settings = Store.settings
        do {
            let userID: Int
            if let known = settings.userID {
                userID = known
            } else {
                let user = try await client.me()
                userID = user.id
                settings.userID = user.id
                if let currency = user.baseCurrencyCode { settings.currencyCode = currency.uppercased() }
                Store.settings = settings
            }
            let snapshot = try await SpendService.fetchSnapshot(client: client, settings: settings, userID: userID, now: now)
            Store.snapshot = snapshot
            Store.lastError = nil
            return .success(snapshot)
        } catch {
            Store.lastError = error.localizedDescription
            return .failure(error)
        }
    }
}
