import Foundation

/// The App Group the app and its Screen Time extensions share. Each target's Info.plist carries
/// the group's name. (Same pattern as SchoolTime Mimic.)
enum ScreenShared {
    static let id = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? ""
    static let defaults = UserDefaults(suiteName: id) ?? .standard

    static var container: URL? {
        id.isEmpty ? nil : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }
}

/// A plain text record of what the coach did and when, kept on the device so real use can answer
/// the questions the spike didn't. Times, event names and counts only: never app names.
enum ScreenLog {
    static var fileURL: URL? { ScreenShared.container?.appendingPathComponent("screen-time-log.txt") }

    static func add(_ source: String, _ message: String) {
        guard let path = fileURL?.path else { return }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        let line = formatter.string(from: Date()) + "\t" + source + "\t" + message + "\n"
        // O_APPEND makes each write land whole at the end, even with several processes writing.
        let file = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard file >= 0 else { return }
        line.withCString { _ = write(file, $0, strlen($0)) }
        close(file)
    }

    static func read() -> String {
        guard let url = fileURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    /// Keeps the newest part once the file gets long. Called by the app, never by an extension.
    static func trim() {
        guard let url = fileURL, let text = try? String(contentsOf: url, encoding: .utf8), text.utf8.count > 400_000 else { return }
        let lines = text.split(separator: "\n").suffix(2500).joined(separator: "\n") + "\n"
        try? lines.write(to: url, atomically: true, encoding: .utf8)
    }

    static func clear() {
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }
}
