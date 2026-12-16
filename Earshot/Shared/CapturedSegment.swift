import Foundation

/// One recorded engagement: the audio file plus what's needed to line it back up with the clock.
/// Silence is not recorded, so `spans` says what time of day each stretch of the file was captured.
struct CapturedSegment: Codable, Equatable {
    struct Span: Codable, Equatable {
        /// Seconds into the audio file.
        var offset: Double
        /// When that point was recorded.
        var at: Date
    }

    var id = UUID()
    var start: Date
    var end: Date
    var speechSeconds: Double = 0
    var fileName: String
    var spans: [Span] = []
    /// Loudness (dBFS) of the recorded audio, one value per `levelStep` seconds of file.
    var levels: [Int8] = []
    var levelStep: Double = 0.5
    /// "phone" or "watch".
    var source: String

    /// The time of day a point in the audio file was recorded.
    func date(atOffset offset: Double) -> Date {
        guard let span = spans.last(where: { $0.offset <= offset }) ?? spans.first else {
            return start.addingTimeInterval(offset)
        }
        return span.at.addingTimeInterval(offset - span.offset)
    }

    /// Average loudness between two points in the file, or nil if unknown.
    func level(from: Double, to: Double) -> Float? {
        guard !levels.isEmpty, levelStep > 0 else { return nil }
        let first = max(0, min(levels.count - 1, Int(from / levelStep)))
        let last = max(first, min(levels.count - 1, Int(to / levelStep)))
        let slice = levels[first...last]
        return Float(slice.reduce(0) { $0 + Int($1) }) / Float(slice.count)
    }
}
