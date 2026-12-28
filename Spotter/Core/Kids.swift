import Foundation

/// Whether this phone is set up for a grown-up (the full gym and food app) or a kid.
enum AppMode: String, Codable { case adult, kid }

struct KidProfile: Codable, Hashable {
    var name = ""
    var age = 9
    var avatar = "🦊"
    /// Set by a parent during setup; opens the grown-ups area.
    var parentPIN = ""
    var stepsGoal = 10_000
    var activeMinutesGoal = 60
    var sleepHoursGoal = 9.5
    var waterGoal = 5
    /// The look the kid picked for their screens. Optional so data saved before this existed still loads.
    var theme: String?
    /// A photo of their own to use as the background instead of a theme.
    var backgroundPhoto: String?
}

/// Background looks a kid can choose from.
enum KidTheme: String, CaseIterable, Identifiable {
    case plain, sky, sunset, forest, ocean, candy, space
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// One day of a kid's habits. Activity numbers are copied in from Apple Health.
struct KidDay: Codable, Hashable, Identifiable {
    var day: Date
    var steps = 0
    /// Minutes of exercise from the Apple Watch; nil when there's no Watch data for the day.
    var activeMinutes: Int?
    var sleepHours: Double?
    var water = 0
    var playedOutside = false
    /// Ticked by hand when there's no sleep data from a Watch.
    var bedOnTime = false
    /// Ticked by hand when there's no Watch to count active minutes.
    var activeByHand = false
    var id: Date { day }
}

enum FoodGroup: String, Codable, CaseIterable, Identifiable {
    case vegetables, fruit, protein, grains, dairy, sometimes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .vegetables: return "Veg"
        case .fruit: return "Fruit"
        case .protein: return "Protein"
        case .grains: return "Grains"
        case .dairy: return "Dairy"
        case .sometimes: return "Sometimes food"
        }
    }
    var emoji: String {
        switch self {
        case .vegetables: return "🥦"
        case .fruit: return "🍎"
        case .protein: return "🍗"
        case .grains: return "🍞"
        case .dairy: return "🥛"
        case .sometimes: return "🍪"
        }
    }
}

/// A photo of a meal, looked at for what's on the plate rather than how many calories it has.
struct PlateCheck: Codable, Identifiable, Hashable {
    enum Portion: String, Codable { case small, justRight, large }

    var id = UUID()
    var date = Date()
    var meal: Meal = .snack
    var photoFile: String?
    var title: String
    var foods: [String] = []
    var groups: [FoodGroup] = []
    var portion: Portion = .justRight
    var cheer = ""
    var tip = ""
    /// Estimated energy, kept for the grown-ups area only. Never shown to the kid.
    var calories: Int?

    var hasVegOrFruit: Bool { groups.contains(.vegetables) || groups.contains(.fruit) }
}

struct RewardSettings: Codable, Hashable {
    /// Pocket money for 100 points, which is a good week.
    var dollarsPer100 = 10.0
    var weeklyCap = 15.0
}

struct Payout: Codable, Hashable, Identifiable {
    var weekStart: Date
    var points: Int
    var amount: Double
    var paidAt = Date()
    var id: Date { weekStart }
}

/// Bonus points for finishing a challenge a grown-up set.
struct KidBonus: Codable, Hashable, Identifiable {
    /// The challenge's id on the family server.
    var id: String
    var day: Date
    var title: String
    var emoji: String
    var points: Int
    /// Who set it, e.g. "Dad".
    var from: String
}

/// The game: quests, points, streaks, badges and pocket money.
/// Points reward doing the habit and logging it honestly. Nothing here rewards eating less or weighing less.
enum KidGame {
    struct Quest: Identifiable, Hashable {
        enum Kind: String { case active, steps, plates, colour, water, sleep, outside, bonus }
        var kind: Kind
        var title: String
        var detail: String
        var emoji: String
        var points: Int
        var earned: Int
        var progress: Double
        var id: String { kind.rawValue }
        var done: Bool { earned >= points }
    }

