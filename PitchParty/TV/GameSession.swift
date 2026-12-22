import Foundation
import MusicKit
import QuartzCore
import UIKit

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
    let mode: GameMode
    /// The singers who were here at the start, in turn order.
    let order: [String]
    @Published private(set) var phase: Phase = .loading {
        didSet {
            // While music plays untouched, tvOS would otherwise cover the game with its
            // Now Playing screen (and later the screensaver).
            UIApplication.shared.isIdleTimerDisabled = phase == .playing
        }
    }

    /// Seconds the lyrics are shifted later than the music, set with left/right on the remote.
    @Published var offset: Double {
        didSet { UserDefaults.standard.set(offset, forKey: Self.offsetKey(chart)) }
    }

    /// True once the chart has been lined up with this recording automatically.
    @Published private(set) var autoAligned = false

    private(set) var keepers: [String: ScoreKeeper] = [:]
    /// Each singer's latest note, for the dot at the playhead.
    private(set) var live: [String: (midi: Float, at: Double)] = [:]
    /// For sing-along songs: every note each singer was heard singing, so a
    /// good go can be kept as the song's tune.
    private(set) var takes: [String: [(time: TimeInterval, midi: Float)]] = [:]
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
    private var lastLine: Int?

    var nowPlaying: String? { audio.nowPlaying }

    static func offsetKey(_ chart: Chart) -> String { "PitchParty.offset.\(chart.key)" }

    init(chart: Chart, source: AudioSource, difficulty: Difficulty, mode: GameMode, players: [Player]) {
        self.mode = mode
        order = players.filter(\.connected).sorted { $0.slot < $1.slot }.map(\.id)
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
        for player in players {
            let turn = order.firstIndex(of: player.id)
            let lines = turn.flatMap { mode.lines(forSinger: $0, of: order.count, lineCount: chart.lines.count) }
            keepers[player.id] = ScoreKeeper(chart: chart, difficulty: difficulty, lines: lines)
        }
    }

    /// True when singers are taking turns (versus with at least two singers).
    var takingTurns: Bool { mode == .versus && order.count > 1 }

    /// Whose line this is, when singers are taking turns.
    func turnPlayerID(forLine line: Int?) -> String? {
        guard let line, let turn = mode.turn(forLine: line, singers: order.count) else { return nil }
        return order[turn]
    }

    func start() {
        (audio as? AppleMusicAudio)?.onResolved = { [weak self] song in self?.align(to: song) }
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

    /// When to go to the scores. A recording plays out its ending rather than
    /// stopping on the last word, but a very long outro is cut at half a minute.
    var endTime: TimeInterval {
        let afterWords = chart.lastNoteTime + 3
        guard let length = audio.length else { return afterWords }
        return max(afterWords, min(chart.lastNoteTime + 30, length - offset - 0.7))
    }

    @objc private func tick() {
        let reading = audio.reading()
        clock.update(reading)
        let host = hostNow()
        if reading != nil { lastReading = host }
        let line = clock.started ? chart.lineIndex(at: now) : nil
        if host - lastTick > 1 || line != lastLine {
            // Phones hear about a new line straight away, so they can say whose turn it is.
            lastTick = host
            lastLine = line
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
        let time = chartTime(atHost: host)
        keepers[playerID]?.add(time: time, midi: midi)
        if let midi, chart.isSingAlong { takes[playerID, default: []].append((time, midi)) }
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
        offset = max(-30, min(30, ((offset + seconds) * 1000).rounded() / 1000))
    }

    /// A note chart is timed against its author's copy of the song, which can start
    /// seconds earlier or later than Apple Music's. The first time a chart meets a
    /// recording, look up lyrics time-stamped for that recording and shift the chart
    /// to fit them. Fine tuning with the remote carries on from there.
    private func align(to song: Song) {
        guard !chart.isSingAlong, !chart.isBuiltIn, chart.taughtBy == nil else { return }
        let key = "PitchParty.aligned.\(chart.key)"
        guard UserDefaults.standard.string(forKey: key) != song.id.rawValue else { return }
        let chart = self.chart
        Task { @MainActor [weak self] in
            guard let lyrics = try? await LyricsService.synced(title: song.title, artist: song.artistName,
                                                               album: song.albumTitle, duration: song.duration),
                  lyrics.sameRecording,
                  let shift = ChartAligner.offset(of: chart, against: SyncedLyrics.parse(lyrics.lrc)),
                  let self, self.phase != .finished else { return }
            UserDefaults.standard.set(song.id.rawValue, forKey: key)
            self.offset = (shift * 1000).rounded() / 1000
            self.autoAligned = true
        }
    }

    func finish() {
        guard phase != .finished else { return }
        stop()
        phase = .finished
        onFinished?()
    }

    /// Stops the sound without reporting a result.
    func stop() {
        UIApplication.shared.isIdleTimerDisabled = false
        link?.invalidate()
        link = nil
        audio.stop()
        if phase == .loading { phase = .finished }
    }

    func score(for playerID: String) -> Int { keepers[playerID]?.score ?? 0 }
}
