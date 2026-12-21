import Foundation

/// Time-stamped lyrics in the LRC format ("[01:23.45] words of the line"),
/// and a way to turn them into a chart when a song has no note chart.
public enum SyncedLyrics {
    public struct Entry: Equatable, Sendable {
        public var time: TimeInterval
        /// Empty for a pause between lines.
        public var text: String
    }

    public static func parse(_ lrc: String) -> [Entry] {
        var entries: [Entry] = []
        for rawLine in lrc.split(whereSeparator: \.isNewline) {
            var rest = rawLine[...]
            var times: [TimeInterval] = []
            // A line can start with several time stamps: "[00:12.00][01:15.50] chorus words"
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                guard let time = seconds(tag) else { break }
                times.append(time)
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for time in times { entries.append(Entry(time: time, text: text)) }
        }
        return entries.sorted { $0.time < $1.time }
    }

    /// "mm:ss", "mm:ss.xx" or "hh:mm:ss.xx". Nil for tags that aren't times, like "ar:Artist".
    private static func seconds(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let first = part.first, first.isNumber,
                  let value = Double(part.replacingOccurrences(of: ",", with: ".")) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    /// Chart beats are a tenth of a second.
    static let bpm = 600.0

    /// Builds a sing-along chart: each word gets a share of its line, and any
    /// singing while the words are up scores. There is no melody to judge against.
    public static func chart(title: String, artist: String, lrc: String) -> Chart? {
        let entries = parse(lrc)
        var lines: [Line] = []
        var lastEnd = 0
        for (i, entry) in entries.enumerated() where !entry.text.isEmpty {
            let words = entry.text.split(separator: " ").map(String.init)
            guard !words.isEmpty else { continue }
            let next = i + 1 < entries.count ? entries[i + 1].time : entry.time + 5
            // A line is sung for roughly as long as its words take, not right up to the next line.
            let natural = max(1.5, 0.4 * Double(words.count) + 0.8)
            let duration = max(0.4, min(next - entry.time - 0.15, natural))
            let start = max(lastEnd, Int((entry.time * 10).rounded()))
            let beats = max(1, Int((duration * 10).rounded()))

            // Fewer beats than words: the last note carries the leftover words.
            let count = min(words.count, beats)
            var groups = Array(words.prefix(count))
            if count < words.count { groups[count - 1] = words[(count - 1)...].joined(separator: " ") }

            // Longer words get more of the line.
            let total = groups.reduce(0) { $0 + $1.count + 1 }
            var notes: [Note] = []
            var seen = 0
            var from = 0
            for (g, group) in groups.enumerated() {
                seen += group.count + 1
                var to = Int((Double(seen) / Double(total) * Double(beats)).rounded())
                to = max(to, from + 1)
                to = min(to, beats - (count - 1 - g))
                notes.append(Note(kind: .rap, startBeat: start + from, length: to - from, pitch: 60,
                                  text: (g == 0 ? "" : " ") + group))
                from = to
            }
            lines.append(Line(notes: notes))
            lastEnd = start + beats
        }
        guard !lines.isEmpty else { return nil }
        return Chart(title: title, artist: artist, bpm: bpm, gap: 0, lines: lines, headers: ["MODE": "LYRICS"])
    }
}

extension Chart {
    /// True when there are words and timing but no melody: singing along scores, whatever the note.
    public var isSingAlong: Bool { headers["MODE"] == "LYRICS" }

    /// Lower-cased letters and digits only, with bracketed extras like "(Remastered 2011)" removed,
    /// for matching a chart to a song from a music service.
    public static func matchKey(_ text: String) -> String {
        var depth = 0
        var kept = ""
        for ch in text {
            if ch == "(" || ch == "[" { depth += 1 } else if ch == ")" || ch == "]" { depth = max(0, depth - 1) } else if depth == 0 { kept.append(ch) }
        }
        if let dash = kept.range(of: " - ") { kept = String(kept[..<dash.lowerBound]) }
        return kept.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public func matches(title: String, artist: String) -> Bool {
        Chart.matchKey(self.title) == Chart.matchKey(title) && Chart.matchKey(self.artist) == Chart.matchKey(artist)
    }
}
