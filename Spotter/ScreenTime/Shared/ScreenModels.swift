import Foundation

/// The four groups a parent sorts apps into. Create and learn is never limited; the other three
/// share one daily budget.
enum ScreenGroup: String, Codable, CaseIterable, Identifiable {
    case learn, watch, play, scroll

    var id: String { rawValue }
    static let passive: [ScreenGroup] = [.watch, .play, .scroll]

    var title: String {
        switch self {
        case .learn: return "Create and learn"
        case .watch: return "Watch"
        case .play: return "Play"
        case .scroll: return "Scroll"
        }
    }

    var emoji: String {
        switch self {
        case .learn: return "🎨"
        case .watch: return "📺"
        case .play: return "🎮"
        case .scroll: return "📱"
        }
    }

    var hint: String {
        switch self {
        case .learn: return "Drawing, writing, music, reading and learning apps. Never limited."
        case .watch: return "Video and streaming."
        case .play: return "Games."
        case .scroll: return "Social and short video."
        }
    }
}

enum ScreenDayKind: String, Codable, CaseIterable { case school, weekend, holiday }

/// One number for each kind of day.
struct ScreenDayValues: Codable, Hashable {
    var school: Int
    var weekend: Int
    var holiday: Int

    subscript(kind: ScreenDayKind) -> Int {
        get { kind == .school ? school : kind == .weekend ? weekend : holiday }
        set {
            switch kind {
            case .school: school = newValue
            case .weekend: weekend = newValue
            case .holiday: holiday = newValue
            }
        }
    }
}

/// Something to do instead, from the family's list.
struct ScreenActivity: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case move, mind, calm, help }

    var id: String
    var title: String
    var emoji: String
    var kind: Kind
    var minutes: Int
    var outdoor = false
    /// Suits ages from this up.
    var minAge = 0
    /// Involves a grown-up, who gets a notification when it's picked.
    var withGrownUp = false
}

/// Everything a parent can set for one child. Kept on the family server and copied to each of
/// the child's devices, where the monitor extension reads it.
struct ScreenSettings: Codable, Hashable {
    /// Goes up each time a parent saves, so a device can tell new from old.
    var version = 0
    /// Off during the observation week: time is measured but nothing prompts or blocks.
    var rulesOn = false
    var holiday = false
    /// Minutes a day of Watch, Play and Scroll together before a break is due.
    var budget = ScreenDayValues(school: 60, weekend: 120, holiday: 120)
    /// The hard daily limit.
    var ceiling = ScreenDayValues(school: 120, weekend: 240, holiday: 240)
    /// A break is also due after this long without one.
    var stretch = 45
    var graceWatch = 25
    var gracePlay = 10
    var graceScroll = 0
    var movieMax = 150
    var reminderAfter = 10
    var blockAfter = 10
    /// Minutes after midnight.
    var windDown = ScreenDayValues(school: 19 * 60, weekend: 19 * 60 + 30, holiday: 19 * 60 + 30)
    var bedtime = ScreenDayValues(school: 20 * 60, weekend: 20 * 60 + 30, holiday: 20 * 60 + 30)
    var wake = 6 * 60 + 30
    /// Fresh time a lifted block or a real break gives.
    var liftMinutes = 30
    var learnBlock = 10
    var learnTarget = 30
    var liftExercise = 15
    var liftSteps = 1500
    var liftWorkout = 15
    var exerciseGoal = 60
    var photoChecksPerDay = 3
    /// The family's own activity list; empty means the built-in one.
    var activities: [ScreenActivity] = []

    func grace(_ group: String) -> Int {
        group == ScreenGroup.watch.rawValue ? graceWatch : group == ScreenGroup.play.rawValue ? gracePlay : graceScroll
    }

