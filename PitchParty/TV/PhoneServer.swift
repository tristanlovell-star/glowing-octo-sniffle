import Foundation
import Network

struct Player: Identifiable, Equatable {
    /// The phone's own ID, which survives reconnects.
    let id: String
    var name: String
    var slot: Int
    var connected: Bool
}

/// Lets iPhones on the same network join as microphones.
/// Everything here runs on the main queue.
final class PhoneServer: ObservableObject {
    @Published private(set) var players: [Player] = []
    @Published private(set) var listening = false

    /// Latest reading from each phone, for the level meters.
    struct Live { var midi: Float?; var level: Float; var at: Double }
    private(set) var live: [String: Live] = [:]

    /// (player ID, time on this device's clock, note sung or nil)
    var onPitch: ((String, Double, Float?) -> Void)?
    var onChart: ((String) -> Void)?
    var onRemoveChart: ((String) -> Void)?
    /// (player, sample rate, 16-bit sound) for a singer who wants to be heard through the TV.
    var onVoice: ((String, Int, Data) -> Void)?
    /// A phone listed its charts; call back with the ones to send.
    var onLibrary: (([String], @escaping ([String]) -> Void) -> Void)?
    var onPlayersChanged: (() -> Void)?

    /// While a song is on, a phone that drops out keeps its place and score.
    var keepDisconnected = false {
        didSet { if !keepDisconnected { prune() } }
    }

    private var listener: NWListener?
    private var links: [Link] = []

    /// One singer's connection: an iPhone on the network, or a guest's web page by way of the relay.
    private final class Link {
        /// Nil for a guest.
        let connection: NWConnection?
        /// The relay's name for a guest's page.
        let guestID: String?
        var framer = LineFramer()
        var sync = ClockSync()
        var playerID: String?
        var pings: [Int: Double] = [:]
        var nextPing = 0
        var timer: Timer?
        init(_ connection: NWConnection) {
            self.connection = connection
            guestID = nil
        }

        init(guest id: String) {
            connection = nil
            guestID = id
        }
    }

