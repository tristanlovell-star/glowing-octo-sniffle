import Foundation

// Messages exchanged between the iPhone app and the Apple Watch app during a workout.
// They travel over HealthKit's mirrored workout session, so this file is compiled into both apps.

/// What the phone is showing right now, so the watch can show the same thing.
struct PhoneState: Codable, Equatable {
    var dayName: String
    var exercise: String
    /// The load for the next set, e.g. "40 kg", or empty for bodyweight work.
    var load: String
    var setNumber: Int
    var targetSets: Int
    var reps: Int
    /// "reps" or "sec".
    var unit: String
    var restEnds: Date?
    var allDone: Bool
    /// What's playing in Apple Music on the phone, if anything.
    var track: String?
    /// Nil when the phone hasn't been given access to Apple Music.
    var playing: Bool?
}

struct WatchMetrics: Codable, Equatable {
    var heartRate: Double?
    var activeEnergy: Double?
    var at: Date
}

struct WatchSetLog: Codable, Equatable {
    var reps: Int
    /// Raw value of the phone's Effort scale (6 easy, 7 solid, 9 hard, 10 max).
    var effort: Int
}

struct LinkMessage: Codable {
    enum Command: String, Codable { case end, discard }

    // Phone to watch
    var state: PhoneState?
    var command: Command?
    // Watch to phone
    var metrics: WatchMetrics?
    var log: WatchSetLog?
    var skipRest: Bool?
    /// "toggle", "next" or "previous": control Apple Music on the phone.
    var music: String?

    func encoded() -> Data? { try? JSONEncoder().encode(self) }
    static func decode(_ data: Data) -> LinkMessage? { try? JSONDecoder().decode(LinkMessage.self, from: data) }
}
