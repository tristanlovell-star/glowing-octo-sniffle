import Foundation

/// Suggests what to eat next from meals you've logged before, sized to what's left of today's targets.
enum MealPlanner {
    struct Suggestion: Identifiable, Hashable {
        var entry: FoodEntry
        /// How much of the original to have (1 = the same as last time).
        var portion: Double
        var timesLogged: Int
        var id: UUID { entry.id }

        var calories: Int { scaled.calories }
        var protein: Int { scaled.protein }

        /// The entry as it would be logged now.
        var scaled: FoodEntry {
            var copy = entry
            copy.portion = entry.portion * portion
            return copy
        }

        var portionText: String {
            switch portion {
            case 1: return "Same as usual"
            case 0.5: return "Half your usual"
            case 0.75: return "¾ of your usual"
            case 1.25: return "A bit more than usual"
            case 1.5: return "One and a half times usual"
            default: return String(format: "%g× usual", portion)
            }
        }
    }

    struct Plan: Hashable {
        var meal: Meal
        var remainingCalories: Int
        var remainingProtein: Int?
        /// Calories to aim for at the next meal.
        var budget: Int
        var proteinAim: Int?
        var headline: String
        var detail: String
        var suggestions: [Suggestion]
    }

    /// Which meal comes next, given the time and what's already been logged today.
    static func nextMeal(eaten: [FoodEntry], now: Date = Date()) -> Meal {
        let hour = Calendar.current.component(.hour, from: now)
        let had = Set(eaten.map(\.meal))
        if hour < 11 && !had.contains(.breakfast) { return .breakfast }
        if hour < 15 && !had.contains(.lunch) { return .lunch }
        if hour >= 15 && hour < 17 && !had.contains(.snack) { return .snack }
        if hour < 22 && !had.contains(.dinner) { return .dinner }
        return .snack
    }

    /// The share of a day's calories you usually eat at each meal, from your history.
    static func shares(food: [FoodEntry]) -> [Meal: Double] {
        var totals: [Meal: Double] = [:]
        for entry in food { totals[entry.meal, default: 0] += Double(entry.calories) }
        let sum = totals.values.reduce(0, +)
        guard sum > 3000 else { return [.breakfast: 0.25, .lunch: 0.3, .dinner: 0.35, .snack: 0.1] }
        var out: [Meal: Double] = [:]
        for meal in Meal.allCases { out[meal] = max((totals[meal] ?? 0) / sum, 0.05) }
        return out
    }

    static func plan(food: [FoodEntry], targets: Nutrition.Targets, now: Date = Date()) -> Plan {
        let today = Nutrition.entries(food, on: now)
        let eaten = today.map(\.calories).reduce(0, +)
        let eatenProtein = today.map(\.protein).reduce(0, +)
        let remaining = targets.calories - eaten
        let remainingProtein = targets.protein.map { max($0 - eatenProtein, 0) }
        let meal = nextMeal(eaten: today, now: now)

        // Split what's left across the meals still to come, in your usual proportions.
        let split = shares(food: food)
        let had = Set(today.map(\.meal))
        let order: [Meal] = [.breakfast, .lunch, .snack, .dinner]
        let position = order.firstIndex(of: meal) ?? 0
        var upcoming = order[position...].filter { $0 == meal || !had.contains($0) }
        if meal == .snack && Calendar.current.component(.hour, from: now) >= 21 { upcoming = [.snack] }
        let weight = upcoming.map { split[$0] ?? 0.1 }.reduce(0, +)
        let share = weight > 0 ? (split[meal] ?? 0.1) / weight : 1
        let budget = max(Int(Double(remaining) * share), 0)
        let proteinAim = remainingProtein.map { Int(Double($0) * share) }

        let history = food.filter { !Calendar.current.isDate($0.date, inSameDayAs: now) }
        let suggestions = remaining > 80
            ? rank(history: history, meal: meal, budget: budget, proteinAim: proteinAim)
            : lightOptions(history: history)

        let headline: String
        let detail: String
        let later = upcoming.filter { $0 != meal }.map { $0.title.lowercased() }
        if remaining <= 80 {
            headline = remaining < -80 ? "You're \(-remaining) kcal over today" : "You've hit today's target"
            detail = remainingProtein.map { $0 > 15 ? "You're still \($0) g short on protein. If you're hungry, go for something lean." : "Protein's covered too. If you're hungry, keep it light." }
                ?? "If you're hungry, keep it light."
        } else {
            headline = "\(meal.title): aim for about \(roundTo(budget, 50)) kcal"
            var text = "\(remaining) kcal left today"
            if let remainingProtein { text += " and \(remainingProtein) g of protein to go" }
            text += later.isEmpty ? "." : ", with \(later.joined(separator: " and ")) still to come."
            if let proteinAim, proteinAim >= 25 { text += " Try to get around \(roundTo(proteinAim, 5)) g of protein in this one." }
            detail = text
        }
        return Plan(meal: meal, remainingCalories: remaining, remainingProtein: remainingProtein, budget: budget,
                    proteinAim: proteinAim, headline: headline, detail: detail, suggestions: suggestions)
    }

