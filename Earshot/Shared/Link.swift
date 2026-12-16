import Foundation

// What the iPhone and Apple Watch apps say to each other. Compiled into both.

/// The phone's state, mirrored on the watch.
struct LinkState: Codable, Equatable {
    /// "off", "listening", "paused" or "interrupted".
    var mode: String = "off"
    var hearing = false
    var engagements = 0
    var items = 0

    func encoded() -> Data? { try? JSONEncoder().encode(self) }
    static func decode(_ data: Data?) -> LinkState? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(LinkState.self, from: data)
    }
}

enum LinkCommand: String {
    case pause, resume, mark
    /// The watch has started or stopped recording by itself, so the phone should stand down or carry on.
    case watchCaptureStarted, watchCaptureEnded
}

enum LinkKey {
    static let state = "state"
    static let command = "command"
    static let segment = "segment"
}
