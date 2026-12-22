import Foundation

/// Lines a note chart up with a particular recording, using time-stamped
/// lyrics made for that recording. A chart is timed against whatever copy of
/// the song its author had, which often starts earlier or later.
public enum ChartAligner {
    /// Letters and digits only, lower-cased, so punctuation and spacing don't matter.
    static func plain(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// True when two lines start with the same words. One may be longer:
    /// charts and lyrics often break lines in different places.
    static func sameStart(_ a: String, _ b: String) -> Bool {
        let n = min(a.count, b.count, 14)
        return n >= 5 && a.prefix(n) == b.prefix(n)
    }

    /// How many seconds later than the chart says the recording sings each line.
    /// Nil when the lyrics don't clearly agree on one answer.
    public static func offset(of chart: Chart, against lyrics: [SyncedLyrics.Entry], limit: Double = 30) -> Double? {
        let lines = chart.lines.map { (time: chart.time(ofBeat: Double($0.startBeat)), text: plain($0.text)) }
        let entries = lyrics.map { (time: $0.time, text: plain($0.text)) }.filter { !$0.text.isEmpty }
        guard lines.count >= 4, entries.count >= 4 else { return nil }

        // Every pairing of a chart line with a lyric line that starts the same way is a vote
        // for one shift. Repeated lines vote for wrong shifts too, but only the right one
        // gets a vote from nearly every line.
        var votes: [Double] = []
        for line in lines {
            for entry in entries where abs(entry.time - line.time) <= limit && sameStart(line.text, entry.text) {
                votes.append(entry.time - line.time)
            }
        }
        votes.sort()
        guard !votes.isEmpty else { return nil }

        let width = 0.8
        func bestWindow(excludingNear centre: Double?) -> (count: Int, start: Int) {
            var best = (count: 0, start: 0)
            var end = 0
            for start in votes.indices {
                while end < votes.count && votes[end] - votes[start] <= width { end += 1 }
                if let centre, abs(votes[start] - centre) < 2 { continue }
                if end - start > best.count { best = (end - start, start) }
            }
            return best
        }

        let best = bestWindow(excludingNear: nil)
        let answer = votes[best.start + best.count / 2]
        let rival = bestWindow(excludingNear: answer)
        guard best.count >= max(4, lines.count / 4), Double(rival.count) <= Double(best.count) * 0.7 else { return nil }
        return answer
    }
}
