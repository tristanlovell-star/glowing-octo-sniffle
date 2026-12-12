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

/// One day's reading from the scales (Apple Health).
struct BodyPoint: Codable, Hashable, Identifiable {
    var day: Date
    var weightKg: Double?
    /// Body fat as a percentage, e.g. 22.5.
    var fatPct: Double?
    var id: Date { day }
}

struct NutritionSettings: Codable, Hashable {
    /// A calorie target the user typed in; nil means "work it out for me".
    var manualCalorieTarget: Int?
    /// The body-fat percentage being aimed for, e.g. 15.
    var targetBodyFat: Double?
    var targetWeightKg: Double?
}

/// Calorie and macro targets, and the daily arithmetic.
enum Nutrition {
    struct Targets: Hashable {
        var calories: Int
        var protein: Int?
        var carbs: Int?
        var fat: Int?
        /// Estimated calories burned on a typical day (resting + active).
        var maintenance: Int
        /// Planned daily shortfall (positive when cutting).
        var deficit: Int
        /// Planned loss per week in kg (0 when not cutting).
        var weeklyLossKg: Double
        var explanation: String
        /// Where this is heading, e.g. "About 14 weeks to 15% body fat".
        var projection: String?
    }

    struct Body: Hashable {
        var weightKg: Double?
        var fatPct: Double?
        var leanKg: Double? {
            guard let weightKg, let fatPct else { return nil }
            return weightKg * (1 - fatPct / 100)
        }
    }

    /// The latest weight and body fat from the scales, falling back to the profile's weight.
    static func current(body: [BodyPoint], profile: Profile) -> Body {
        let sorted = body.sorted { $0.day < $1.day }
        return Body(weightKg: sorted.last { $0.weightKg != nil }?.weightKg ?? profile.weightKg,
                    fatPct: sorted.last { $0.fatPct != nil }?.fatPct)
    }

    /// Resting energy: from lean mass when body fat is known (Katch-McArdle), else from body size (Mifflin-St Jeor).
    static func estimatedResting(profile: Profile, body: Body = Body()) -> Double {
        if let lean = body.leanKg { return 370 + 21.6 * lean }
        let weight = body.weightKg ?? profile.weightKg ?? 78
        let height = profile.heightCm ?? 172
        let age = Double(profile.age ?? 35)
        return 10 * weight + 6.25 * height - 5 * age - 78
    }

    /// Typical daily burn: the average of recent complete days from Health, else an estimate.
    static func maintenance(profile: Profile, energy: [DayEnergy], body: Body = Body(), now: Date = Date()) -> (value: Double, measured: Bool) {
        let today = Calendar.current.startOfDay(for: now)
        let fallback = estimatedResting(profile: profile, body: body)
        let complete = energy.filter { $0.day < today && $0.active > 0 }.suffix(14)
        guard complete.count >= 3 else { return (fallback * 1.45, false) }
        let total = complete.map { ($0.resting ?? fallback) + $0.active }.reduce(0, +)
        return (total / Double(complete.count), true)
    }

    /// Weight change per day (kg) from a straight line through recent weigh-ins; nil without enough of them.
    static func weightTrend(body: [BodyPoint], days: Int = 21, now: Date = Date()) -> Double? {
        let start = now.addingTimeInterval(-Double(days) * 86400)
        let points = body.filter { $0.day >= start && $0.weightKg != nil }.sorted { $0.day < $1.day }
        guard points.count >= 5, let first = points.first, let last = points.last,
              last.day.timeIntervalSince(first.day) >= 10 * 86400 else { return nil }
        let xs = points.map { $0.day.timeIntervalSince(first.day) / 86400 }
        let ys = points.compactMap(\.weightKg)
        let meanX = xs.reduce(0, +) / Double(xs.count)
        let meanY = ys.reduce(0, +) / Double(ys.count)
        let spread = xs.map { ($0 - meanX) * ($0 - meanX) }.reduce(0, +)
        guard spread > 0 else { return nil }
        return zip(xs, ys).map { ($0 - meanX) * ($1 - meanY) }.reduce(0, +) / spread
    }

