import Foundation

/// One shared text file in the App Group that the app and every extension append to.
/// A line is: time, who wrote it, what happened. Never app names, tokens or usage detail.
enum LabLog {
    static var fileURL: URL? { LabGroup.container?.appendingPathComponent("screen-time-lab-log.txt") }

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

    static func clear() {
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }

    /// "2m 05s" for the gap and elapsed figures.
    static func span(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 60)m \(String(format: "%02d", whole % 60))s"
    }
}
