import Foundation

/// Speech-to-text for recorded engagements. This file holds the parts that don't need Apple's speech
/// framework (so they can be unit-tested anywhere); Transcriber.swift does the recognition.
enum Transcriber {
    struct Piece: Equatable {
        var start: Double
        var end: Double
        var text: String
    }

    /// One recognised word and when it was said (seconds into the recording).
    struct Word: Equatable {
        var start: Double
        var duration: Double
        var text: String
    }

    /// Joins single words into passages: a new one starts after a pause, at the end of a sentence,
    /// or when one has run on for half a minute.
    static func passages(from words: [Word]) -> [Piece] {
        var pieces: [Piece] = []
        for word in words.sorted(by: { $0.start < $1.start }) {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let end = word.start + word.duration
            if let last = pieces.last, word.start - last.end < 0.9, end - last.start < 30,
               !(last.text.last.map { ".?!".contains($0) } ?? false) {
                pieces[pieces.count - 1].text += " " + text
                pieces[pieces.count - 1].end = max(last.end, end)
            } else {
                pieces.append(Piece(start: word.start, end: end, text: text))
            }
        }
        return pieces
    }

    /// Adds the time of day to each piece, and a guess at whose voice it is.
    ///
    /// The owner's voice is usually the loudest thing the device hears, because the device is on them.
    /// So pieces close to the loudest level are tagged "near" and clearly quieter ones "far".
    /// It's only a hint; the AI is told to trust what's said over this.
    static func lines(from pieces: [Piece], segment: CapturedSegment?, fallbackStart: Date) -> [TranscriptLine] {
        let levels = pieces.map { segment?.level(from: $0.start, to: $0.end) }
        let known = levels.compactMap { $0 }.sorted()
        var loud: Float?
        if known.count >= 6 {
            let top = known[Int(Double(known.count - 1) * 0.9)]
            let bottom = known[Int(Double(known.count - 1) * 0.1)]
            if top - bottom >= 7 { loud = top }
        }
        return zip(pieces, levels).map { piece, level in
            var voice = ""
            if let loud, let level {
                if level >= loud - 4 { voice = "near" } else if level <= loud - 9 { voice = "far" }
            }
            let at = segment?.date(atOffset: piece.start) ?? fallbackStart.addingTimeInterval(piece.start)
            return TranscriptLine(at: at, text: piece.text, voice: voice)
        }
    }
}