    private static func roundTo(_ value: Int, _ step: Int) -> Int {
        Int((Double(value) / Double(step)).rounded()) * step
    }

    /// Distinct meals from history, most recent version of each, with how often they were logged.
    private static func distinct(_ history: [FoodEntry]) -> [(entry: FoodEntry, count: Int, usual: Meal)] {
        var groups: [String: [FoodEntry]] = [:]
        for entry in history where entry.calories > 0 {
            groups[entry.name.lowercased().trimmingCharacters(in: .whitespaces), default: []].append(entry)
        }
        return groups.values.compactMap { group in
            guard let latest = group.max(by: { $0.date < $1.date }) else { return nil }
            var slots: [Meal: Int] = [:]
            for entry in group { slots[entry.meal, default: 0] += 1 }
            let usual = slots.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key ?? latest.meal
            var base = latest
            base.id = UUID()
            base.portion = 1
            return (base, group.count, usual)
        }
    }

    private static func rank(history: [FoodEntry], meal: Meal, budget: Int, proteinAim: Int?) -> [Suggestion] {
        guard budget > 0 else { return [] }
        let portions: [Double] = [0.5, 0.75, 1, 1.25, 1.5]
        let scored = distinct(history).compactMap { item -> (Suggestion, Double)? in
            // The portion that lands closest to the calorie budget.
            guard let portion = portions.min(by: {
                abs(Double(item.entry.calories) * $0 - Double(budget)) < abs(Double(item.entry.calories) * $1 - Double(budget))
            }) else { return nil }
            let calories = Double(item.entry.calories) * portion
            var score = abs(calories - Double(budget)) / Double(budget)
            if calories > Double(budget) * 1.15 { score += 0.3 }
            if let proteinAim, proteinAim > 0 {
                let protein = Double(item.entry.protein) * portion
                score += max(Double(proteinAim) - protein, 0) / Double(proteinAim) * 0.7
            }
            if item.usual != meal { score += meal == .snack || item.usual == .snack ? 1.2 : 0.45 }
            score -= min(log(Double(item.count)), 2) * 0.08
            if portion != 1 { score += 0.05 }
            return (Suggestion(entry: item.entry, portion: portion, timesLogged: item.count), score)
        }
        return scored.sorted { ($0.1, $0.0.entry.name) < ($1.1, $1.0.entry.name) }.prefix(3).map { $0.0 }
    }

    /// When the day's calories are used up: the leanest things you've eaten, for if you're still hungry.
    private static func lightOptions(history: [FoodEntry]) -> [Suggestion] {
        distinct(history)
            .filter { $0.entry.calories <= 250 && $0.entry.protein >= 8 }
            .sorted { Double($0.entry.protein) / Double($0.entry.calories) > Double($1.entry.protein) / Double($1.entry.calories) }
            .prefix(2)
            .map { Suggestion(entry: $0.entry, portion: 1, timesLogged: $0.count) }
    }

    /// Your regular meals, for the AI coach to build ideas from.
    static func regulars(food: [FoodEntry], limit: Int = 25) -> [String] {
        distinct(food).sorted { $0.count > $1.count }.prefix(limit).map { item in
            "\(item.entry.name) — \(item.usual.rawValue), logged \(item.count)×: \(item.entry.calories) kcal, P\(item.entry.protein) C\(item.entry.carbs) F\(item.entry.fat)"
        }
    }
}
