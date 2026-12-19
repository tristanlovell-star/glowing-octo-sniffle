import Foundation

/// Plays a chart's melody as a simple backing track, so the built-in songs
/// (and any chart, when Apple Music isn't available) need no audio file.
public enum GuideSynth {
    /// Renders the whole song as mono samples in -1...1.
    public static func render(chart: Chart, sampleRate: Double = 44_100, tail: TimeInterval = 2) -> [Float] {
        let length = Int((chart.lastNoteTime + tail) * sampleRate)
        guard length > 0 else { return [] }
        var out = [Float](repeating: 0, count: length)
        let sr = Float(sampleRate)

        // Melody: a soft electric-piano-like tone.
        for note in chart.allNotes where note.kind != .freestyle && note.kind != .rap {
            let start = Int(chart.time(ofBeat: Double(note.startBeat)) * sampleRate)
            let held = Double(note.length) * chart.secondsPerBeat
            let count = Int((held + 0.25) * sampleRate)
            let f = PitchMath.frequency(fromMidi: Float(note.pitch))
            let w = 2 * Float.pi * f / sr
            let heldSamples = Float(held * sampleRate)
            for i in 0..<count where start + i >= 0 && start + i < length {
                let t = Float(i)
                let attack = min(1, t / (0.008 * sr))
                let decay = expf(-t / (0.9 * sr))
                let release = t > heldSamples ? expf(-(t - heldSamples) / (0.06 * sr)) : 1
                let tone = sinf(w * t) + 0.35 * sinf(2 * w * t) * expf(-t / (0.3 * sr)) + 0.12 * sinf(3 * w * t) * expf(-t / (0.15 * sr))
                out[start + i] += 0.22 * tone * attack * decay * release
            }
        }

        // A soft tick on every quarter note (four chart beats), from a bar before the singing starts.
        let quarter = 4 * chart.secondsPerBeat
        var tick = chart.gap
        while tick - quarter >= 0 && tick > chart.firstNoteTime - 4 * quarter - 0.001 { tick -= quarter }
        var index = 0
        while tick < chart.lastNoteTime {
            let start = Int(tick * sampleRate)
            let count = Int(0.05 * sampleRate)
            let f: Float = index % 4 == 0 ? 1500 : 1000
            for i in 0..<count where start + i >= 0 && start + i < length {
                let t = Float(i)
                out[start + i] += 0.10 * sinf(2 * Float.pi * f * t / sr) * expf(-t / (0.008 * sr))
            }
            tick += quarter
            index += 1
        }

        for i in 0..<length { out[i] = max(-1, min(1, out[i])) }
        return out
    }
}
