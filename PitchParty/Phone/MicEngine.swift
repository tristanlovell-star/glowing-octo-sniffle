import AVFoundation
import Foundation

/// Listens to the iPhone's microphone and reports the note being sung.
final class MicEngine {
    private let engine = AVAudioEngine()
    private var slicer = WindowSlicer()
    private var detector = PitchDetector(sampleRate: 48_000)
    private(set) var running = false

    /// Sounds quieter than this are ignored, so the TV's own music doesn't count as singing.
    /// Read from the audio thread; a slightly stale value is harmless.
    var silenceLevel: Float = 0.015

    /// (time on this phone's clock, note or nil, loudness). Called on the audio thread.
    var onReading: ((Double, Float?, Float) -> Void)?

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission { granted in
            DispatchQueue.main.async { done(granted) }
        }
    }

    private var observers: [NSObjectProtocol] = []

    init() {
        // A phone call, Siri or plugging in headphones stops the engine. Start it again afterwards.
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.restart()
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if raw == AVAudioSession.InterruptionType.ended.rawValue { self?.restart() }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func restart() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
        try? start()
    }

    func start() throws {
        guard !running else { return }
        let session = AVAudioSession.sharedInstance()
        // Measurement mode turns off the phone's automatic gain and voice processing,
        // which would otherwise bend the pitch readings.
        try session.setCategory(.record, mode: .measurement)
        try? session.setPreferredIOBufferDuration(0.01)
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "PitchParty", code: 1, userInfo: [NSLocalizedDescriptionKey: "The microphone isn't available."])
        }
        let sampleRate = format.sampleRate
        detector = PitchDetector(sampleRate: Float(sampleRate))
        slicer = WindowSlicer()

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
            guard let self, let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength)
            let start = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: when.hostTime)
                : hostNow() - Double(count) / sampleRate
            self.detector.silenceLevel = self.silenceLevel
            let samples = UnsafeBufferPointer(start: channels[0], count: count)
            self.slicer.append(samples, time: start, sampleRate: sampleRate) { window, centre in
                let result = self.detector.detect(window)
                self.onReading?(centre, result?.midi, result?.level ?? PitchDetector.level(of: window))
            }
        }
        engine.prepare()
        try engine.start()
        running = true
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        running = false
    }
}
