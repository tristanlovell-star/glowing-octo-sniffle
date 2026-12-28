import Foundation

/// Chooses what to suggest at a break. Plain rules, no network: lean toward whichever of moving
/// and learning is further behind today, keep it calm in the evening, and say why.
enum ScreenIdeas {
    enum Lean: String { case move, mind, mix, calm }

    struct Context {
        var age = 10
        var windDown = false
        var daylight = true
        var steps = 0
        var stepsGoal = 8000
        var exercise = 0
        var exerciseGoal = 60
        /// A workout in the last two hours.
        var recentWorkout = false
        /// False on an iPad, which has no steps or exercise of its own to go by.
        var hasMovementData = true
        var learn = 0
        var learnTarget = 30
        var learnBlock = 10
        /// True when a parent has put apps in Create and learn on this device.
        var hasLearnApps = true
        /// Fraction of the waking day gone, 0 to 1.
        var dayFraction = 0.5
        var lastShown: [String] = []
        var skips: [String: Int] = [:]
    }

    struct Idea: Identifiable, Hashable {
        var activity: ScreenActivity
        /// Done on the device, in a Create and learn app, and timed by it.
        var onScreen = false
        var id: String { activity.id }
    }

    static let learnBlockID = "learn-block"

    static func learnBlock(minutes: Int) -> ScreenActivity {
        ScreenActivity(id: learnBlockID, title: "\(minutes) minutes in a Create and learn app", emoji: "🧠", kind: .mind, minutes: minutes)
    }

    static let builtIn: [ScreenActivity] = [
        ScreenActivity(id: "walk", title: "Walk around the block", emoji: "🚶", kind: .move, minutes: 15, outdoor: true),
        ScreenActivity(id: "bike", title: "Bike or scooter ride", emoji: "🚲", kind: .move, minutes: 20, outdoor: true),
        ScreenActivity(id: "ball", title: "Kick or shoot a ball", emoji: "⚽️", kind: .move, minutes: 15, outdoor: true),
        ScreenActivity(id: "tramp", title: "Trampoline or skipping", emoji: "🤸", kind: .move, minutes: 10, outdoor: true),
        ScreenActivity(id: "swim", title: "Ask a grown-up for a swim", emoji: "🏊", kind: .move, minutes: 30, outdoor: true, withGrownUp: true),
        ScreenActivity(id: "dance", title: "Dance to three songs", emoji: "💃", kind: .move, minutes: 10),
        ScreenActivity(id: "pet", title: "Play with or walk the pet", emoji: "🐕", kind: .move, minutes: 15, outdoor: true),
        ScreenActivity(id: "read", title: "Read a book", emoji: "📖", kind: .calm, minutes: 15),
        ScreenActivity(id: "draw", title: "Draw or colour something", emoji: "✏️", kind: .calm, minutes: 15),
        ScreenActivity(id: "lego", title: "Build something", emoji: "🧱", kind: .mind, minutes: 20),
        ScreenActivity(id: "puzzle", title: "Puzzle or board game", emoji: "🧩", kind: .mind, minutes: 20),
        ScreenActivity(id: "music", title: "Practise your instrument", emoji: "🎹", kind: .mind, minutes: 15),
        ScreenActivity(id: "write", title: "Write a story or a letter", emoji: "📝", kind: .mind, minutes: 15, minAge: 7),
        ScreenActivity(id: "cook", title: "Help make a meal or a snack", emoji: "🥕", kind: .help, minutes: 20, withGrownUp: true),
        ScreenActivity(id: "tidy", title: "Tidy your room", emoji: "🧹", kind: .help, minutes: 10),
        ScreenActivity(id: "stretch", title: "Stretch for five minutes", emoji: "🧘", kind: .calm, minutes: 5),
        ScreenActivity(id: "tomorrow", title: "Get ready for tomorrow", emoji: "🎒", kind: .calm, minutes: 10),
        ScreenActivity(id: "bed", title: "Head to bed with a book", emoji: "🛏️", kind: .calm, minutes: 20),
    ]

