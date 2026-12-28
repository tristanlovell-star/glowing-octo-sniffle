import Foundation

/// The activity a kid has picked and is doing now.
struct ScreenPick: Codable, Hashable {
    var activity: ScreenActivity
    var at: Double
    /// Points it will earn when done, decided when it was picked.
    var points: Int
    /// Counted by the device (learning minutes) rather than by a tick.
    var measured: Bool
    var learnAtStart: Int
}

/// Things only the app needs to remember about the coach on this device.
struct ScreenLocal: Codable {
    var day = ""
    /// What was picked today, by title, for the parents' weekly summary.
    var picks: [String: Int] = [:]
    var photosToday = 0
    /// Ideas shown last time, so the same ones aren't shown twice in a row.
    var lastShown: [String] = []
    /// How often each idea has been shown and passed over.
    var skips: [String: Int] = [:]
    var pick: ScreenPick?
    /// Commands from a parent this device has already carried out.
    var doneCommands: [String] = []
    /// Points earned on an iPad, waiting to reach the iPhone.
    var pendingCredits: [ScreenCredit] = []
    var takenCredits: [String] = []
    var requests: [ScreenRequestInfo] = []
    var game: ScreenGameInfo?
    var exerciseGoal = 60
    var stepsGoal = 8000
    var age = 10
    var setUpAt = 0.0

    static var current: ScreenLocal {
        get { ScreenLocal.tolerant(from: UserDefaults.standard.data(forKey: "screen.local"), defaults: ScreenLocal()).today() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "screen.local") }
    }

    private func today() -> ScreenLocal {
        let key = ScreenEngine.dayKey(Date())
        guard day != key else { return self }
        var fresh = self
        fresh.day = key
        fresh.picks = [:]
        fresh.photosToday = 0
        fresh.pick = nil
        return fresh
    }

    static func change(_ body: (inout ScreenLocal) -> Void) {
        var value = current
        body(&value)
        current = value
    }
}
