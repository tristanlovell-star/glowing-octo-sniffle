import AVFoundation
import CoreMedia
import Speech

/// Turns a recorded engagement into text, entirely on the phone (Apple's on-device speech model).
/// No audio leaves the device.
extension Transcriber {
    enum TranscriberError: LocalizedError {
        case unsupported
        var errorDescription: String? {
            "On-device transcription isn't available for this language on this iPhone. Choose another language in Settings."
        }
    }

    static func transcribe(url: URL, language: String, vocabulary: [String]) async throws -> [Piece] {
        let wanted = language.isEmpty ? Locale.current : Locale(identifier: language)
        var chosen = await SpeechTranscriber.supportedLocale(equivalentTo: wanted)
        if chosen == nil { chosen = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale = chosen else { throw TranscriberError.unsupported }

        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        // Downloads the language model the first time (a one-off, managed by iOS).
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            // Names and jargon from the context book, so they're more likely to be spelled right.
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try? await analyzer.setContext(context)
        }

        let file = try AVAudioFile(forReading: url)
        async let pieces = collect(from: transcriber)
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await pieces
    }

    private static func collect(from transcriber: SpeechTranscriber) async throws -> [Piece] {
        var pieces: [Piece] = []
        for try await result in transcriber.results {
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            pieces.append(Piece(start: result.range.start.seconds, end: result.range.end.seconds, text: text))
        }
        return pieces
    }
}
