import Foundation
import Network

/// Finds the Pitch Party app on an Apple TV and keeps a connection to it.
/// Everything here runs on the main queue.
final class TVLink {
    enum State: Equatable {
        case searching
        case connecting(String)
        case connected(tv: String, slot: Int)
        case full(String)
    }

    private(set) var state: State = .searching { didSet { if state != oldValue { onState?(state) } } }
    var onState: ((State) -> Void)?
    var onStatus: ((GameStatus) -> Void)?
    /// Called once the TV has let us in: the moment to send our songs.
    var onWelcome: (() -> Void)?
    /// The TV asked for these charts (by fingerprint).
    var onWanted: (([String]) -> Void)?
    /// The TV sent a chart to keep.
    var onChart: ((String) -> Void)?

    private let id: String
    var name: String
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var framer = LineFramer()
    private var tvName = "Apple TV"
    private var retry: DispatchWorkItem?

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true
        return params
    }

    func start() {
        guard browser == nil else { return }
        state = .searching
        let browser = NWBrowser(for: .bonjour(type: PitchPartyService.type, domain: nil), using: Self.parameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.connection == nil, let first = results.first else { return }
            self.connect(to: first.endpoint)
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.restartSoon() }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        retry?.cancel()
        browser?.cancel()
        browser = nil
        connection?.cancel()
        connection = nil
        state = .searching
    }

    private func restartSoon() {
        retry?.cancel()
        browser?.cancel()
        browser = nil
        connection?.cancel()
        connection = nil
        if case .full = state {} else { state = .searching }
        let work = DispatchWorkItem { [weak self] in self?.start() }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func connect(to endpoint: NWEndpoint) {
        if case let .service(name, _, _, _) = endpoint { tvName = name }
        state = .connecting(tvName)
        framer = LineFramer()
        let connection = NWConnection(to: endpoint, using: Self.parameters())
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .ready:
                self.send(.hello(id: self.id, name: self.name))
                self.receive(on: connection)
            case .failed, .cancelled:
                self.restartSoon()
            case .waiting:
                // The TV app may have gone away. Give it a few seconds, then look again.
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak connection] in
                    guard let self, let connection, self.connection === connection else { return }
                    if case .ready = connection.state { return }
                    self.restartSoon()
                }
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self, weak connection] data, _, isComplete, error in
            guard let self, let connection, self.connection === connection else { return }
            if let data, !data.isEmpty {
                for line in self.framer.append(data) {
                    if let message = Wire.decode(TVMessage.self, from: line) { self.handle(message) }
                }
            }
            if isComplete || error != nil {
                self.restartSoon()
            } else {
                self.receive(on: connection)
            }
        }
    }

    private func handle(_ message: TVMessage) {
        switch message {
        case let .welcome(slot):
            state = .connected(tv: tvName, slot: slot)
            onWelcome?()
        case .full:
            state = .full(tvName)
        case let .ping(id):
            send(.pong(id: id, phoneTime: hostNow()))
        case let .status(status):
            onStatus?(status)
        case let .wanted(ids):
            onWanted?(ids)
        case let .chart(text):
            onChart?(text)
        }
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    func send(_ message: PhoneMessage) {
        connection?.send(content: Wire.encode(message), completion: .contentProcessed { _ in })
    }

    /// Tells the TV our new name.
    func rename(_ name: String) {
        self.name = name
        if isConnected { send(.hello(id: id, name: name)) }
    }
}