    /// Guests join from a web page, through a relay on the internet.
    let relay = GuestRelay()

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true
        return params
    }

    func start() {
        guard listener == nil else { return }
        relay.onMessage = { [weak self] guestID, data in self?.guestSent(data, from: guestID) }
        relay.onGone = { [weak self] guestID in
            guard let self, let link = self.links.first(where: { $0.guestID == guestID }) else { return }
            self.drop(link)
        }
        relay.onDisconnected = { [weak self] in
            guard let self else { return }
            for link in self.links where link.guestID != nil { self.drop(link) }
        }
        relay.start()
        do {
            let listener = try NWListener(using: Self.parameters())
            listener.service = NWListener.Service(type: PitchPartyService.type)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.listening = true
                case .failed, .cancelled:
                    self.listening = false
                    self.listener = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
        }
    }

    private func accept(_ connection: NWConnection) {
        let link = Link(connection)
        links.append(link)
        connection.stateUpdateHandler = { [weak self, weak link] state in
            guard let self, let link else { return }
            switch state {
            case .failed, .cancelled: self.drop(link)
            default: break
            }
        }
        connection.start(queue: .main)
        receive(link)
        startPinging(link)
    }

    private func guestSent(_ data: Data, from guestID: String) {
        var link = links.first { $0.guestID == guestID }
        if link == nil {
            let made = Link(guest: guestID)
            links.append(made)
            startPinging(made)
            link = made
        }
        guard let link, let message = Wire.decode(PhoneMessage.self, from: data) else { return }
        switch message {
        case .hello, .pong, .pitch: handle(message, from: link)
        // Guests only sing: charts and voices stay with the iPhone app.
        case .chart, .removeChart, .voice, .library: break
        }
    }

    private func startPinging(_ link: Link) {
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self, weak link] _ in
            guard let self, let link else { return }
            self.ping(link)
        }
        RunLoop.main.add(timer, forMode: .common)
        link.timer = timer
    }

    private func receive(_ link: Link) {
        link.connection?.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self, weak link] data, _, isComplete, error in
            guard let self, let link else { return }
            if let data, !data.isEmpty {
                for line in link.framer.append(data) {
                    if let message = Wire.decode(PhoneMessage.self, from: line) { self.handle(message, from: link) }
                }
            }
            if isComplete || error != nil {
                link.connection?.cancel()
                self.drop(link)
            } else {
                self.receive(link)
            }
        }
    }

    private func send(_ message: TVMessage, on link: Link) {
        if let guestID = link.guestID {
            relay.send(Wire.encode(message).dropLast(), to: guestID)
        } else {
            link.connection?.send(content: Wire.encode(message), completion: .contentProcessed { _ in })
        }
    }

    private func ping(_ link: Link) {
        link.nextPing += 1
        link.pings[link.nextPing] = hostNow()
        if link.pings.count > 20 { link.pings = link.pings.filter { $0.key > link.nextPing - 10 } }
        send(.ping(id: link.nextPing), on: link)
    }

    private func handle(_ message: PhoneMessage, from link: Link) {
        switch message {
        case let .hello(id, name):
            join(id: id, name: name, link: link)

        case let .pong(id, phoneTime):
            if let sent = link.pings.removeValue(forKey: id) {
                link.sync.add(sent: sent, received: hostNow(), phoneTime: phoneTime)
            }

        case let .pitch(time, midi, level):
            guard let id = link.playerID else { return }
            let now = hostNow()
            // Until the clocks are compared, assume the reading is fresh. Never trust one "from the future".
            let at = link.sync.isReady ? min(now, link.sync.tvTime(forPhoneTime: time)) : now
            live[id] = Live(midi: midi, level: level, at: now)
            onPitch?(id, at, midi)

        case let .chart(text):
            onChart?(text)

        case let .removeChart(key):
            onRemoveChart?(key)

        case let .voice(rate, pcm):
            if let id = link.playerID { onVoice?(id, rate, pcm) }

        case let .library(ids):
            onLibrary?(ids) { [weak self, weak link] wanted in
                guard let self, let link, !wanted.isEmpty else { return }
                self.send(.wanted(ids: wanted), on: link)
            }
        }
    }

    private func join(id: String, name: String, link: Link) {
        let shown = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(16))
        // A phone that reconnects takes its old place back.
        for other in links where other !== link && other.playerID == id {
            other.playerID = nil
            other.connection?.cancel()
        }
        if let index = players.firstIndex(where: { $0.id == id }) {
            players[index].name = shown.isEmpty ? players[index].name : shown
            players[index].connected = true
        } else {
            if players.count >= PitchPartyService.maxPlayers, let gone = players.firstIndex(where: { !$0.connected }) {
                players.remove(at: gone)
            }
            let used = Set(players.map(\.slot))
            guard let slot = (0..<PitchPartyService.maxPlayers).first(where: { !used.contains($0) }) else {
                send(.full, on: link)
                return
            }
            players.append(Player(id: id, name: shown.isEmpty ? "Singer \(slot + 1)" : shown, slot: slot, connected: true))
            players.sort { $0.slot < $1.slot }
        }
        link.playerID = id
        if let player = players.first(where: { $0.id == id }) { send(.welcome(slot: player.slot), on: link) }
        ping(link)
        onPlayersChanged?()
    }

    private func drop(_ link: Link) {
        guard let index = links.firstIndex(where: { $0 === link }) else { return }
        links.remove(at: index)
        link.timer?.invalidate()
        guard let id = link.playerID, let p = players.firstIndex(where: { $0.id == id }) else { return }
        if keepDisconnected {
            players[p].connected = false
        } else {
            players.remove(at: p)
            live[id] = nil
        }
        onPlayersChanged?()
    }

    private func prune() {
        let before = players.count
        players.removeAll { !$0.connected }
        if players.count != before { onPlayersChanged?() }
    }

    /// Adds a pretend singer, for the demo mode that makes the screenshots.
    func addDemoPlayer(name: String) -> Player {
        let player = Player(id: "demo-\(players.count)", name: name, slot: players.count, connected: true)
        players.append(player)
        return player
    }

    func setDemoLive(_ playerID: String, midi: Float?, level: Float) {
        live[playerID] = Live(midi: midi, level: level, at: hostNow())
    }

    /// Gives every connected phone a chart to keep.
    func share(chart text: String) {
        for link in links where link.playerID != nil && link.guestID == nil { send(.chart(text: text), on: link) }
    }

    func send(_ status: GameStatus, to playerID: String) {
        for link in links where link.playerID == playerID { send(.status(status), on: link) }
    }
}