    static func quests(day: KidDay, plates: [PlateCheck], profile: KidProfile) -> [Quest] {
        func tiered(_ value: Double, _ goal: Double, _ points: Int) -> (earned: Int, progress: Double) {
            let progress = goal > 0 ? min(value / goal, 1) : 0
            return (progress >= 1 ? points : progress >= 0.5 ? points / 2 : 0, progress)
        }
        var out: [Quest] = []

        if let minutes = day.activeMinutes {
            let result = tiered(Double(minutes), Double(profile.activeMinutesGoal), 4)
            out.append(Quest(kind: .active, title: "Get moving", detail: "\(minutes) of \(profile.activeMinutesGoal) active minutes",
                             emoji: "🏃", points: 4, earned: result.earned, progress: result.progress))
        } else {
            out.append(Quest(kind: .active, title: "Get moving", detail: "Be active for \(profile.activeMinutesGoal) minutes today",
                             emoji: "🏃", points: 4, earned: day.activeByHand ? 4 : 0, progress: day.activeByHand ? 1 : 0))
        }

        let steps = tiered(Double(day.steps), Double(profile.stepsGoal), 4)
        out.append(Quest(kind: .steps, title: "Step it up", detail: "\(day.steps.formatted()) of \(profile.stepsGoal.formatted()) steps",
                         emoji: "👟", points: 4, earned: steps.earned, progress: steps.progress))

        let logged = min(plates.count, 4)
        out.append(Quest(kind: .plates, title: "Snap your plates", detail: "\(logged) of 4 meals and snacks checked",
                         emoji: "📸", points: 4, earned: logged, progress: Double(logged) / 4))

        let colourful = min(plates.filter(\.hasVegOrFruit).count, 3)
        out.append(Quest(kind: .colour, title: "Eat a rainbow", detail: "\(colourful) of 3 plates with veg or fruit",
                         emoji: "🌈", points: 3, earned: colourful, progress: Double(colourful) / 3))

        let water = min(Double(day.water) / Double(max(profile.waterGoal, 1)), 1)
        out.append(Quest(kind: .water, title: "Water power", detail: "\(day.water) of \(profile.waterGoal) glasses",
                         emoji: "💧", points: 1, earned: water >= 1 ? 1 : 0, progress: water))

        if let hours = day.sleepHours {
            let ok = hours >= profile.sleepHoursGoal
            out.append(Quest(kind: .sleep, title: "Sleep like a champion", detail: String(format: "%.1f of %.1f hours last night", hours, profile.sleepHoursGoal),
                             emoji: "😴", points: 2, earned: ok ? 2 : 0, progress: min(hours / profile.sleepHoursGoal, 1)))
        } else {
            out.append(Quest(kind: .sleep, title: "Sleep like a champion", detail: "In bed on time last night",
                             emoji: "😴", points: 2, earned: day.bedOnTime ? 2 : 0, progress: day.bedOnTime ? 1 : 0))
        }

        out.append(Quest(kind: .outside, title: "Play outside", detail: "Sport, bike, park, pool — anything outdoors",
                         emoji: "⚽️", points: 1, earned: day.playedOutside ? 1 : 0, progress: day.playedOutside ? 1 : 0))

        let finished = out.filter(\.done).count
        out.append(Quest(kind: .bonus, title: "All-rounder bonus", detail: "\(min(finished, 5)) of 5 quests finished",
                         emoji: "⭐️", points: 2, earned: finished >= 5 ? 2 : 0, progress: min(Double(finished) / 5, 1)))
        return out
    }

    static let maxPerDay = 21