    /// What you actually burn, worked back from what you ate and what the scales did.
    /// Needs ten fully logged days and a steady run of weigh-ins over the last three weeks.
    static func observedMaintenance(food: [FoodEntry], body: [BodyPoint], now: Date = Date()) -> Double? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let slope = weightTrend(body: body, now: now) else { return nil }
        let intakes = (1...21).compactMap { back -> Int? in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let eaten = entries(food, on: day).map(\.calories).reduce(0, +)
            return eaten >= 800 ? eaten : nil
        }
        guard intakes.count >= 10 else { return nil }
        let intake = Double(intakes.reduce(0, +)) / Double(intakes.count)
        let observed = intake - slope * 7700
        return (1200...4500).contains(observed) ? observed : nil
    }

    static func targets(profile: Profile, settings: NutritionSettings, energy: [DayEnergy],
                        body points: [BodyPoint] = [], food: [FoodEntry] = [], now: Date = Date()) -> Targets {
        let body = current(body: points, profile: profile)
        let health = maintenance(profile: profile, energy: energy, body: body, now: now)
        var burn = health.value
        var source = health.measured
            ? "You burn about \(Int(burn.rounded())) kcal a day (Apple Health, recent average)."
            : "You burn roughly \(Int(burn.rounded())) kcal a day (estimated from your \(body.leanKg != nil ? "lean mass" : "size") until Apple Health has a few days of data)."
        if let observed = observedMaintenance(food: food, body: points, now: now) {
            // Food log + scale trend is the ground truth; Health's figure steadies it.
            burn = health.measured ? (observed + health.value) / 2 : observed
            source = "Your food log and scale trend put your real burn at about \(Int(observed.rounded())) kcal a day"
                + (health.measured ? " (Apple Health says \(Int(health.value.rounded()))); Spotter uses the midpoint, \(Int(burn.rounded()))." : ".")
        }

        let weight = body.weightKg
        let wantsLeaner = settings.targetBodyFat.map { goal in body.fatPct.map { goal < $0 - 0.2 } ?? true } ?? false
        let wantsLighter = settings.targetWeightKg.map { goal in weight.map { goal < $0 - 0.3 } ?? false } ?? false
        let cutting = profile.goal == .loseFat || wantsLeaner || wantsLighter

        var deficit = 0.0
        var weekly = 0.0
        var aim: String
        if cutting {
            // Leaner people lose fat more slowly without losing muscle, so the rate scales with body fat.
            let rate: Double
            switch body.fatPct ?? 22 {
            case 25...: rate = 0.8
            case 18..<25: rate = 0.6
            case 12..<18: rate = 0.45
            default: rate = 0.3
            }
            weekly = (weight ?? 80) * rate / 100
            deficit = min(weekly * 7700 / 7, burn * 0.25)
            weekly = deficit * 7 / 7700
            aim = String(format: "To lose fat while keeping muscle the plan is about %.1f kg a week (%.1f%% of body weight%@), a deficit of %d kcal a day.",
                         weekly, rate, body.fatPct != nil ? String(format: ", set for %.0f%% body fat", body.fatPct ?? 0) : "", Int(deficit.rounded()))
        } else {
            let surplus: Double = profile.goal == .buildMuscle ? 0.08 : profile.goal == .getStronger ? 0.04 : 0
            deficit = -burn * surplus
            aim = surplus > 0 ? "For \(profile.goal.phrase) the target is \(Int(surplus * 100))% above that." : "The target is level with that."
        }

        let computed = Int(((burn - deficit) / 10).rounded()) * 10
        var calories = computed
        if let manual = settings.manualCalorieTarget, manual > 0 {
            calories = manual
            aim += " You've set your own calorie target; Spotter would suggest \(computed)."
        }

        // Protein from lean mass when known (it's what protein maintains), else from body weight.
        var protein: Int?
        if let lean = body.leanKg {
            protein = Int((lean * (cutting ? 2.4 : 2.0)).rounded())
        } else if let weight {
            protein = Int((weight * (cutting ? 2.0 : 1.8)).rounded())
        }
        var fat: Int?
        var carbs: Int?
        if let protein, let weight {
            let fatGrams = max(Int((weight * (cutting ? 0.8 : 1.0)).rounded()), Int(Double(calories) * 0.2 / 9))
            fat = fatGrams
            carbs = max((calories - protein * 4 - fatGrams * 9) / 4, 50)
        }

        // How long to the goal, assuming the loss is fat and lean mass is kept.
        var projection: String?
        if cutting, weekly > 0.05, let weight {
            var goalWeight = settings.targetWeightKg
            var goalText = settings.targetWeightKg.map { String(format: "%.1f kg", $0) }
            if let lean = body.leanKg, let goalFat = settings.targetBodyFat, goalFat < 100 {
                let atGoalFat = lean / (1 - goalFat / 100)
                if goalWeight == nil || atGoalFat < (goalWeight ?? 0) {
                    goalWeight = atGoalFat
                    goalText = String(format: "%.0f%% body fat (about %.1f kg)", goalFat, atGoalFat)
                }
            }
            if let goalWeight, let goalText, goalWeight < weight {
                let weeks = (weight - goalWeight) / weekly
                let date = now.addingTimeInterval(weeks * 7 * 86400)
                projection = String(format: "About %.0f weeks to %@ at this pace — around %@.", weeks.rounded(.up), goalText,
                                    date.formatted(.dateTime.day().month(.wide).year()))
            }
        }

        return Targets(calories: calories, protein: protein, carbs: carbs, fat: fat, maintenance: Int(burn.rounded()),
                       deficit: Int(deficit.rounded()), weeklyLossKg: weekly, explanation: "\(source) \(aim)",
                       projection: projection)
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
    static func history(food: [FoodEntry], energy: [DayEnergy], profile: Profile, body: [BodyPoint] = [],
                        days: Int = 14, now: Date = Date()) -> [DaySummary] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let fallback = estimatedResting(profile: profile, body: current(body: body, profile: profile))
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
                           body: [BodyPoint] = [], now: Date = Date()) -> [String] {
        let now_ = current(body: body, profile: profile)
        guard !food.isEmpty || now_.fatPct != nil else { return [] }
        let goals = targets(profile: profile, settings: settings, energy: energy, body: body, food: food, now: now)
        var lines: [String] = []
        if let fat = now_.fatPct, let weight = now_.weightKg, let lean = now_.leanKg {
            lines.append(String(format: "Body composition (scales): %.1f kg, %.1f%% body fat, %.1f kg lean mass.", weight, fat, lean))
        }
        if let goal = settings.targetBodyFat { lines.append(String(format: "Goal: %.0f%% body fat.", goal)) }
        if let goal = settings.targetWeightKg { lines.append(String(format: "Goal weight: %.1f kg.", goal)) }
        if let slope = weightTrend(body: body, now: now) {
            lines.append(String(format: "Weight trend over the last 3 weeks: %+.2f kg per week.", slope * 7))
        }
        lines.append("Daily targets: \(goals.calories) kcal"
                     + (goals.protein.map { ", protein \($0) g" } ?? "") + (goals.carbs.map { ", carbs \($0) g" } ?? "")
                     + (goals.fat.map { ", fat \($0) g" } ?? "") + ". \(goals.explanation)")
        if let projection = goals.projection { lines.append(projection) }
        let today = entries(food, on: now)
        if !today.isEmpty {
            lines.append("Eaten today so far: \(today.map(\.calories).reduce(0, +)) kcal, \(today.map(\.protein).reduce(0, +)) g protein — "
                         + today.map { "\($0.name) (\($0.calories))" }.joined(separator: ", "))
        }
        let past = history(food: food, energy: energy, profile: profile, body: body, now: now)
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
