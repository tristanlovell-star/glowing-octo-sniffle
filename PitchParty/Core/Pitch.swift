import Foundation

public enum PitchMath {
    /// MIDI note number (fractional) for a frequency in Hz. A4 = 440 Hz = 69.
    public static func midi(fromFrequency f: Float) -> Float {
        69 + 12 * log2f(f / 440)
    }

    public static func frequency(fromMidi m: Float) -> Float {
        440 * powf(2, (m - 69) / 12)
    }

    /// Moves `sung` by whole octaves so it lands within half an octave of
    /// `target`. Lets anyone sing in the octave that suits their voice.
    public static func fold(_ sung: Float, toward target: Float) -> Float {
        var d = (sung - target).truncatingRemainder(dividingBy: 12)
        if d > 6 { d -= 12 }
        if d < -6 { d += 12 }
        return target + d
    }

    private static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    public static func noteName(_ midi: Float) -> String {
        let n = Int(midi.rounded())
        return "\(names[((n % 12) + 12) % 12])\(n / 12 - 1)"
    }
}

/// Finds the pitch of a singing voice in a short window of audio, using the
/// YIN method (de Cheveigné & Kawahara, 2002).
public struct PitchDetector: Sendable {
    public let sampleRate: Float
    public var minFrequency: Float = 75
    public var maxFrequency: Float = 1100
    /// How clean a tone must be to count (lower is stricter).
    public var threshold: Float = 0.15
    /// Quieter than this (RMS, full scale = 1) is treated as silence.
    public var silenceLevel: Float = 0.01

    public init(sampleRate: Float) { self.sampleRate = sampleRate }

    public struct Result: Equatable, Sendable {
        public var frequency: Float
        public var midi: Float
        /// Loudness of the window (RMS).
        public var level: Float
    }

    public static func level(of samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    public func detect(_ samples: [Float]) -> Result? {
        samples.withUnsafeBufferPointer { detect($0) }
    }

    /// Returns nil for silence, noise and unpitched sounds.
    public func detect(_ x: UnsafeBufferPointer<Float>) -> Result? {
        let n = x.count
        let tauMax = min(Int(sampleRate / minFrequency), n / 2)
        let tauMin = max(2, Int(sampleRate / maxFrequency))
        guard tauMax > tauMin + 2 else { return nil }
        let level = Self.level(of: x)
        guard level >= silenceLevel else { return nil }

        let window = n - tauMax
        // Cumulative-mean-normalised difference function.
        var d = [Float](repeating: 1, count: tauMax + 1)
        var running: Float = 0
        d.withUnsafeMutableBufferPointer { d in
            for tau in 1...tauMax {
                var sum: Float = 0
                var i = 0
                while i < window {
                    let diff = x[i] - x[i + tau]
                    sum += diff * diff
                    i += 1
                }
                running += sum
                d[tau] = running > 0 ? sum * Float(tau) / running : 1
            }
        }

        // First dip under the threshold, followed down to its lowest point.
        var best = -1
        var tau = tauMin
        while tau < tauMax {
            if d[tau] < threshold {
                while tau + 1 < tauMax && d[tau + 1] < d[tau] { tau += 1 }
                best = tau
                break
            }
            tau += 1
        }
        guard best > 0 else { return nil }

        // Parabolic interpolation between neighbouring lags for a finer estimate.
        var refined = Float(best)
        if best > 1 && best < tauMax {
            let a = d[best - 1], b = d[best], c = d[best + 1]
            let denom = a - 2 * b + c
            if abs(denom) > 1e-9 { refined += 0.5 * (a - c) / denom }
        }
        let f = sampleRate / refined
        guard f >= minFrequency && f <= maxFrequency else { return nil }
        return Result(frequency: f, midi: PitchMath.midi(fromFrequency: f), level: level)
    }
}

/// Collects audio as it arrives in arbitrary-sized chunks and hands back
/// overlapping analysis windows, each with the time of its centre.
public struct WindowSlicer: Sendable {
    public let windowSize: Int
    public let hop: Int
    private var buffer: [Float] = []
    /// Time of `buffer[0]`.
    private var bufferTime: Double = 0

    public init(windowSize: Int = 2048, hop: Int = 1024) {
        self.windowSize = windowSize
        self.hop = hop
    }

    /// `time` is when the first sample of `samples` was captured.
    public mutating func append(_ samples: UnsafeBufferPointer<Float>, time: Double, sampleRate: Double,
                                each: (UnsafeBufferPointer<Float>, Double) -> Void) {
        if buffer.isEmpty {
            bufferTime = time
        } else {
            // Trust the newest timestamp: work back from it to the start of what is held.
            bufferTime = time - Double(buffer.count) / sampleRate
        }
        buffer.append(contentsOf: samples)
        var start = 0
        buffer.withUnsafeBufferPointer { all in
            while start + windowSize <= all.count {
                let centre = bufferTime + (Double(start) + Double(windowSize) / 2) / sampleRate
                each(UnsafeBufferPointer(rebasing: all[start..<start + windowSize]), centre)
                start += hop
            }
        }
        if start > 0 {
            buffer.removeFirst(start)
            bufferTime += Double(start) / sampleRate
        }
    }

    public mutating func reset() { buffer.removeAll(keepingCapacity: true) }
}
