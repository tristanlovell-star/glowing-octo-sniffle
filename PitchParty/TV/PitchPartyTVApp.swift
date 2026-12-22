import MusicKit
import SwiftUI

@main
struct PitchPartyTVApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.server)
                .environmentObject(model.library)
                .preferredColorScheme(.dark)
        }
    }
}

struct PlayerResult: Identifiable, Equatable {
    let player: Player
    let score: Int
    var id: String { player.id }
}

/// Someone's singing of a sing-along song, worked into a note chart that can be kept.
struct Tune: Identifiable {
    /// Whose singing it is.
    let name: String
    let chart: Chart
    var id: String { name }
}

struct Results: Equatable {
    var chart: Chart
    let source: AudioSource
    let players: [PlayerResult]
    /// After a sing-along song: the tunes that could be kept for it.
    var tunes: [Tune] = []
    /// Whose tune was kept, once one has been.
    var kept: String?

    static func == (a: Results, b: Results) -> Bool {
        a.chart.key == b.chart.key && a.players == b.players && a.kept == b.kept && a.tunes.count == b.tunes.count
    }
}

enum Screen {
    case lobby
    /// Choosing a song from Apple Music.
    case music
    /// Choosing which Apple Music recording goes with a note chart.
    case versions(Chart)
    /// Getting a chosen song ready (finding its lyrics).
    case preparing(String)
    case problem(String)
    case sing(GameSession)
    case results(Results)
}

