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

struct Results: Equatable {
    let chart: Chart
    let source: AudioSource
    let players: [PlayerResult]

    static func == (a: Results, b: Results) -> Bool { a.chart.key == b.chart.key && a.players == b.players }
}

enum Screen {
    case lobby
    case sing(GameSession)
    case results(Results)
}

final class AppModel: ObservableObject {
    @Published var screen: Screen = .lobby
    @Published var difficulty: Difficulty {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: "PitchParty.difficulty") }
    }

    let server = PhoneServer()
    let library = SongLibrary()

    init() {
        difficulty = Difficulty(rawValue: UserDefaults.standard.string(forKey: "PitchParty.difficulty") ?? "") ?? .easy
        server.onChart = { [weak self] text in self?.library.add(text) }
        server.onRemoveChart = { [weak self] key in self?.library.remove(key: key) }
        server.onPitch = { [weak self] id, host, midi in
            guard let self, case let .sing(session) = self.screen else { return }
            session.addPitch(playerID: id, host: host, midi: midi)
        }
        server.onPlayersChanged = { [weak self] in self?.sendStatus() }
        server.start()
    }

    func sing(_ chart: Chart, source: AudioSource) {
        if case let .sing(old) = screen { old.stop() }
        let session = GameSession(chart: chart, source: source, difficulty: difficulty, players: server.players)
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

    private func showResults(of session: GameSession) {
        let players = server.players
            .map { PlayerResult(player: $0, score: session.score(for: $0.id)) }
            .sorted { $0.score > $1.score }
        screen = .results(Results(chart: session.chart, source: session.source, players: players))
        sendStatus()
    }

    func backToLobby() {
        if case let .sing(session) = screen { session.stop() }
        server.keepDisconnected = false
        screen = .lobby
        sendStatus()
    }

    /// Tells every phone what's going on, so it can show the song and its score.
    func sendStatus() {
        for player in server.players where player.connected {
            switch screen {
            case .lobby:
                server.send(GameStatus(phase: .lobby), to: player.id)
            case let .sing(session):
                server.send(GameStatus(phase: .singing, song: session.chart.title, score: session.score(for: player.id)), to: player.id)
            case let .results(results):
                let score = results.players.first { $0.player.id == player.id }?.score
                server.send(GameStatus(phase: .results, song: results.chart.title, score: score), to: player.id)
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            PlayerStyle.backdrop.ignoresSafeArea()
            switch model.screen {
            case .lobby:
                LobbyView()
            case let .sing(session):
                SingView(session: session).id(session.id)
            case let .results(results):
                ResultsView(results: results)
            }
        }
    }
}
