import AVFoundation

/// Plays the singers' voices through the TV, mixed with the music.
/// Each phone sets its own loudness before sending, so this just plays what arrives.
/// Everything here runs on the main queue.
final class VoiceMixer {
    private final class Voice {
        let node = AVAudioPlayerNode()
        let format: AVAudioFormat
        /// Frames handed to the node that it hasn't played yet.
        var queued = 0
        init(format: AVAudioFormat) { self.format = format }
    }

    private let engine = AVAudioEngine()
    private var voices: [String: Voice] = [:]
    private var lastStartAttempt = 0.0

    private func ensureRunning() -> Bool {
        if engine.isRunning { return true }
        let now = hostNow()
        guard now - lastStartAttempt > 2 else { return false }
        lastStartAttempt = now
        let session = AVAudioSession.sharedInstance()
        // Mix with the music instead of taking the sound over.
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
        // The mixer has to exist before the engine will start.
        _ = engine.mainMixerNode
        for voice in voices.values { voice.queued = 0 }
        return (try? engine.start()) != nil
    }

    /// `pcm` is 16-bit mono sound at `rate` samples a second.
    func play(playerID: String, rate: Int, pcm: Data) {
        let frames = pcm.count / 2
        guard (8_000...48_000).contains(rate), frames > 0, frames <= 9_600 else { return }

        var voice = voices[playerID]
        if voice == nil || voice?.format.sampleRate != Double(rate) {
            if let old = voice {
                old.node.stop()
                engine.detach(old.node)
            }
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1) else { return }
            let made = Voice(format: format)
            engine.attach(made.node)
            engine.connect(made.node, to: engine.mainMixerNode, format: format)
            voices[playerID] = made
            voice = made
        }
        guard let voice, ensureRunning() else { return }
        if !voice.node.isPlaying { voice.node.play() }

        // Never let a voice fall far behind: late sound is worse than a tiny gap.
        guard voice.queued < rate / 5 else { return }
        if voice.queued == 0 {
            // A short run-up, so the next piece arrives before this one runs out.
            schedule(silence: rate / 25, on: voice)
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: voice.format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { return }
        pcm.withUnsafeBytes { raw in
            for i in 0..<frames {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                out[i] = Float(sample) / 32_768
            }
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        schedule(buffer, frames: frames, on: voice)
    }

    private func schedule(silence frames: Int, on voice: Voice) {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: voice.format, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { return }
        for i in 0..<frames { out[i] = 0 }
        buffer.frameLength = AVAudioFrameCount(frames)
        schedule(buffer, frames: frames, on: voice)
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, frames: Int, on voice: Voice) {
        voice.queued += frames
        voice.node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak voice] _ in
            DispatchQueue.main.async {
                guard let voice else { return }
                voice.queued = max(0, voice.queued - frames)
            }
        }
    }
}