    /// Points from the day's quests alone.
    static func questPoints(on day: Date, data: AppData) -> Int {
        let record = data.kidDays.first { Calendar.current.isDate($0.day, inSameDayAs: day) }
            ?? KidDay(day: Calendar.current.startOfDay(for: day))
        let plates = data.plates.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
        return quests(day: record, plates: plates, profile: data.kid).map(\.earned).reduce(0, +)
    }

    /// Bonus points from challenges finished that day.
    static func bonusPoints(on day: Date, data: AppData) -> Int {
        data.kidBonuses.filter { Calendar.current.isDate($0.day, inSameDayAs: day) }.map(\.points).reduce(0, +)
    }

    /// Everything earned that day: quests plus challenge bonuses.
    static func points(on day: Date, data: AppData) -> Int {
        questPoints(on: day, data: data) + bonusPoints(on: day, data: data)
    }

    /// A line a kid sees when they tap a quest: why it's worth doing, in their words.
    static func tip(_ kind: Quest.Kind) -> String {
        switch kind {
        case .active: return "Moving makes your heart and muscles stronger. Running, dancing, swimming and bike rides all count."
        case .steps: return "Every step counts: walking the dog, playing at lunch, taking the stairs."
        case .plates: return "Snap every meal and snack, even treats. Being honest is what earns the point."
        case .colour: return "Different colours have different goodies inside. How many colours can you eat today?"
        case .water: return "Your brain is mostly water! A glass with each meal and one after playing keeps you sharp."
        case .sleep: return "You grow while you sleep, and it's when your brain files away what you learned today."
        case .outside: return "Fresh air and sunshine are good for your eyes, your mood and your sleep."
        case .bonus: return "Finish any five quests today to grab the bonus."
        }
    }

    /// The mystery chest opens once a day after this many quests are finished.
    static let chestNeeds = 3

    /// Every sticker there is to collect.
    static let stickerBook = ["🦄", "🐉", "🦖", "🦈", "🐙", "🦋", "🐝", "🦜", "🐢", "🦔", "🦥", "🦦",
                              "🚀", "🛸", "🪐", "🌙", "☄️", "🌋", "🏝️", "🌵", "🍄", "🌻", "🍀", "❄️",
                              "🏰", "🎡", "🎢", "⛵️", "🚂", "🚁", "🏎️", "🛼", "🪁", "🎯", "🎨", "🥁",
                              "🧩", "🔮", "💎", "🧲", "🔭", "🧪", "🏅", "🎖️", "👑", "🪄", "🌈", "⚡️"]

    /// Picks a sticker for the chest: a new one while there are any left.
    static func nextSticker(owned: [String]) -> String {
        let missing = stickerBook.filter { !owned.contains($0) }
        return (missing.isEmpty ? stickerBook : missing).randomElement() ?? "🌟"
    }

    /// Monday of the week containing `date`.
    static func weekStart(_ date: Date) -> Date {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? Calendar.current.startOfDay(for: date)
    }

