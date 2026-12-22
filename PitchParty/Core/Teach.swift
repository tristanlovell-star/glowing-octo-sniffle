import Foundation

/// Turns one singer's go at a sing-along song into a note chart, so the
/// song has bars to aim for next time.
public enum TuneTeacher {
    /// Taught charts count time in twentieths of a second.
    static let bpm = 1200.0

    /// `samples` are the notes the singer was heard singing, on the chart's timeline.
    /// Nil when there wasn't enough singing to make a tune from.
    public static func chart(from lyrics: Chart, samples: [(time: TimeInterval, midi: Float)], teacher: String) -> Chart? {
        let sorted = samples.sorted { $0.time < $1.time }
        let perBeat = 60 / bpm
        var lines: [Line] = []
        var taught = 0
        var lastEnd = 0
        var next = 0

        for line in lyrics.lines {
            // Singers who know the song often come in a touch early.
            let from = lyrics.time(ofBeat: Double(line.startBeat)) - 0.25
            let to = lyrics.time(ofBeat: Double(line.endBeat)) - 0.25
            while next < sorted.count && sorted[next].time < from { next += 1 }
            var end = next
            while end < sorted.count && sorted[end].time < to { end += 1 }
            let runs = Self.runs(in: sorted[next..<end])
            next = end

            var notes: [Note] = []
            for run in runs {
                let start = max(lastEnd, Int((run.start / perBeat).rounded()))
                let stop = Int((run.end / perBeat).rounded())
                guard stop - start >= 2 else { continue }
                if var last = notes.last, last.pitch == run.pitch, start - last.endBeat <= 2 {
                    // The same note after a tiny break is one note.
                    last.length = stop - last.startBeat
                    notes[notes.count - 1] = last
                } else {
                    notes.append(Note(startBeat: start, length: stop - start, pitch: run.pitch, text: ""))
                }
                lastEnd = stop
            }
            if notes.isEmpty {
                // Not sung this time: keep the words on screen, without marking them.
                let start = max(lastEnd, Int((lyrics.time(ofBeat: Double(line.startBeat)) / perBeat).rounded()))
                let stop = max(start + 2, Int((lyrics.time(ofBeat: Double(line.endBeat)) / perBeat).rounded()))
                notes = [Note(kind: .freestyle, startBeat: start, length: stop - start, pitch: 60, text: line.text)]
                lastEnd = stop
            } else {
                notes[0].text = line.text
                taught += 1
            }
            lines.append(Line(notes: notes))
        }

        guard taught >= 2, taught * 2 >= lyrics.lines.count else { return nil }
        var headers = ["TAUGHT": teacher, "CREATOR": "Sung by \(teacher)"]
        if let timing = lyrics.headers["TIMING"] { headers["TIMING"] = timing }
        return Chart(title: lyrics.title, artist: lyrics.artist, bpm: bpm, gap: 0, lines: lines, headers: headers)
    }

    private struct Run {
        var start: TimeInterval
        var end: TimeInterval
        var pitch: Int
    }

    /// Stretches of steady singing: a new one starts at a breath or a change of note.
    private static func runs(in samples: ArraySlice<(time: TimeInterval, midi: Float)>) -> [Run] {
        var runs: [Run] = []
        var values: [Float] = []
        var start = 0.0, last = 0.0
        var centre: Float?

        func median(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }

        func close() {
            if values.count >= 3, last - start >= 0.1 {
                let pitch = median(values)
                centre = pitch
                runs.append(Run(start: start, end: last + 0.03, pitch: Int(pitch.rounded())))
            }
            values = []
        }

        for sample in samples {
            // Keep the tune in one register: a jump of an octave is usually a mishearing.
            let midi = centre.map { PitchMath.fold(sample.midi, toward: $0) } ?? sample.midi
            if !values.isEmpty, sample.time - last > 0.2 || abs(midi - median(values)) > 0.7 { close() }
            if values.isEmpty { start = sample.time }
            values.append(midi)
            last = sample.time
        }
        close()
        return runs
    }
}

extension Chart {
    /// The name of whoever sang this chart in, for charts made by `TuneTeacher`.
    public var taughtBy: String? { headers["TAUGHT"] }

    /// The chart as an UltraStar text file.
    public var ultraStarText: String {
        var out = ["#TITLE:\(title)", "#ARTIST:\(artist)", "#BPM:\(bpm / 4)", "#GAP:\(Int((gap * 1000).rounded()))"]
        for key in headers.keys.sorted() where !["TITLE", "ARTIST", "BPM", "GAP", "RELATIVE"].contains(key) {
            out.append("#\(key):\(headers[key] ?? "")")
        }
        for (i, line) in lines.enumerated() {
            if i > 0 { out.append("- \(line.startBeat)") }
            for note in line.notes {
                let mark: String
                switch note.kind {
                case .normal: mark = ":"
                case .golden: mark = "*"
                case .freestyle: mark = "F"
                case .rap: mark = "R"
                }
                out.append("\(mark) \(note.startBeat) \(note.length) \(note.pitch - 60) \(note.text)")
            }
        }
        out.append("E")
        return out.joined(separator: "\n") + "\n"
    }
}
