import AVFoundation
import CoreMedia
import Speech

/// Turns a recorded engagement into text, entirely on the phone. No audio leaves the device.
///
/// Apple's newer speech model (SpeechAnalyzer) is tried first. If it fails or stalls, the older
/// on-device recogniser is used instead. Every step has a time limit, so a stuck model can never
/// hold up the rest of the day's notes.
extension Transcriber {
    enum TranscriberError: LocalizedError {
        case unsupported
        case notAllowed
        case unavailable
        case both(String, String)

        var errorDescription: String? {
            switch self {
            case .unsupported:
                return "On-device transcription isn't available for this language on this iPhone. Choose another language in Settings."
            case .notAllowed:
                return "Speech recognition isn't allowed for Earshot. Turn it on in Settings › Privacy & Security › Speech Recognition."
            case .unavailable:
                return "The on-device recogniser isn't available right now."
            case .both(let first, let second):
                return "\(first) The older recogniser also failed: \(second)"
            }
        }
    }

    /// `seconds` is roughly how long the recording is; `progress` gets short status text to show.
    static func transcribe(url: URL, language: String, vocabulary: [String],
                           progress: @escaping (String) -> Void) async throws -> [Piece] {
        let started = Date()
        do {
            let pieces = try await modern(url: url, language: language, vocabulary: vocabulary, progress: progress)
            Log.add("Transcribed with the speech model in \(Int(Date().timeIntervalSince(started))) s: \(pieces.count) passages")
            return pieces
        } catch {
            Log.add("Speech model failed after \(Int(Date().timeIntervalSince(started))) s: \(error.localizedDescription)")
            progress("trying the older recogniser")
            let retry = Date()
            do {
                let pieces = try await legacy(url: url, language: language, vocabulary: vocabulary)
                Log.add("Transcribed with the older recogniser in \(Int(Date().timeIntervalSince(retry))) s: \(pieces.count) passages")
                return pieces
            } catch let second {
                Log.add("Older recogniser failed after \(Int(Date().timeIntervalSince(retry))) s: \(second.localizedDescription)")
                throw TranscriberError.both(error.localizedDescription, second.localizedDescription)
            }
        }
    }

    /// Downloads the speech model if it isn't on the phone yet. Worth doing while the app is open,
    /// so the first conversation of the day doesn't wait on a download.
    static func prepare(language: String) async {
        do {
            let transcriber = SpeechTranscriber(locale: try await locale(for: language), transcriptionOptions: [],
                                                reportingOptions: [], attributeOptions: [.audioTimeRange])
            try await install(for: transcriber)
        } catch {
            Log.add("Couldn't get the speech model ready: \(error.localizedDescription)")
        }
    }

    // MARK: - Apple's newer speech model

    private static func locale(for language: String) async throws -> Locale {
        let wanted = language.isEmpty ? Locale.current : Locale(identifier: language)
        if let match = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) { return match }
        if let english = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) { return english }
        throw TranscriberError.unsupported
    }

    private static func install(for transcriber: SpeechTranscriber) async throws {
        try await withDeadline(15 * 60, doing: "downloading the speech model") {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
            Log.add("Speech model isn't on this iPhone yet: downloading")
            try await request.downloadAndInstall()
            Log.add("Speech model downloaded")
        }
    }

    private static func modern(url: URL, language: String, vocabulary: [String],
                               progress: @escaping (String) -> Void) async throws -> [Piece] {
        let locale = try await locale(for: language)
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        progress("getting the speech model ready")
        try await install(for: transcriber)

        let file = try AVAudioFile(forReading: url)
        let total = Double(file.length) / max(file.fileFormat.sampleRate, 1)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        Log.add("Speech model ready (\(locale.identifier)); analysing \(Int(total)) s of audio")

        // Normally this takes a fraction of the recording's length.
        return try await withDeadline(120 + total * 1.5, doing: "transcribing", onTimeout: {
            await analyzer.cancelAndFinishNow()
        }) {
            if !vocabulary.isEmpty {
                // Names and jargon from the context book, so they're more likely to be spelled right.
                let context = AnalysisContext()
                context.contextualStrings[.general] = vocabulary
                try? await analyzer.setContext(context)
            }
            let collector = Task { try await collect(from: transcriber, total: total, progress: progress) }
            do {
                if let last = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } catch {
                // Without this the results would never end, and the wait for them would never return.
                collector.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
            return try await collector.value
        }
    }

    private static func collect(from transcriber: SpeechTranscriber, total: Double,
                                progress: @escaping (String) -> Void) async throws -> [Piece] {
        var pieces: [Piece] = []
        for try await result in transcriber.results {
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let end = result.range.end.seconds
            pieces.append(Piece(start: result.range.start.seconds, end: end, text: text))
            if total > 0 { progress("\(min(99, Int(end / total * 100)))%") }
        }
        return pieces
    }

    // MARK: - The older on-device recogniser

    private static func legacy(url: URL, language: String, vocabulary: [String]) async throws -> [Piece] {
        guard await speechAllowed() else { throw TranscriberError.notAllowed }
        let wanted = language.isEmpty ? Locale.current : Locale(identifier: language)
        guard let recognizer = SFSpeechRecognizer(locale: wanted) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw TranscriberError.unavailable }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true  // never send audio to Apple's servers
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.contextualStrings = vocabulary

        let file = try AVAudioFile(forReading: url)
        let total = Double(file.length) / max(file.fileFormat.sampleRate, 1)
        let run = LegacyRun()
        let pieces = try await withDeadline(120 + total * 1.5, doing: "transcribing with the older recogniser", onTimeout: {
            run.task?.cancel()
        }) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[Piece], Error>) in
                run.continuation = continuation
                run.task = recognizer.recognitionTask(with: request, delegate: run)
            }
        }
        withExtendedLifetime(recognizer) {}
        return pieces
    }

    /// Asks for speech recognition permission if it hasn't been asked yet.
    static func speechAllowed() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        }
        return SFSpeechRecognizer.authorizationStatus() == .authorized
    }
}

/// Gathers what the older recogniser reports. A long recording arrives as several results, one per
/// stretch of speech, followed by a final "finished".
private final class LegacyRun: NSObject, SFSpeechRecognitionTaskDelegate {
    var continuation: CheckedContinuation<[Transcriber.Piece], Error>?
    var task: SFSpeechRecognitionTask?
    private var words: [Transcriber.Word] = []

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishRecognition result: SFSpeechRecognitionResult) {
        words += result.bestTranscription.segments.map {
            Transcriber.Word(start: $0.timestamp, duration: $0.duration, text: $0.substring)
        }
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool) {
        let pieces = Transcriber.passages(from: words)
        // "No speech detected" is reported as a failure, but it just means an empty transcript.
        let noSpeech = (task.error as NSError?)?.code == 1110
        if successfully || !pieces.isEmpty || noSpeech {
            continuation?.resume(returning: pieces)
        } else {
            continuation?.resume(throwing: task.error ?? Transcriber.TranscriberError.unavailable)
        }
        continuation = nil
    }
}
