import Foundation

/// A short running record of what the app did and when, kept on the phone and shown under
/// Settings › Diagnostics. It's there so a problem that happens in a pocket can be worked out afterwards.
/// It never contains what was said, only events ("transcribing started", "email sent").
enum Log {
    private static let lock = NSLock()
    private static var lines: [String] = []
    private static var file: URL?
    private static let limit = 500

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd MMM HH:mm:ss"
        return formatter
    }()

    /// Picks up the record from earlier runs.
    static func start(in folder: URL) {
        lock.lock()
        defer { lock.unlock() }
        let url = folder.appendingPathComponent("diagnostics.txt")
        file = url
        if let saved = try? String(contentsOf: url, encoding: .utf8) {
            lines = Array(saved.split(separator: "\n").map(String.init).suffix(limit))
        }
    }

    static func add(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append("\(stamp.string(from: Date()))  \(message)")
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
        if let file { try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8) }
    }

    /// Newest last.
    static var text: String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}

/// Runs `work`, but gives up after `seconds` so one stuck step can't hold up everything behind it.
/// `onTimeout` is a chance to tell the stuck thing to stop.
func withDeadline<T>(_ seconds: Double, doing what: String,
                     onTimeout: @escaping () async -> Void = {},
                     _ work: @escaping () async throws -> T) async throws -> T {
    let gate = OnceGate()
    return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
        let task = Task {
            do {
                let value = try await work()
                if gate.claim() { continuation.resume(returning: value) }
            } catch {
                if gate.claim() { continuation.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard gate.claim() else { return }
            task.cancel()
            continuation.resume(throwing: DeadlineError(what: what, seconds: seconds))
            await onTimeout()
        }
    }
}

struct DeadlineError: LocalizedError {
    var what: String
    var seconds: Double
    var errorDescription: String? { "Gave up \(what) after \(Int(seconds / 60)) min with no result." }
}

private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
