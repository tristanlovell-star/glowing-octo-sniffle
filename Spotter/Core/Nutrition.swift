import Foundation

enum Meal: String, Codable, CaseIterable, Identifiable {
    case breakfast, lunch, dinner, snack
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .breakfast: return "sunrise.fill"
        case .lunch: return "sun.max.fill"
        case .dinner: return "moon.stars.fill"
        case .snack: return "takeoutbag.and.cup.and.straw.fill"
        }
    }

    /// The meal most likely being eaten at this time of day.
    static func likely(at date: Date = Date()) -> Meal {
        switch Calendar.current.component(.hour, from: date) {
        case 4..<11: return .breakfast
        case 11..<15: return .lunch
        case 17..<22: return .dinner
        default: return .snack
        }
    }
}

/// One thing on the plate, as estimated or typed in.
struct FoodItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var portion: String = ""
    var calories: Int
    var protein: Int = 0
    var carbs: Int = 0
    var fat: Int = 0
}

/// A logged meal or snack.
struct FoodEntry: Codable, Identifiable, Hashable {
    enum Source: String, Codable { case photo, described, manual }

    var id = UUID()
    var date = Date()
    var meal: Meal = .snack
    var name: String
    var items: [FoodItem] = []
    /// How much of the estimated amount was eaten (0.5 = half).
    var portion: Double = 1
    var photoFile: String?
    var note: String = ""
    var source: Source = .manual
    /// "low", "medium" or "high" for AI estimates.
    var confidence: String?

    private func total(_ value: (FoodItem) -> Int) -> Int {
        Int((Double(items.map(value).reduce(0, +)) * portion).rounded())
    }
    var calories: Int { total(\.calories) }
    var protein: Int { total(\.protein) }
    var carbs: Int { total(\.carbs) }
    var fat: Int { total(\.fat) }
}

/// Energy burned on one day, from Apple Health.
struct DayEnergy: Codable, Hashable, Identifiable {
    var day: Date
    var active: Double
    /// Resting (basal) energy; nil when Health has none for the day.
    var resting: Double?
    var id: Date { day }
}

struct NutritionSettings: Codable, Hashable {
    /// A calorie target the user typed in; nil means "work it out for me".
    var manualCalorieTarget: Int?
}

/// Calorie and protein targets, and the daily arithmetic.
enum Nutrition {
    struct Targets: Hashable {
        var calories: Int
        var protein: Int?
        /// Estimated calories burned on a typical day (resting + active).
        var maintenance: Int
        var explanation: String
    }

    /// Resting energy from body size (Mifflin-St Jeor, averaged across sexes), for when Health has no figure.
    static func estimatedResting(profile: Profile) -> Double {
        let weight = profile.weightKg ?? 78
        let height = profile.heightCm ?? 172
        let age = Double(profile.age ?? 35)
        return 10 * weight + 6.25 * height - 5 * age - 78
    }

    /// Typical daily burn: the average of recent complete days from Health, else an estimate.
    static func maintenance(profile: Profile, energy: [DayEnergy], now: Date = Date()) -> (value: Double, measured: Bool) {
        let today = Calendar.current.startOfDay(for: now)
        let fallback = estimatedResting(profile: profile)
        let complete = energy.filter { $0.day < today && $0.active > 0 }.suffix(14)
        guard complete.count >= 3 else { return (fallback * 1.45, false) }
        let total = complete.map { ($0.resting ?? fallback) + $0.active }.reduce(0, +)
        return (total / Double(complete.count), true)
    }