    /// Starting values by age (H2). Parents change them afterwards.
    static func defaults(age: Int) -> ScreenSettings {
        var s = ScreenSettings()
        if age <= 8 {
            s.budget = ScreenDayValues(school: 45, weekend: 90, holiday: 90)
            s.ceiling = ScreenDayValues(school: 90, weekend: 180, holiday: 180)
            s.windDown = ScreenDayValues(school: 18 * 60 + 30, weekend: 19 * 60, holiday: 19 * 60)
            s.bedtime = ScreenDayValues(school: 19 * 60 + 30, weekend: 20 * 60, holiday: 20 * 60)
        } else if age >= 12 {
            s.budget = ScreenDayValues(school: 75, weekend: 150, holiday: 150)
            s.ceiling = ScreenDayValues(school: 150, weekend: 270, holiday: 270)
            s.windDown = ScreenDayValues(school: 19 * 60 + 30, weekend: 20 * 60, holiday: 20 * 60)
            s.bedtime = ScreenDayValues(school: 20 * 60 + 30, weekend: 21 * 60, holiday: 21 * 60)
        }
        return s
    }
}

/// A break that was really taken, kept so a logged activity can earn the right credit.
struct ScreenBreak: Codable, Hashable {
    var at: Double
    /// Tapped "I'm at a break" without waiting to be told.
    var tapped: Bool
    /// Needed the reminder first.
    var reminded: Bool
    var credited = false
}

struct ScreenCounts: Codable, Hashable {
    var prompts = 0
    var breaks = 0
    var movies = 0
    var shields = 0
    var lifts = 0
    var requests = 0
}

/// Where today stands on one device. Small on purpose: the monitor extension reads and writes it.
struct ScreenState: Codable, Hashable {
    enum Phase: String, Codable { case idle, headsUp, prompted, reminded }

    var day = ""
    /// Minutes used today per group, to the nearest step the system has reported.
    var minutes: [String: Int] = [:]
    /// Watch, Play and Scroll minutes on this person's other devices today.
    var elsewhere = 0
    /// When the last few Watch/Play/Scroll steps arrived, to spot an unbroken stretch.
    var recentSteps: [Double] = []
    var lastPassiveStep = 0.0
    var phase = Phase.idle
    var phaseAt = 0.0
    /// When the break prompt is (or was) due.
    var promptAt = 0.0
    var dueGroup = ""
    var atBreakTapped = false
    /// A break or lifted block allows use until the day's total reaches this.
    var grantedUntil = 0
    var ceilingExtra = 0
    var ceilingWarned = false
    /// Why apps are blocked right now (ladder, ceiling, bed, quiet) and since when.
    var blocks: [String: Double] = [:]
    var learnAtBlock = 0
    var learnNudged = false
    var windDownLifts = 0
    /// Written by the app when it has read Health.
    var exerciseGoalMet = false
    /// Progress toward lifting the block, for the block screen, e.g. "9 of 15 active minutes".
    var evidenceLine = ""
    var counts = ScreenCounts()
    var breaks: [ScreenBreak] = []

    var passive: Int {
        ScreenGroup.passive.map { minutes[$0.rawValue] ?? 0 }.reduce(0, +) + elsewhere
    }

    var learn: Int { minutes[ScreenGroup.learn.rawValue] ?? 0 }
    var isBlocked: Bool { !blocks.isEmpty }

    /// The reason to show, most final first.
    var blockReason: String? {
        ["bed", "quiet", "ceiling", "ladder"].first { blocks[$0] != nil }
    }
}

/// Things the engine wants said out loud. The caller turns them into notifications.
enum ScreenNotice: Equatable {
    case headsUp(group: String, grace: Int)
    case breakPrompt(after: Double)
    case cancelBreakPrompt
    case reminder
    case blocked
    case quiet
    case ceilingWarning(left: Int)
    case ceiling
    case bedWarning
    case bed
    case lifted(by: String)
    case learnNudge
}

extension Decodable where Self: Encodable {
    /// Decodes saved data laid over this value's defaults, so a field added later doesn't break
    /// data saved or sent by an older version.
    static func tolerant(from data: Data?, defaults: Self) -> Self {
        guard let data,
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(defaults),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return defaults }
        for (key, value) in stored where !(value is NSNull) { merged[key] = value }
        guard let out = try? JSONSerialization.data(withJSONObject: merged),
              let value = try? JSONDecoder().decode(Self.self, from: out) else { return defaults }
        return value
    }
}
