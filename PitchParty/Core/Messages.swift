import Foundation

/// The Bonjour service the Apple TV advertises and the phones look for.
public enum PitchPartyService {
    public static let type = "_pitchparty._tcp"
    public static let maxPlayers = 4
}

/// What a phone sends to the Apple TV.
public enum PhoneMessage: Codable, Equatable, Sendable {
    /// First message after connecting. `id` stays the same for a phone across reconnects.
    case hello(id: String, name: String)
    /// One pitch reading. `time` is on the phone's own clock (seconds); `midi` is nil for silence.
    case pitch(time: Double, midi: Float?, level: Float)
    /// Answer to a ping, with the phone's clock at the moment it answered.
    case pong(id: Int, phoneTime: Double)
    /// A song chart (UltraStar text) from the phone's library.
    case chart(text: String)
    /// The phone removed a chart from its library.
    case removeChart(key: String)
    /// A moment of the singer's voice, to play through the TV: 16-bit mono sound at `rate` samples a second.
    case voice(rate: Int, pcm: Data)
    /// Every chart the phone holds, by fingerprint. The TV answers with the ones it wants.
    case library(ids: [String])
}

/// What the Apple TV sends to a phone.
public enum TVMessage: Codable, Equatable, Sendable {
    case welcome(slot: Int)
    /// The game is full.
    case full
    case ping(id: Int)
    case status(GameStatus)
    /// The charts (by fingerprint) the TV doesn't have yet.
    case wanted(ids: [String])
    /// A chart made on the TV from someone's singing, for the phone to keep.
    case chart(text: String)
}

public struct GameStatus: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case lobby, singing, results }
    public var phase: Phase
    public var song: String?
    public var score: Int?
    /// When singers take turns: whether it is this phone's turn. Nil when everyone sings.
    public var turn: Bool?

    public init(phase: Phase, song: String? = nil, score: Int? = nil, turn: Bool? = nil) {
        self.phase = phase
        self.song = song
        self.score = score
        self.turn = turn
    }
}

/// Messages travel as one JSON object per line.
public enum Wire {
    public static func encode<T: Encodable>(_ message: T) -> Data {
        var data = (try? JSONEncoder().encode(message)) ?? Data()
        data.append(0x0A)
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, from line: Data) -> T? {
        try? JSONDecoder().decode(type, from: line)
    }
}

/// Splits a stream of bytes back into lines.
public struct LineFramer: Sendable {
    private var pending = Data()
    /// A line longer than this means something is wrong with the stream.
    public static let maxLine = 4_000_000

    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        pending.append(data)
        var lines: [Data] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<nl]
            if !line.isEmpty { lines.append(Data(line)) }
            pending = Data(pending[pending.index(after: nl)...])
        }
        if pending.count > Self.maxLine { pending.removeAll() }
        return lines
    }
}

/// Works out how far a phone's clock is from the TV's, from ping round trips,
/// so pitch readings can be placed on the TV's timeline.
public struct ClockSync: Sendable {
    private var samples: [(roundTrip: Double, offset: Double)] = []

    public init() {}

    public var isReady: Bool { !samples.isEmpty }

    /// `sent` and `received` are on the TV's clock; `phoneTime` is the phone's clock when it answered.
    public mutating func add(sent: Double, received: Double, phoneTime: Double) {
        let roundTrip = received - sent
        guard roundTrip >= 0 else { return }
        samples.append((roundTrip, phoneTime - (sent + received) / 2))
        if samples.count > 12 { samples.removeFirst() }
    }

    /// Phone clock minus TV clock, from the quickest (most trustworthy) round trip.
    public var offset: Double {
        samples.min(by: { $0.roundTrip < $1.roundTrip })?.offset ?? 0
    }

    public func tvTime(forPhoneTime t: Double) -> Double { t - offset }
}