    static func targets(profile: Profile, settings: NutritionSettings, energy: [DayEnergy], now: Date = Date()) -> Targets {
        let base = maintenance(profile: profile, energy: energy, now: now)
        let (adjustment, aim): (Double, String) = {
            switch profile.goal {
            case .loseFat: return (-0.18, "about 18% under, to lose roughly half a kilo a week")
            case .buildMuscle: return (0.08, "about 8% over, enough to build muscle without much fat")
            case .getStronger: return (0.04, "slightly over, to fuel heavy lifting")
            case .generalFitness: return (0, "level with what you burn")
            }
        }()
        let computed = Int(((base.value * (1 + adjustment)) / 10).rounded()) * 10
        let source = base.measured
            ? "You burn about \(Int(base.value.rounded())) kcal a day (Apple Health, recent average)."
            : "You burn roughly \(Int(base.value.rounded())) kcal a day (estimated from your size until Apple Health has a few days of data)."
        var explanation = "\(source) For \(profile.goal.phrase) the target is \(aim)."
        var calories = computed
        if let manual = settings.manualCalorieTarget, manual > 0 {
            calories = manual
            explanation = "\(source) You've set your own target; Spotter would suggest \(computed)."
        }
        let protein = profile.weightKg.map { Int(($0 * (profile.goal == .loseFat ? 2.0 : 1.8)).rounded()) }
        return Targets(calories: calories, protein: protein, maintenance: Int(base.value.rounded()), explanation: explanation)
    }

    static func entries(_ food: [FoodEntry], on day: Date) -> [FoodEntry] {
        food.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
    }

    struct DaySummary: Identifiable, Hashable {
        var day: Date
        var eaten: Int
        var burned: Int?
        var id: Date { day }
    }

    /// The last `days` days: what was eaten and what was burned. Days with nothing logged have eaten = 0.
    static func history(food: [FoodEntry], energy: [DayEnergy], profile: Profile, days: Int = 14, now: Date = Date()) -> [DaySummary] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let fallback = estimatedResting(profile: profile)
        return (0..<days).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let eaten = entries(food, on: day).map(\.calories).reduce(0, +)
            let burn = energy.first { calendar.isDate($0.day, inSameDayAs: day) }
            return DaySummary(day: day, eaten: eaten, burned: burn.map { Int((($0.resting ?? fallback) + $0.active).rounded()) })
        }
    }

    /// Average daily balance (eaten minus burned) over complete, logged days; nil with fewer than three.
    static func averageBalance(_ history: [DaySummary], now: Date = Date()) -> (balance: Int, days: Int, intake: Int)? {
        let today = Calendar.current.startOfDay(for: now)
        // A day with under 800 kcal logged is almost certainly a partly-logged day, not a real one.
        let usable = history.filter { $0.day < today && $0.eaten >= 800 && $0.burned != nil }
        guard usable.count >= 3 else { return nil }
        let balance = usable.map { $0.eaten - ($0.burned ?? 0) }.reduce(0, +) / usable.count
        let intake = usable.map(\.eaten).reduce(0, +) / usable.count
        return (balance, usable.count, intake)
    }

    /// A few lines for the AI coach.
    static func coachLines(food: [FoodEntry], energy: [DayEnergy], profile: Profile, settings: NutritionSettings,
                           now: Date = Date()) -> [String] {
        guard !food.isEmpty else { return [] }
        let goals = targets(profile: profile, settings: settings, energy: energy, now: now)
        var lines = ["Calorie target \(goals.calories) kcal/day" + (goals.protein.map { ", protein target \($0) g" } ?? "")
                     + ". Typical daily burn \(goals.maintenance) kcal."]
        let today = entries(food, on: now)
        if !today.isEmpty {
            lines.append("Eaten today so far: \(today.map(\.calories).reduce(0, +)) kcal, \(today.map(\.protein).reduce(0, +)) g protein — "
                         + today.map { "\($0.name) (\($0.calories))" }.joined(separator: ", "))
        }
        let past = history(food: food, energy: energy, profile: profile, now: now)
        if let average = averageBalance(past, now: now) {
            lines.append("Over \(average.days) fully logged recent days: average intake \(average.intake) kcal, average balance \(average.balance > 0 ? "+" : "")\(average.balance) kcal/day vs burn.")
        }
        let logged = past.filter { $0.eaten >= 800 }
        let proteinDays = logged.map { day in entries(food, on: day.day).map(\.protein).reduce(0, +) }
        if !proteinDays.isEmpty {
            lines.append("Average protein on logged days: \(proteinDays.reduce(0, +) / proteinDays.count) g.")
        }
        return lines
    }
}
