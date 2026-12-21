import Foundation

/// One sung syllable: when it starts, how long it lasts and which note it is.
public struct Note: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case normal
        /// Worth double.
        case golden
        /// Shown but never scored.
        case freestyle
        /// Scored on rhythm only: any voice counts.
        case rap
    }

    public var kind: Kind
    /// In chart beats (see `Chart.bpm`).
    public var startBeat: Int
    public var length: Int
    /// MIDI note number (60 = middle C).
    public var pitch: Int
    /// The syllable, with a leading space where a new word starts.
    public var text: String

    public var endBeat: Int { startBeat + length }

    public init(kind: Kind = .normal, startBeat: Int, length: Int, pitch: Int, text: String) {
        self.kind = kind
        self.startBeat = startBeat
        self.length = length
        self.pitch = pitch
        self.text = text
    }
}

/// One line of lyrics, shown on screen together.
public struct Line: Equatable, Sendable {
    public var notes: [Note]
    public var startBeat: Int { notes.first?.startBeat ?? 0 }
    public var endBeat: Int { notes.last?.endBeat ?? 0 }
    public var text: String { notes.map(\.text).joined().trimmingCharacters(in: .whitespaces) }
    /// When set, this many beats of singing earn the line full marks. Used where the
    /// line's time on screen is longer than its words take to sing.
    public var quota: Int?

    public init(notes: [Note], quota: Int? = nil) {
        self.notes = notes
        self.quota = quota
    }
}

/// A song's lyrics, timing and melody.
public struct Chart: Equatable, Sendable {
    public var title: String
    public var artist: String
    /// Chart beats per minute. (UltraStar files store a quarter of this.)
    public var bpm: Double
    /// Seconds from the start of the audio to beat 0.
    public var gap: TimeInterval
    public var lines: [Line]
    /// Any other `#KEY:value` headers from the file, keys upper-cased.
    public var headers: [String: String]

    public init(title: String, artist: String, bpm: Double, gap: TimeInterval, lines: [Line], headers: [String: String] = [:]) {
        self.title = title
        self.artist = artist
        self.bpm = bpm
        self.gap = gap
        self.lines = lines
        self.headers = headers
    }

    public var secondsPerBeat: TimeInterval { 60 / bpm }

    public func time(ofBeat beat: Double) -> TimeInterval { gap + beat * secondsPerBeat }
    public func beat(at time: TimeInterval) -> Double { (time - gap) / secondsPerBeat }

    public var firstNoteTime: TimeInterval { time(ofBeat: Double(lines.first?.startBeat ?? 0)) }
    public var lastNoteTime: TimeInterval { time(ofBeat: Double(lines.last?.endBeat ?? 0)) }

    public var allNotes: [Note] { lines.flatMap(\.notes) }

    /// Stable name for saving per-song settings.
    public var key: String { "\(artist)|\(title)".lowercased() }

    /// True for the songs that ship with the app, which are played by the built-in synth.
    public var isBuiltIn: Bool { headers["AUDIO"]?.uppercased() == "SYNTH" }

    /// The line being sung at `time`, or the next one coming up.
    public func lineIndex(at time: TimeInterval) -> Int? {
        let b = beat(at: time)
        return lines.firstIndex { Double($0.endBeat) > b }
    }
}

public enum ChartError: Error, Equatable {
    case noNotes
    case badTempo
    case unreadable
}

extension Chart {
    /// Reads a chart in the UltraStar text format, the common community format
    /// for karaoke charts:
    ///
    ///     #TITLE:Song
    ///     #ARTIST:Someone
    ///     #BPM:120
    ///     #GAP:2000
    ///     : 0 4 0 Hel
    ///     : 4 4 2 lo
    ///     - 10
    ///     * 12 8 4  world
    ///     E
    public static func parse(_ text: String) throws -> Chart {
        var headers: [String: String] = [:]
        var lines: [Line] = []
        var current: [Note] = []
        var relative = false
        var offset = 0
        var singer = 1

        func endLine() {
            if !current.isEmpty {
                lines.append(Line(notes: current))
                current = []
            }
        }

        parsing: for rawSub in text.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            var raw = String(rawSub)
            if raw.hasPrefix("\u{FEFF}") { raw.removeFirst() }
            guard let first = raw.first else { continue }

            switch first {
            case "#":
                guard let colon = raw.firstIndex(of: ":") else { continue }
                let key = raw[raw.index(after: raw.startIndex)..<colon].trimmingCharacters(in: .whitespaces).uppercased()
                let value = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
                if key == "RELATIVE" { relative = value.uppercased() == "YES" }

            case ":", "*", "F", "R", "G":
                // "<kind> <start> <length> <pitch> <text>"; the text keeps its own leading space.
                var rest = raw.dropFirst()[...]
                var numbers: [Int] = []
                while numbers.count < 3 {
                    rest = rest.drop(while: { $0 == " " || $0 == "\t" })
                    let digits = rest.prefix(while: { $0 == "-" || $0.isNumber })
                    guard let n = Int(digits) else { break }
                    numbers.append(n)
                    rest = rest.dropFirst(digits.count)
                }
                guard numbers.count == 3 else { continue }
                if rest.first == " " { rest = rest.dropFirst() }
                guard singer != 2, numbers[1] > 0 else { continue }
                let kind: Note.Kind
                switch first {
                case "*": kind = .golden
                case "F": kind = .freestyle
                case "R", "G": kind = .rap
                default: kind = .normal
                }
                current.append(Note(kind: kind, startBeat: numbers[0] + offset, length: numbers[1],
                                    pitch: numbers[2] + 60, text: String(rest)))

            case "-":
                endLine()
                if relative {
                    let parts = raw.dropFirst().split(separator: " ").compactMap { Int($0) }
                    if let shift = parts.count > 1 ? parts[1] : parts.first { offset += shift }
                }

            case "P":
                // Duet charts mark each singer's part. Only the first part is used for now.
                endLine()
                singer = Int(raw.dropFirst().trimmingCharacters(in: .whitespaces)) ?? 1
                if relative { offset = 0 }

            case "E":
                break parsing

            default:
                continue
            }
        }
        endLine()

        guard !lines.isEmpty else { throw ChartError.noNotes }
        let bpmText = (headers["BPM"] ?? "").replacingOccurrences(of: ",", with: ".")
        guard let fileBPM = Double(bpmText), fileBPM > 0 else { throw ChartError.badTempo }
        let gapText = (headers["GAP"] ?? "0").replacingOccurrences(of: ",", with: ".")
        let gap = (Double(gapText) ?? 0) / 1000

        lines.sort { $0.startBeat < $1.startBeat }
        return Chart(title: headers["TITLE"] ?? "Untitled",
                     artist: headers["ARTIST"] ?? "Unknown",
                     bpm: fileBPM * 4,
                     gap: gap,
                     lines: lines,
                     headers: headers)
    }

    /// Chart files come in UTF-8 or, for older ones, Windows Latin.
    public static func text(from data: Data) throws -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .windowsCP1252) { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        throw ChartError.unreadable
    }
}
