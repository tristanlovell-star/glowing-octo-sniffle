import Foundation
import MusicKit
import QuartzCore

enum AudioSource: Equatable {
    /// Apple Music, finding the song from the chart's title and artist.
    case appleMusic
    /// Apple Music, playing a song chosen on the Apple Music screen.
    case track(Song)
    case synth
    /// Silent, starting part-way through: for the demo mode that makes the screenshots.
    case demo(startAt: TimeInterval)
}

/// One play-through of a song: the audio, the clock and everyone's score.
/// Everything here runs on the main queue.
final class GameSession: ObservableObject {
    enum Phase: Equatable {
        case loading
        case playing
        case paused
        case failed(String)
        case finished
    }

    let id = UUID()
    let chart: Chart
    let source: AudioSource
    let difficulty: Difficulty
    @Published private(set) var phase: Phase = .loading

    /// Seconds the lyrics are shifted later than the music, set with left/right on the remote.
    @Published var offset: Double {
        didSet { UserDefaults.standard.set(offset, forKey: Self.offsetKey(chart)) }
    }

    private(set) var keepers: [String: ScoreKeeper] = [:]
    /// Each singer's latest note, for the dot at the playhead.
    private(set) var live: [String: (midi: Float, at: Double)] = [:]
    /// First note index of each line, plus the total at the end.
    let lineStarts: [Int]

    var onFinished: (() -> Void)?
    var onTick: (() -> Void)?

    private let audio: SongAudio
    private var clock = SongClock()
    private var link: CADisplayLink?
    private var lastTick = 0.0
    /// When the audio last reported that it was playing.
    private var lastReading = 0.0

    var nowPlaying: String? { audio.nowPlaying }

    static func offsetKey(_ chart: Chart) -> String { "PitchParty.offset.\(chart.key)" }

    init(chart: Chart, source: AudioSource, difficulty: Difficulty, players: [Player]) {
        self.chart = chart
        self.source = source
        self.difficulty = difficulty
        offset = UserDefaults.standard.double(forKey: Self.offsetKey(chart))
        switch source {
        case .appleMusic: audio = AppleMusicAudio(chart: chart)
        case let .track(song): audio = AppleMusicAudio(chart: chart, song: song)
        case .synth: audio = SynthAudio(chart: chart)
        case let .demo(startAt): audio = SilentAudio(startAt: startAt)
        }
        var starts = [0]
        for line in chart.lines { starts.append(starts[starts.count - 1] + line.notes.count) }
        lineStarts = starts
        for player in players { keepers[player.id] = ScoreKeeper(chart: chart, difficulty: difficulty) }
    }

    func start() {
        Task { @MainActor in
            do {
                try await audio.start()
                guard phase == .loading else {
                    audio.stop()
                    return
                }
                phase = .playing
                lastReading = hostNow()
                let link = CADisplayLink(target: self, selector: #selector(tick))
                link.add(to: .main, forMode: .common)
                self.link = link
            } catch {
                guard phase == .loading else { return }
                phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    /// Where we are in the chart at a moment on this device's clock.
    func chartTime(atHost host: Double) -> TimeInterval {
        clock.position(atHost: host) - offset
    }

    var now: TimeInterval { chartTime(atHost: hostNow()) }

    var endTime: TimeInterval { chart.lastNoteTime + 3 }

    @objc private func tick() {
        let reading = audio.reading()
        clock.update(reading)
        let host = hostNow()
        if reading != nil { lastReading = host }
        if host - lastTick > 1 {
            lastTick = host
            onTick?()
        }
        guard phase == .playing else { return }
        if !clock.started {
            if host - lastReading > 12 {
                stop()
                phase = .failed("The song didn't start playing.")
            }
        } else if now > endTime {
            finish()
        } else if host - lastReading > 1.5 {
            // The music stopped by itself: the end of the track, or something else paused it.
            if now > chart.lastNoteTime {
                finish()
            } else {
                audio.pause()
                phase = .paused
            }
        }
    }

    func addPitch(playerID: String, host: Double, midi: Float?) {
        guard phase == .playing, clock.started else { return }
        if keepers[playerID] == nil { keepers[playerID] = ScoreKeeper(chart: chart, difficulty: difficulty) }
        keepers[playerID]?.add(time: chartTime(atHost: host), midi: midi)
        if let midi { live[playerID] = (midi, host) } else { live[playerID] = nil }
    }

    func togglePause() {
        switch phase {
        case .playing:
            audio.pause()
            phase = .paused
        case .paused:
            audio.resume()
            lastReading = hostNow()
            phase = .playing
        default:
            break
        }
    }

    func nudge(by seconds: Double) {
        offset = max(-5, min(5, ((offset + seconds) * 1000).rounded() / 1000))
    }

    func finish() {
        guard phase != .finished else { return }
        stop()
        phase = .finished
        onFinished?()
    }

    /// Stops the sound without reporting a result.
    func stop() {
        link?.invalidate()
        link = nil
        audio.stop()
        if phase == .loading { phase = .finished }
    }

    func score(for playerID: String) -> Int { keepers[playerID]?.score ?? 0 }
}