    /// Which way to lean, and a line saying why.
    static func lean(_ c: Context) -> (Lean, String) {
        if c.windDown { return (.calm, "It's nearly bedtime, so here are some calm ideas.") }
        let exerciseDone = c.exerciseGoal > 0 ? Double(c.exercise) / Double(c.exerciseGoal) : 1
        let stepsDone = c.stepsGoal > 0 ? Double(c.steps) / Double(c.stepsGoal) : 1
        let moveDone = max(exerciseDone, stepsDone)
        let learnDone = c.learnTarget > 0 ? Double(c.learn) / Double(c.learnTarget) : 1
        let learnLeft = max(0, c.learnTarget - c.learn)
        if !c.hasMovementData {
            return learnLeft > 0 ? (.mind, "\(learnLeft) learning minutes to go today.") : (.mix, "A bit of everything: pick what you feel like.")
        }
        if c.recentWorkout || exerciseDone >= 1.5 {
            return (.mind, learnLeft > 0 ? "Big day of sport already: try \(min(c.learnBlock, learnLeft)) minutes of learning." : "Big day of sport already: something for your brain this time.")
        }
        if moveDone >= 1 {
            return (.mind, learnLeft > 0 ? "Moving's done for today. \(learnLeft) learning minutes to go." : "Moving and learning are both done. Pick anything you like!")
        }
        // Behind on moving for this time of day.
        if moveDone < c.dayFraction * 0.8, moveDone <= learnDone {
            let stepsLeft = max(0, c.stepsGoal - c.steps)
            let minutesLeft = max(0, c.exerciseGoal - c.exercise)
            if minutesLeft > 0, minutesLeft <= 20 { return (.move, "Only \(minutesLeft) active minutes to finish Get moving.") }
            if stepsLeft > 0, stepsLeft <= 2500 { return (.move, "\(stepsLeft.formatted()) steps to finish Step it up: a walk does it.") }
            return (.move, "You've been sitting a while: time to get moving.")
        }
        if learnDone < 1, learnDone < moveDone {
            return (.mind, "\(learnLeft) learning minutes to go today.")
        }
        return (.mix, "A bit of everything: pick what you feel like.")
    }

    static func allowed(_ activity: ScreenActivity, _ c: Context) -> Bool {
        if activity.minAge > c.age { return false }
        if activity.outdoor, !c.daylight { return false }
        // Nothing energetic or outdoors once wind-down starts.
        if c.windDown, activity.kind == .move || activity.outdoor { return false }
        return true
    }

    /// Three ideas and the reason. `turn` moves on to different ones for "something else".
    static func choose(from list: [ScreenActivity], context c: Context, turn: Int = 0) -> (ideas: [Idea], why: String) {
        let (leaning, why) = Self.lean(c)
        let pool = (list.isEmpty ? builtIn : list).filter { allowed($0, c) }
        func score(_ activity: ScreenActivity) -> Double {
            var value: Double
            switch (leaning, activity.kind) {
            case (.move, .move): value = 3
            case (.mind, .mind): value = 3
            case (.mind, .calm), (.mind, .help): value = 2
            case (.calm, .calm): value = 3
            case (.calm, _): value = 1.5
            case (.mix, _): value = 2
            default: value = 1
            }
            value -= Double(min(c.skips[activity.id] ?? 0, 6)) * 0.3
            if c.lastShown.contains(activity.id) { value -= 2.5 }
            return value
        }
        // Stable order: by score, then by a rotation that changes with each "something else".
        let ranked = pool.enumerated().sorted { a, b in
            let (x, y) = (score(a.element), score(b.element))
            if x != y { return x > y }
            let n = max(pool.count, 1)
            return (a.offset + n - turn % n) % n < (b.offset + n - turn % n) % n
        }.map(\.element)
        let start = pool.isEmpty ? 0 : (turn * 3) % max(ranked.count, 1)
        var picked = Array((ranked[start...] + ranked[..<start]).prefix(3)).map { Idea(activity: $0) }

        // A learning block on the device is always on offer when there are learning apps: first when
        // leaning toward the mind, otherwise in the last spot. It still counts after wind-down.
        if c.hasLearnApps {
            let block = Idea(activity: learnBlock(minutes: c.learnBlock), onScreen: true)
            if leaning == .mind, c.learn < c.learnTarget {
                picked = [block] + picked.prefix(2)
            } else {
                picked = Array(picked.prefix(2)) + [block]
            }
        }
        // When leaning mixed, make sure there's one of each where the list allows.
        if leaning == .mix, !picked.contains(where: { $0.activity.kind == .move }),
           let mover = ranked.first(where: { $0.kind == .move }), picked.count >= 2 {
            picked[0] = Idea(activity: mover)
        }
        return (picked, why)
    }
}
