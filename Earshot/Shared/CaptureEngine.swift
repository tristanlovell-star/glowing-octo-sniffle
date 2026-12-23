import AVFoundation

/// Listens to the microphone continuously but only records while someone is speaking.
///
/// Audio is analysed in memory as it arrives. When the voice gate opens, the last second (so the first
/// word isn't clipped) and everything until speech stops is appended to a compressed file. A long
/// silence closes the file and hands it over as one engagement.
final class CaptureEngine {
    enum Mode: String { case off, listening, paused, interrupted }

    struct Status: Equatable {
        var mode: Mode = .off
        /// The voice gate is open right now.
        var hearing = false
        /// Current input level, dBFS.
        var level: Float = -80
        /// An engagement is being recorded.
        var segmentOpen = false
        var segmentSpeech: Double = 0
        var segmentStart: Date?
    }

    enum CaptureError: LocalizedError {
        case noInput
        var errorDescription: String? { "The microphone isn't available right now." }
    }

    /// Both are called on the main thread.
    var onStatus: ((Status) -> Void)?
    var onSegment: ((CapturedSegment, URL) -> Void)?
    /// A line for the diagnostics log: what the microphone has been hearing, and what was thrown away.
    var onNote: ((String) -> Void)?
    /// True when listening is meant to be on but no sound is arriving (something else has the
    /// microphone, or the audio system stopped); false once it is flowing again.
    var onTrouble: ((Bool) -> Void)?

    private(set) var mode: Mode = .off
    let directory: URL
    private let source: String

    private let engine = AVAudioEngine()
    private let workFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var observers: [NSObjectProtocol] = []
    private var tapInstalled = false

    // Everything below is touched from the audio thread, guarded by `lock`.
    private let lock = NSLock()
    private var gate = VoiceGate()
    private var logic = SegmentLogic()
    private var paused = false
    private var preroll: [(buffer: AVAudioPCMBuffer, at: Date)] = []
    private var prerollSeconds: Double = 0
    private var file: AVAudioFile?
    private var segment: CapturedSegment?
    private var fileSeconds: Double = 0
    private var binEnergy: Double = 0
    private var binFrames: Double = 0
    private var lastStatusAt = Date.distantPast
    private var lastHearing = false
    private var lastBufferAt = Date()
    private var watchdog: Timer?
    private var failedRevivals = 0
    private var inTrouble = false
    private var heardSeconds: Double = 0
    private var heardOpenSeconds: Double = 0
    private var heardLevelSum: Double = 0
    private var heardLoudest: Float = -120