final class AppModel: ObservableObject {
    @Published var screen: Screen = .lobby
    @Published var difficulty: Difficulty {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: "PitchParty.difficulty") }
    }

    @Published var mode: GameMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "PitchParty.mode") }
    }

    let server = PhoneServer()
    let library = SongLibrary()
    private let voices = VoiceMixer()

    init() {
        mode = GameMode(rawValue: UserDefaults.standard.string(forKey: "PitchParty.mode") ?? "") ?? .together
        difficulty = Difficulty(rawValue: UserDefaults.standard.string(forKey: "PitchParty.difficulty") ?? "") ?? .easy
        server.onChart = { [weak self] text in self?.library.add(text) }
        server.onRemoveChart = { [weak self] key in self?.library.remove(key: key) }
        server.onLibrary = { [weak self] ids, reply in self?.library.wanted(of: ids, reply: reply) }
        server.onPitch = { [weak self] id, host, midi in
            guard let self, case let .sing(session) = self.screen else { return }
            session.addPitch(playerID: id, host: host, midi: midi)
        }
        server.onVoice = { [weak self] id, rate, pcm in self?.voices.play(playerID: id, rate: rate, pcm: pcm) }
        server.onPlayersChanged = { [weak self] in self?.sendStatus() }
        server.start()
        if let demo = UserDefaults.standard.string(forKey: "PitchPartyDemo") { startDemo(demo) }
    }

    // MARK: - Demo mode

    private var demoTimer: Timer?

    /// Launching with `-PitchPartyDemo lobby|sing|results` fills the app with
    /// pretend singers, so screenshots can be taken without phones or sound.
    private func startDemo(_ mode: String) {
        let singers = ["Alex", "Sam"].map { server.addDemoPlayer(name: $0) }
        guard let song = library.builtIn.first(where: { $0.chart.title.contains("Jingle") }) ?? library.builtIn.first else { return }
        switch mode {
        case "sing":
            sing(song.chart, source: .demo(startAt: self.mode == .versus ? 11 : 7))
        case "singalong":
            let lrc = "[00:08.00] These are only pretend words\n[00:12.00] To show the sing-along screen\n[00:16.00] Any singing scores a point\n[00:20.00] So sing it loud and sing it clear\n[00:24.00] And then the song is over"
            if let chart = SyncedLyrics.chart(title: "Any Song from Apple Music", artist: "Any Artist", lrc: lrc) {
                sing(chart, source: .demo(startAt: 5))
            }
        case "results":
            screen = .results(Results(chart: song.chart, source: .synth, players: [
                PlayerResult(player: singers[0], score: 8640),
                PlayerResult(player: singers[1], score: 6120),
            ]))
        case "tune":
            // The results of a sing-along song, where either singer's tune could be kept.
            screen = .results(Results(chart: song.chart, source: .synth, players: [
                PlayerResult(player: singers[0], score: 8640),
                PlayerResult(player: singers[1], score: 6120),
            ], tunes: singers.map { Tune(name: $0.name, chart: song.chart) }))
        default:
            break
        }
        let timer = Timer(timeInterval: 1.0 / 45, repeats: true) { [weak self] _ in
            guard let self else { return }
            let host = hostNow()
            guard case let .sing(session) = self.screen else {
                // In the lobby: wobble the meters as if both were humming.
                for (i, singer) in singers.enumerated() {
                    self.server.setDemoLive(singer.id, midi: 57 + Float(i) * 7, level: 0.08 + 0.05 * Float(sin(host * 3 + Double(i))))
                }
                return
            }
            let notes = session.chart.allNotes
            for (i, singer) in singers.enumerated() {
                var midi: Float?
                if let index = session.keepers[singer.id]?.noteIndex(at: session.now) {
                    let target = Float(notes[index].pitch)
                    if session.chart.isSingAlong {
                        // No melody to follow: each wanders around their own tune.
                        midi = i == 0 ? 57 + 4 * Float(sin(host * 1.7)) : (index % 4 == 2 ? nil : 62 + 3 * Float(sin(host * 2.3)))
                    } else if i == 0 {
                        // Mostly right, an octave down, with the odd wrong note.
                        midi = index % 7 == 3 ? target - 9 : target - 12 + 0.2 * Float(sin(host * 9))
                    } else if index % 5 != 1 {
                        // Often flat, and sometimes not singing at all.
                        midi = index % 3 == 0 ? target - 4 : target
                    }
                }
                session.addPitch(playerID: singer.id, host: host, midi: midi)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        demoTimer = timer
    }

    func sing(_ chart: Chart, source: AudioSource) {
        if case let .sing(old) = screen { old.stop() }
        if case .demo = source {} else { PlayCount.add(chart) }
        let session = GameSession(chart: chart, source: source, difficulty: difficulty, mode: mode, players: server.players)
        session.onFinished = { [weak self, weak session] in
            guard let self, let session else { return }
            self.showResults(of: session)
        }
        session.onTick = { [weak self] in self?.sendStatus() }
        server.keepDisconnected = true
        screen = .sing(session)
        session.start()
        sendStatus()
    }

    private var preparing: Task<Void, Never>?

    /// Sings a song picked from Apple Music. A note chart from a phone is used
    /// if there is one; otherwise the lyrics are looked up and any singing scores.
    func sing(_ song: Song) {
        if let chart = library.chart(title: song.title, artist: song.artistName) {
            sing(chart, version: song)
            return
        }
        screen = .preparing("Finding the lyrics for “\(song.title)”…")
        preparing?.cancel()
        preparing = Task { @MainActor [weak self] in
            var chart: Chart?
            var failure = "Nobody has timed the lyrics for “\(song.title)” yet, so it can't be sung here. Try another version of the song, or another song."
            do {
                if let lyrics = try await LyricsService.synced(title: song.title, artist: song.artistName,
                                                               album: song.albumTitle, duration: song.duration) {
                    chart = SyncedLyrics.chart(title: song.title, artist: song.artistName, lrc: lyrics.lrc)
                    if !lyrics.sameRecording { chart?.headers["TIMING"] = "LOOSE" }
                }
            } catch {
                failure = "Couldn't reach the lyrics service. Check the Apple TV's internet connection and try again."
            }
            guard let self, !Task.isCancelled, case .preparing = self.screen else { return }
            if let chart {
                self.sing(chart, source: .track(song))
            } else {
                self.screen = .problem(failure)
            }
        }
    }

    func chooseFromAppleMusic() {
        screen = .music
    }

    private func showResults(of session: GameSession) {
        let players = server.players
            .map { PlayerResult(player: $0, score: session.score(for: $0.id)) }
            .sorted { $0.score > $1.score }
        var results = Results(chart: session.chart, source: session.source, players: players)
        if session.chart.isSingAlong {
            if session.takingTurns {
                // Each singer only sang their own lines: together they make the whole tune.
                let everyone = session.takes.values.flatMap { $0 }
                if let chart = TuneTeacher.chart(from: session.chart, samples: everyone, teacher: "everyone") {
                    results.tunes = [Tune(name: "everyone", chart: chart)]
                }
            } else {
                results.tunes = players.compactMap { result in
                    guard let take = session.takes[result.player.id],
                          let chart = TuneTeacher.chart(from: session.chart, samples: take, teacher: result.player.name) else { return nil }
                    return Tune(name: result.player.name, chart: chart)
                }
            }
        }
        screen = .results(results)
        sendStatus()
    }

    /// Keeps someone's singing as the song's tune: from now on the song has note bars.
    /// The phones get a copy, because the Apple TV's own storage isn't permanent.
    func keep(_ tune: Tune) {
        guard case var .results(results) = screen else { return }
        let text = tune.chart.ultraStarText
        library.add(text)
        server.share(chart: text)
        results.chart = tune.chart
        results.tunes = []
        results.kept = tune.name
        screen = .results(results)
    }

    /// Shows Apple Music's recordings of a chart's song, to pick the right one.
    func chooseVersion(for chart: Chart) {
        if case let .sing(session) = screen { session.stop() }
        server.keepDisconnected = false
        screen = .versions(chart)
        sendStatus()
    }

    /// Sings a chart with a particular recording, and remembers the pairing.
    func sing(_ chart: Chart, version song: Song) {
        TrackChoice.remember(song, for: chart)
        sing(chart, source: .track(song))
    }

    func backToLobby() {
        preparing?.cancel()
        if case let .sing(session) = screen { session.stop() }
        server.keepDisconnected = false
        screen = .lobby
        sendStatus()
    }

    /// Tells every phone what's going on, so it can show the song and its score.
    func sendStatus() {
        for player in server.players where player.connected {
            switch screen {
            case .lobby, .music, .versions, .preparing, .problem:
                server.send(GameStatus(phase: .lobby), to: player.id)
            case let .sing(session):
                let line = session.chart.lineIndex(at: session.now)
                let turn = session.turnPlayerID(forLine: line).map { $0 == player.id }
                server.send(GameStatus(phase: .singing, song: session.chart.title, score: session.score(for: player.id), turn: turn), to: player.id)
            case let .results(results):
                let score = results.players.first { $0.player.id == player.id }?.score
                server.send(GameStatus(phase: .results, song: results.chart.title, score: score), to: player.id)
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    /// Each song gets its own moving background; the menus share the calm one.
    private var backdropScene: MotionBackdrop.Scene {
        if case let .sing(session) = model.screen { return MotionBackdrop.scene(for: session.chart.key) }
        return .waves
    }

    var body: some View {
        ZStack {
            PlayerStyle.backdrop.ignoresSafeArea()
            MotionBackdrop(scene: backdropScene).ignoresSafeArea()
            switch model.screen {
            case .lobby:
                LobbyView()
            case .music:
                AppleMusicView()
            case let .versions(chart):
                VersionsView(chart: chart)
            case let .preparing(message):
                VStack(spacing: 24) {
                    ProgressView()
                    Text(message).font(.title3)
                }
                .focusable()
                .onExitCommand { model.chooseFromAppleMusic() }
            case let .problem(message):
                VStack(spacing: 30) {
                    Image(systemName: "text.badge.xmark")
                        .font(.system(size: 70))
                        .foregroundStyle(PlayerStyle.gold)
                    Text(message)
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 1100)
                    Button("Choose another song") { model.chooseFromAppleMusic() }
                }
                .onExitCommand { model.chooseFromAppleMusic() }
            case let .sing(session):
                SingView(session: session).id(session.id)
            case let .results(results):
                ResultsView(results: results)
            }
        }
    }
}
