import Foundation

public enum Difficulty: String, CaseIterable, Codable, Sendable {
    case easy, medium, hard

    /// How far off the note (in semitones) still counts.
    public var tolerance: Float {
        switch self {
        case .easy: return 2.0
        case .medium: return 1.25
        case .hard: return 0.6
        }
    }

    public var label: String { rawValue.capitalized }
}

public enum GameMode: String, CaseIterable, Codable, Sendable {
    /// Everyone sings every line.
    case together
    /// Singers take turns, one line each.
    case versus

    public var label: String {
        switch self {
        case .together: return "Sing together"
        case .versus: return "Versus"
        }
    }

    public var blurb: String {
        switch self {
        case .together: return "Everyone sings every line."
        case .versus: return "Singers take turns, line by line. Only the singer whose line it is scores."
        }
    }

    /// Which of `count` singers has line `line`. Nil when the line is everyone's.
    public func turn(forLine line: Int, singers count: Int) -> Int? {
        guard self == .versus, count > 1 else { return nil }
        return ((line % count) + count) % count
    }

    /// The lines singer number `index` (of `count`) is scored on. Nil means all of them.
    public func lines(forSinger index: Int, of count: Int, lineCount: Int) -> Set<Int>? {
        guard self == .versus, count > 1 else { return nil }
        return Set((0..<lineCount).filter { turn(forLine: $0, singers: count) == index })
    }
}

/// A stretch of singing to draw on screen.
public struct SungSegment: Equatable, Sendable {
    public var noteIndex: Int
    public var start: TimeInterval
    public var end: TimeInterval
    /// What was sung, moved into the octave of the note it was aimed at.
    public var midi: Float
    public var hit: Bool
}

/// Scores one singer against a chart as their pitch readings arrive.
public struct ScoreKeeper: Sendable {
    public static let maxScore = 10_000

    public let chart: Chart
    public var difficulty: Difficulty
    public private(set) var segments: [SungSegment] = []

    private let notes: [Note]
    private let lineOfNote: [Int]
    private let firstBeat: Int
    /// For each chart beat from `firstBeat`: the note sung on it, or -1.
    private let noteAtBeat: [Int]
    private var readings: [UInt16]
    private var hits: [UInt16]

    /// A beat counts if at least this share of the readings during it were on the note.
    private static let beatShare = 0.4

    /// `lines` limits scoring to those lines (for taking turns); nil scores every line.
    public init(chart: Chart, difficulty: Difficulty = .easy, lines: Set<Int>? = nil) {
        self.chart = chart
        self.difficulty = difficulty
        var notes: [Note] = []
        var lineOfNote: [Int] = []
        for (li, line) in chart.lines.enumerated() {
            for note in line.notes {
                notes.append(note)
                lineOfNote.append(li)
            }
        }
        self.notes = notes
        self.lineOfNote = lineOfNote
        let first = notes.map(\.startBeat).min() ?? 0
        let last = notes.map(\.endBeat).max() ?? 0
        firstBeat = first
        var map = [Int](repeating: -1, count: max(0, last - first))
        for (i, note) in notes.enumerated() where lines?.contains(lineOfNote[i]) ?? true {
            for b in note.startBeat..<note.endBeat where map[b - first] == -1 {
                map[b - first] = i
            }
        }
        noteAtBeat = map
        readings = [UInt16](repeating: 0, count: map.count)
        hits = [UInt16](repeating: 0, count: map.count)
    }

    static func weight(_ kind: Note.Kind) -> Double {
        switch kind {
        case .normal, .rap: return 1
        case .golden: return 2
        case .freestyle: return 0
        }
    }

    /// The note being sung at `time`, if any.
    public func noteIndex(at time: TimeInterval) -> Int? {
        let b = Int(chart.beat(at: time).rounded(.down)) - firstBeat
        guard b >= 0 && b < noteAtBeat.count, noteAtBeat[b] >= 0 else { return nil }
        return noteAtBeat[b]
    }

    /// Adds one pitch reading. `midi` is nil when nothing pitched was heard.
    public mutating func add(time: TimeInterval, midi: Float?) {
        let b = Int(chart.beat(at: time).rounded(.down)) - firstBeat
        guard b >= 0 && b < noteAtBeat.count else { return }
        let ni = noteAtBeat[b]
        guard ni >= 0 else { return }
        let note = notes[ni]
        if readings[b] < UInt16.max { readings[b] += 1 }
        guard let midi else { return }

        let target = Float(note.pitch)
        let folded = PitchMath.fold(midi, toward: target)
        let hit: Bool
        switch note.kind {
        case .rap, .freestyle: hit = true
        case .normal, .golden: hit = abs(folded - target) <= difficulty.tolerance
        }
        if hit && hits[b] < UInt16.max { hits[b] += 1 }

        // Hits are drawn on the note; misses where they were actually sung.
        // Notes with no set pitch show whatever was sung.
        let free = note.kind == .rap || note.kind == .freestyle
        let shown = hit && !free ? target : folded.rounded()
        if var last = segments.last, last.noteIndex == ni, last.hit == hit,
           abs(last.midi - shown) < 0.5, time - last.end < 0.2, time >= last.end {
            last.end = time
            segments[segments.count - 1] = last
        } else {
            segments.append(SungSegment(noteIndex: ni, start: time, end: time, midi: shown, hit: hit))
        }
    }

    /// What one line earned, and the most it could earn.
    private func tally(ofLine index: Int) -> (earned: Double, total: Double) {
        let line = chart.lines[index]
        var earned = 0.0, total = 0.0
        for b in max(0, line.startBeat - firstBeat)..<min(noteAtBeat.count, line.endBeat - firstBeat) {
            let ni = noteAtBeat[b]
            guard ni >= 0, lineOfNote[ni] == index else { continue }
            let w = Self.weight(notes[ni].kind)
            total += w
            if readings[b] > 0 && Double(hits[b]) >= Double(readings[b]) * Self.beatShare { earned += w }
        }
        if let quota = line.quota {
            total = min(total, Double(quota))
            earned = min(earned, total)
        }
        return (earned, total)
    }

    /// 0 to 10,000.
    public var score: Int {
        var earned = 0.0, total = 0.0
        for index in chart.lines.indices {
            let line = tally(ofLine: index)
            earned += line.earned
            total += line.total
        }
        guard total > 0 else { return 0 }
        return Int((Double(Self.maxScore) * earned / total).rounded())
    }

    /// Share of a line that was sung on the note, 0 to 1. Nil for lines with nothing to score.
    public func accuracy(ofLine index: Int) -> Double? {
        guard chart.lines.indices.contains(index) else { return nil }
        let r = tally(ofLine: index)
        return r.total > 0 ? r.earned / r.total : nil
    }

    public static func rating(forAccuracy a: Double) -> String {
        switch a {
        case 0.9...: return "Perfect!"
        case 0.7..<0.9: return "Great"
        case 0.5..<0.7: return "Good"
        case 0.25..<0.5: return "OK"
        default: return "Keep going"
        }
    }

    public static func title(forScore s: Int) -> String {
        switch s {
        case 9000...: return "Superstar"
        case 7500..<9000: return "Lead Singer"
        case 6000..<7500: return "Rising Star"
        case 4000..<6000: return "Backing Vocalist"
        case 2000..<4000: return "Shower Singer"
        default: return "Tone Deaf (but brave)"
        }
    }
}