    static func weekPoints(starting weekStart: Date, data: AppData) -> Int {
        (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: weekStart) }
            .map { points(on: $0, data: data) }
            .reduce(0, +)
    }

    /// Pocket money earned for a number of points: 100 points is the "good week" amount, with a cap.
    static func dollars(points: Int, rewards: RewardSettings) -> Double {
        let raw = Double(points) / 100 * rewards.dollarsPer100
        return (min(raw, rewards.weeklyCap) * 20).rounded() / 20
    }

    /// Days in a row (ending today or yesterday) with at least 8 points.
    static func streak(data: AppData, now: Date = Date()) -> Int {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: now)
        if points(on: day, data: data) < 8 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var count = 0
        while points(on: day, data: data) >= 8, count < 400 {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    static func totalPoints(data: AppData) -> Int {
        var days = Set(data.kidDays.map { Calendar.current.startOfDay(for: $0.day) })
        days.formUnion(data.plates.map { Calendar.current.startOfDay(for: $0.date) })
        days.formUnion(data.kidBonuses.map { Calendar.current.startOfDay(for: $0.day) })
        return days.map { points(on: $0, data: data) }.reduce(0, +)
    }

    /// Every 150 points is a new level.
    static func level(total: Int) -> (level: Int, into: Int, size: Int) {
        (total / 150 + 1, total % 150, 150)
    }

    struct Badge: Identifiable, Hashable {
        var id: String
        var emoji: String
        var title: String
        var detail: String
        var earned: Bool
    }

    static func badges(data: AppData, now: Date = Date()) -> [Badge] {
        let calendar = Calendar.current
        let dayPoints = Set(data.kidDays.map { calendar.startOfDay(for: $0.day) }).map { questPoints(on: $0, data: data) }
        let bestSteps = data.kidDays.map(\.steps).max() ?? 0
        let rainbowDays = Dictionary(grouping: data.plates.filter(\.hasVegOrFruit)) { calendar.startOfDay(for: $0.date) }
            .values.filter { $0.count >= 3 }.count
        let sleepNights = data.kidDays.filter { ($0.sleepHours ?? 0) >= data.kid.sleepHoursGoal || $0.bedOnTime }.count
        let bestWeek = Set(data.kidDays.map { weekStart($0.day) }).map { weekPoints(starting: $0, data: data) }.max() ?? 0
        let groupsSeen = Set(data.plates.flatMap(\.groups)).subtracting([.sometimes]).count
        // Screen smart: points for doing something else after stepping away from a screen.
        let smart = data.kidBonuses.filter { $0.id.hasPrefix("screen-") }
        let smartDays = Set(smart.map { calendar.startOfDay(for: $0.day) }).sorted()
        var smartRun = 0
        var run = 0
        for (index, day) in smartDays.enumerated() {
            let follows = index > 0 && calendar.date(byAdding: .day, value: 1, to: smartDays[index - 1]) == day
            run = follows ? run + 1 : 1
            smartRun = max(smartRun, run)
        }
        return [
            Badge(id: "first", emoji: "📸", title: "First snap", detail: "Check your first plate", earned: !data.plates.isEmpty),
            Badge(id: "plates25", emoji: "🍽️", title: "Plate pro", detail: "Check 25 plates", earned: data.plates.count >= 25),
            Badge(id: "groups", emoji: "🧺", title: "Full basket", detail: "Eat from all five food groups", earned: groupsSeen >= 5),
            Badge(id: "rainbow", emoji: "🌈", title: "Rainbow week", detail: "Finish Eat a rainbow on 5 days", earned: rainbowDays >= 5),
            Badge(id: "steps", emoji: "👟", title: "Ten thousand", detail: "10,000 steps in a day", earned: bestSteps >= 10_000),
            Badge(id: "steps15", emoji: "🚀", title: "Rocket legs", detail: "15,000 steps in a day", earned: bestSteps >= 15_000),
            Badge(id: "sleep", emoji: "😴", title: "Dream team", detail: "Hit your sleep goal 7 times", earned: sleepNights >= 7),
            Badge(id: "streak7", emoji: "🔥", title: "On fire", detail: "A 7-day streak", earned: streak(data: data, now: now) >= 7),
            Badge(id: "perfect", emoji: "⭐️", title: "Perfect day", detail: "Every quest in one day", earned: dayPoints.contains { $0 >= maxPerDay }),
            Badge(id: "week100", emoji: "🏆", title: "Century", detail: "100 points in a week", earned: bestWeek >= 100),
            Badge(id: "screen1", emoji: "⏸️", title: "Break taker", detail: "Earn your first Screen smart points", earned: !smart.isEmpty),
            Badge(id: "screen5", emoji: "🧘", title: "Screen smart streak", detail: "Screen smart points 5 days in a row", earned: smartRun >= 5),
            Badge(id: "screen50", emoji: "🦉", title: "Wise owl", detail: "50 Screen smart points", earned: smart.map(\.points).reduce(0, +) >= 50),
        ]
    }
}