    init(directory: URL, source: String) {
        self.directory = directory
        self.source = source
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func configure(gate: VoiceGate.Config, logic: SegmentLogic.Config) {
        lock.lock()
        self.gate.config = gate
        self.logic.config = logic
        lock.unlock()
    }

    // MARK: - Control (main thread)

    func start() throws {
        guard mode == .off || mode == .interrupted else { return }
        let session = AVAudioSession.sharedInstance()
        #if os(iOS)
        // Mixes with other apps so music and podcasts keep playing, and avoids the Bluetooth
        // hands-free profile so AirPods stay in high-quality mode (the phone's own mic is used).
        try session.setCategory(.playAndRecord, mode: .default,
                                options: [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker])
        // Larger buffers mean the processor wakes less often.
        try? session.setPreferredIOBufferDuration(0.1)
        #else
        try session.setCategory(.record, mode: .default, options: [])
        #endif
        try session.setActive(true)
        observe()
        try startEngine()
        lock.lock()
        paused = false
        gate.reset()
        lastBufferAt = Date()
        lock.unlock()
        failedRevivals = 0
        startWatchdog()
        setMode(.listening)
    }

    func stop() {
        guard mode != .off else { return }
        watchdog?.invalidate()
        watchdog = nil
        setTrouble(false)
        stopEngine()
        lock.lock()
        let summary = heardSummary()
        lock.unlock()
        note(summary)
        finishSegment(logic.close())
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        setMode(.off)
    }

    /// Keeps the microphone session alive (so listening can be resumed without opening the app)
    /// but records nothing and discards what it hears.
    func pause() {
        guard mode == .listening else { return }
        lock.lock()
        paused = true
        let event = logic.close()
        gate.reset()
        preroll = []
        prerollSeconds = 0
        lock.unlock()
        finishSegment(event)
        setMode(.paused)
    }

    func resume() {
        guard mode == .paused else { return }
        lock.lock()
        paused = false
        lock.unlock()
        setMode(.listening)
    }

    /// Ends the engagement being recorded now, without stopping listening.
    func flush() {
        lock.lock()
        let event = logic.close()
        lock.unlock()
        finishSegment(event)
    }

    // MARK: - Engine

    private func startEngine() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let converter = AVAudioConverter(from: format, to: workFormat) else { throw CaptureError.noInput }
        self.converter = converter
        if tapInstalled { input.removeTap(onBus: 0) }
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate * 0.1), format: format) { [weak self] buffer, _ in
            self?.process(buffer)
        }
        tapInstalled = true
        engine.prepare()
        try engine.start()
    }

    private func stopEngine() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                // A phone call, Siri or another recording app has taken the microphone.
                guard self.mode == .listening || self.mode == .paused else { return }
                self.stopEngine()
                self.lock.lock()
                let event = self.logic.close()
                self.lock.unlock()
                self.finishSegment(event)
                self.setMode(.interrupted)
                self.setTrouble(true)
            } else {
                self.recover()
            }
        })
        // The audio hardware changed (headphones plugged in, CarPlay): the engine stops and must be rebuilt.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.mode == .listening || self.mode == .paused else { return }
            self.revive(because: "the audio hardware changed")
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            self?.recover()
        })
        #endif
    }

    /// Tries to start listening again after an interruption. Safe to call any time.
    func recover() {
        guard mode == .interrupted else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
            lock.lock()
            lastBufferAt = Date()
            lock.unlock()
            setMode(.listening)
            setTrouble(false)
        } catch {
            // Still busy (e.g. the call hasn't ended). The watchdog keeps trying.
        }
    }

    /// Checks every few seconds that sound is actually arriving. The audio system can stop delivering
    /// it without saying so (a route change that fails to restart, for one), and an interruption
    /// doesn't always announce its end; either way this starts listening again.
    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            switch self.mode {
            case .interrupted:
                self.recover()
            case .listening, .paused:
                self.lock.lock()
                let quietFor = Date().timeIntervalSince(self.lastBufferAt)
                self.lock.unlock()
                if quietFor > 4 { self.revive(because: "no sound arrived for \(Int(quietFor)) s") }
                else if self.inTrouble { self.setTrouble(false) }
            case .off:
                break
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    /// Rebuilds the audio engine. If that fails the watchdog tries again in a few seconds.
    private func revive(because reason: String) {
        stopEngine()
        lock.lock()
        lastBufferAt = Date()
        lock.unlock()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
            note("Microphone restarted (\(reason))" + (failedRevivals > 0 ? " after \(failedRevivals) failed tries" : ""))
            failedRevivals = 0
        } catch {
            failedRevivals += 1
            if failedRevivals == 1 || failedRevivals % 60 == 0 {
                note("Microphone stopped (\(reason)) and couldn't be restarted: \(error.localizedDescription). Still trying.")
            }
            setTrouble(true)
        }
    }

    private func setTrouble(_ new: Bool) {
        guard new != inTrouble else { return }
        inTrouble = new
        onTrouble?(new)
    }

    private func setMode(_ new: Mode) {
        mode = new
        lock.lock()
        lastStatusAt = .distantPast
        lock.unlock()
        publish(level: -80, hearing: false)
    }

    // MARK: - Audio thread

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard let converter, let converted = convert(buffer, with: converter) else { return }
        let frames = Int(converted.frameLength)
        guard frames > 0, let samples = converted.floatChannelData?[0] else { return }
        var energy: Double = 0
        for index in 0..<frames {
            let sample = Double(samples[index])
            energy += sample * sample
        }
        let level = Float(10 * log10(energy / Double(frames) + 1e-10))
        let duration = Double(frames) / workFormat.sampleRate
        let now = Date()

        lock.lock()
        lastBufferAt = now
        if paused {
            lock.unlock()
            publish(level: level, hearing: false)
            return
        }
        let speaking = gate.feed(level: level, duration: duration)
        let event = logic.feed(speaking: speaking, duration: duration)
        heardSeconds += duration
        if speaking { heardOpenSeconds += duration }
        heardLevelSum += Double(level) * duration
        heardLoudest = max(heardLoudest, level)
        let summary = heardSeconds >= 300 ? heardSummary() : nil
        if event == .open { openSegment(at: preroll.first?.at ?? now) }

        if speaking, file != nil {
            if !preroll.isEmpty {
                segment?.spans.append(.init(offset: fileSeconds, at: preroll[0].at))
                for item in preroll { write(item.buffer) }
                preroll = []
                prerollSeconds = 0
            }
            write(converted, energy: energy)
            segment?.end = now
            // (The count restarts when a long conversation is split, hence max.)
            let spoken = max(segment?.speechSeconds ?? 0, logic.speech)
            segment?.speechSeconds = spoken
        } else {
            preroll.append((converted, now))
            prerollSeconds += duration
            while prerollSeconds > 1.0, let first = preroll.first {
                prerollSeconds -= Double(first.buffer.frameLength) / workFormat.sampleRate
                preroll.removeFirst()
            }
        }
        lock.unlock()

        if case .close = event { finishSegment(event) }
        note(summary)
        publish(level: level, hearing: speaking)
    }

    /// Call with `lock` held. Sums up what has been heard since the last summary, then starts again.
    private func heardSummary() -> String? {
        guard heardSeconds >= 5 else { return nil }
        let text = "Heard over \(Int(heardSeconds)) s: counted as speech \(Int(heardOpenSeconds)) s, "
            + "typical level \(Int(heardLevelSum / heardSeconds)) dB, loudest \(Int(heardLoudest)) dB, "
            + "background \(Int(gate.floor)) dB"
        heardSeconds = 0
        heardOpenSeconds = 0
        heardLevelSum = 0
        heardLoudest = -120
        return text
    }

    private func note(_ text: String?) {
        guard let text else { return }
        DispatchQueue.main.async { self.onNote?(text) }
    }

    private func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = workFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: workFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil ? output : nil
    }

    /// Call with `lock` held.
    private func openSegment(at start: Date) {
        let id = UUID()
        let name = "\(id.uuidString).caf"
        // CAF rather than M4A: a CAF file is still readable if the app is killed mid-recording.
        let url = directory.appendingPathComponent(name)
        let compressed: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: workFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24_000,
        ]
        // If this device's encoder won't take those settings, record uncompressed rather than not at all
        // (about 2 MB a minute; the file is deleted after transcription anyway).
        let uncompressed: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: workFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
        file = nil
        for settings in [compressed, uncompressed] where file == nil {
            file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        }
        segment = CapturedSegment(id: id, start: start, end: start, fileName: name, source: source)
        fileSeconds = 0
        binEnergy = 0
        binFrames = 0
        saveSidecar()
    }

    /// Call with `lock` held.
    private func write(_ buffer: AVAudioPCMBuffer, energy: Double? = nil) {
        guard let file else { return }
        try? file.write(from: buffer)
        let frames = Double(buffer.frameLength)
        fileSeconds += frames / workFormat.sampleRate
        var sum = energy ?? 0
        if energy == nil, let samples = buffer.floatChannelData?[0] {
            for index in 0..<Int(buffer.frameLength) { sum += Double(samples[index]) * Double(samples[index]) }
        }
        binEnergy += sum
        binFrames += frames
        let step = segment?.levelStep ?? 0.5
        if binFrames >= step * workFormat.sampleRate {
            let level = 10 * log10(binEnergy / binFrames + 1e-10)
            segment?.levels.append(Int8(max(-120, min(0, level))))
            binEnergy = 0
            binFrames = 0
        }
    }

    /// Call with `lock` held. Written when a recording starts, so a crash mid-engagement is recoverable.
    private func saveSidecar() {
        guard let segment, let data = try? JSONEncoder().encode(segment) else { return }
        try? data.write(to: Self.sidecar(for: directory.appendingPathComponent(segment.fileName)), options: .atomic)
    }

    static func sidecar(for audio: URL) -> URL { audio.deletingPathExtension().appendingPathExtension("json") }

    private func finishSegment(_ event: SegmentLogic.Event) {
        guard case .close(let keep) = event else { return }
        lock.lock()
        let finished = segment
        file?.close()
        file = nil
        segment = nil
        lock.unlock()
        guard let finished else { return }
        let url = directory.appendingPathComponent(finished.fileName)
        if keep {
            if let data = try? JSONEncoder().encode(finished) { try? data.write(to: Self.sidecar(for: url), options: .atomic) }
            DispatchQueue.main.async { self.onSegment?(finished, url) }
        } else {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: Self.sidecar(for: url))
            note("Dropped a burst of sound too short to be a conversation (\(Int(finished.speechSeconds)) s)")
        }
    }

    private func publish(level: Float, hearing: Bool) {
        lock.lock()
        let now = Date()
        // A couple of updates a second is plenty for the screen; changes in "hearing" go out at once.
        guard now.timeIntervalSince(lastStatusAt) >= 0.5 || hearing != lastHearing else {
            lock.unlock()
            return
        }
        lastStatusAt = now
        lastHearing = hearing
        let status = Status(mode: mode, hearing: hearing, level: level, segmentOpen: segment != nil,
                            segmentSpeech: logic.speech, segmentStart: segment?.start)
        lock.unlock()
        DispatchQueue.main.async { self.onStatus?(status) }
    }

    // MARK: - Recovery

    /// Recordings left behind by a crash or by the app being closed mid-engagement.
    /// Returns them so they can be processed like any other.
    func orphans(excluding known: Set<String>) -> [(CapturedSegment, URL)] {
        lock.lock()
        let current = segment?.fileName
        lock.unlock()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "caf" && $0.lastPathComponent != current && !known.contains($0.lastPathComponent) }
            .compactMap { url in
                guard let data = try? Data(contentsOf: Self.sidecar(for: url)),
                      var saved = try? JSONDecoder().decode(CapturedSegment.self, from: data),
                      let audio = try? AVAudioFile(forReading: url) else {
                    try? FileManager.default.removeItem(at: url)
                    try? FileManager.default.removeItem(at: Self.sidecar(for: url))
                    return nil
                }
                let seconds = Double(audio.length) / audio.fileFormat.sampleRate
                if saved.spans.isEmpty { saved.spans = [.init(offset: 0, at: saved.start)] }
                if saved.speechSeconds == 0 { saved.speechSeconds = seconds }
                if saved.end <= saved.start { saved.end = saved.start.addingTimeInterval(seconds) }
                return (saved, url)
            }
    }
}
