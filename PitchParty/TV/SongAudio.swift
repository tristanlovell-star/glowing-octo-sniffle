import AVFoundation
import Foundation
import MusicKit

enum SongAudioError: LocalizedError {
    case notAuthorised
    case noSubscription
    case notFound(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorised:
            return "Pitch Party isn't allowed to use Apple Music. Turn it on in Settings → Apps → Pitch Party."
        case .noSubscription:
            return "This Apple TV isn't signed in to an Apple Music subscription."
        case let .notFound(name):
            return "Couldn't find “\(name)” on Apple Music."
        case let .failed(why):
            return why
        }
    }
}

/// Something that plays a song and can say where in it we are.
protocol SongAudio: AnyObject {
    /// What is playing, once known (e.g. the Apple Music track that matched).
    var nowPlaying: String? { get }
    func start() async throws
    /// Position in the song (seconds) and the moment on this device's clock that it was true.
    /// Nil while not playing.
    func reading() -> (position: TimeInterval, host: Double)?
    func pause()
    func resume()
    func stop()
    /// How long the recording runs, when that's known.
    var length: TimeInterval? { get }
}

extension SongAudio {
    var length: TimeInterval? { nil }
}

/// Which Apple Music recording goes with a chart, once someone has picked it.
enum TrackChoice {
    private static func key(_ chart: Chart) -> String { "PitchParty.track.\(chart.key)" }

    static func id(for chart: Chart) -> String? { UserDefaults.standard.string(forKey: key(chart)) }

    static func remember(_ song: Song, for chart: Chart) {
        UserDefaults.standard.set(song.id.rawValue, forKey: key(chart))
    }
}

/// How often each song has been sung on this Apple TV.
enum PlayCount {
    private static let key = "PitchParty.plays"

    static func all() -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
    }

    static func add(_ chart: Chart) {
        var counts = all()
        counts[chart.key, default: 0] += 1
        UserDefaults.standard.set(counts, forKey: key)
    }
}

/// Plays the chart's own melody with the built-in synth.
final class SynthAudio: SongAudio {
    private let chart: Chart
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()

    var nowPlaying: String? { "Guide melody" }

    init(chart: Chart) { self.chart = chart }

    func start() async throws {
        let chart = self.chart
        let sampleRate = 44_100.0
        let samples = await Task.detached(priority: .userInitiated) {
            GuideSynth.render(chart: chart, sampleRate: sampleRate, tail: 5)
        }.value
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else {
            throw SongAudioError.failed("Couldn't set up the sound.")
        }
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { channel.update(from: base, count: samples.count) }
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback)
        try? session.setActive(true)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        try engine.start()
        node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        node.play()
    }

    func reading() -> (position: TimeInterval, host: Double)? {
        guard node.isPlaying, let nodeTime = node.lastRenderTime, nodeTime.isHostTimeValid,
              let playerTime = node.playerTime(forNodeTime: nodeTime), playerTime.isSampleTimeValid else { return nil }
        return (Double(playerTime.sampleTime) / playerTime.sampleRate, AVAudioTime.seconds(forHostTime: nodeTime.hostTime))
    }

    func pause() { node.pause() }
    func resume() { node.play() }

    func stop() {
        node.stop()
        engine.stop()
    }
}

/// Plays the real song from Apple Music.
final class AppleMusicAudio: SongAudio {
    private let chart: Chart
    private let player = ApplicationMusicPlayer.shared
    private(set) var nowPlaying: String?
    private(set) var length: TimeInterval?
    /// Called on the main queue once the recording to play is known, before it starts.
    var onResolved: ((Song) -> Void)?
    /// The song picked on the Apple Music screen, when there is one.
    private let chosen: Song?

    init(chart: Chart, song: Song? = nil) {
        self.chart = chart
        chosen = song
    }

    private static func simplified(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    func start() async throws {
        guard await MusicAuthorization.request() == .authorized else { throw SongAudioError.notAuthorised }
        if let subscription = try? await MusicSubscription.current, !subscription.canPlayCatalogContent {
            throw SongAudioError.noSubscription
        }
        let song: Song
        if let chosen {
            song = chosen
        } else if let id = TrackChoice.id(for: chart),
                  let saved = try? await MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id)).response().items.first {
            // The recording someone picked for this chart before.
            song = saved
        } else {
            var request = MusicCatalogSearchRequest(term: "\(chart.title) \(chart.artist)", types: [Song.self])
            request.limit = 10
            let songs = try await request.response().songs
            let title = Self.simplified(chart.title), artist = Self.simplified(chart.artist)
            // The chart was timed against the original recording, so prefer an exact match.
            let match = songs.first { Self.simplified($0.title) == title && Self.simplified($0.artistName) == artist }
                ?? songs.first { Self.simplified($0.title) == title }
                ?? songs.first
            guard let match else { throw SongAudioError.notFound("\(chart.title) – \(chart.artist)") }
            song = match
        }
        nowPlaying = "\(song.title) – \(song.artistName)"
        length = song.duration
        let resolved = onResolved
        await MainActor.run { resolved?(song) }
        player.queue = [song]
        try await player.prepareToPlay()
        try await player.play()
    }

    func reading() -> (position: TimeInterval, host: Double)? {
        guard player.state.playbackStatus == .playing else { return nil }
        return (player.playbackTime, hostNow())
    }

    func pause() { player.pause() }
    func resume() { Task { try? await player.play() } }
    func stop() { player.stop() }
}

/// No sound, just a running clock. Used by the demo mode that makes the screenshots.
final class SilentAudio: SongAudio {
    private var startHost: Double?
    private var pausedAt: TimeInterval?
    private let startAt: TimeInterval

    var nowPlaying: String? { nil }

    init(startAt: TimeInterval) { self.startAt = startAt }

    func start() async throws { startHost = hostNow() - startAt }

    func reading() -> (position: TimeInterval, host: Double)? {
        guard let startHost, pausedAt == nil else { return nil }
        let host = hostNow()
        return (host - startHost, host)
    }

    func pause() {
        if let startHost { pausedAt = hostNow() - startHost }
    }

    func resume() {
        if let pausedAt { startHost = hostNow() - pausedAt }
        pausedAt = nil
    }

    func stop() { startHost = nil }
}

/// Turns the audio's occasional position reports into a smooth clock for drawing and scoring.
struct SongClock {
    private var anchorPosition: TimeInterval = 0
    private var anchorHost: Double = 0
    private var running = false
    private(set) var started = false

    mutating func update(_ reading: (position: TimeInterval, host: Double)?) {
        guard let reading else {
            if running {
                // Paused or stopped: hold still where we were.
                anchorPosition = position(atHost: hostNow())
                running = false
            }
            return
        }
        if !running {
            anchorPosition = reading.position
            anchorHost = reading.host
            running = true
            started = true
            return
        }
        let error = reading.position - (anchorPosition + reading.host - anchorHost)
        if abs(error) > 0.08 {
            anchorPosition = reading.position
            anchorHost = reading.host
        } else {
            // Ease out small drift without visible jumps.
            anchorPosition += error * 0.05
        }
    }

    func position(atHost host: Double) -> TimeInterval {
        running ? anchorPosition + host - anchorHost : anchorPosition
    }
}
