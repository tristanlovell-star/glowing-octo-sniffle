import Foundation

/// A daily read on how recovered you are, from Apple Health and your recent training.
/// It's a training guide, not a medical measure.
struct Readiness: Hashable {
    enum Level: String { case fresh, normal, tired, rundown }
    enum Verdict { case good, neutral, bad }

    struct Factor: Identifiable, Hashable {
        var name: String
        var value: String
        var verdict: Verdict
        var id: String { name }
    }

    var score: Int
    var level: Level
    var headline: String
    var advice: String
    var factors: [Factor]

    /// True when today is a day to hold weights steady rather than chase increases.
    var holdBack: Bool { level == .tired || level == .rundown }
}

enum Recovery {
    /// Nil until Health has at least two of: last night's sleep, heart-rate variability, resting heart rate.
    static func assess(health: HealthSnapshot?, sessions: [WorkoutSession], now: Date = Date()) -> Readiness? {
        guard let health else { return nil }
        var score = 70.0
        var factors: [Readiness.Factor] = []
        var signals = 0

        if let sleep = health.sleepLastNight {
            signals += 1
            let change: Double = sleep >= 7.5 ? 10 : sleep >= 6.5 ? 3 : sleep >= 5.5 ? -8 : -16
            score += change
            var text = String(format: "%.1f h", sleep)
            if let usual = health.sleepHours { text += String(format: " (usually %.1f)", usual) }
            factors.append(.init(name: "Sleep last night", value: text, verdict: verdict(change)))
        }

        if let hrv = health.hrvLastNight, let baseline = health.hrvBaseline, baseline > 0 {
            signals += 1
            let ratio = hrv / baseline
            let change: Double = ratio >= 1.1 ? 12 : ratio >= 0.95 ? 4 : ratio >= 0.85 ? -6 : -15
            score += change
            factors.append(.init(name: "Heart-rate variability",
                                 value: String(format: "%.0f ms (30-day average %.0f)", hrv, baseline),
                                 verdict: verdict(change)))
        }

        if let resting = health.restingHeartRateToday, let baseline = health.restingHeartRateBaseline {
            signals += 1
            let delta = resting - baseline
            let change: Double = delta <= -2 ? 6 : delta <= 2 ? 0 : delta <= 5 ? -8 : -15
            score += change
            factors.append(.init(name: "Resting heart rate",
                                 value: String(format: "%.0f bpm (30-day average %.0f)", resting, baseline),
                                 verdict: delta <= -2 ? .good : delta <= 2 ? .neutral : .bad))
        }

        guard signals >= 2 else { return nil }

        // Training load: what you've done in the gym over the last three days.
        let done = sessions.filter { $0.endedAt != nil }.sorted { $0.startedAt > $1.startedAt }
        let recent = done.filter { now.timeIntervalSince($0.startedAt) < 72 * 3600 }
        let hoursSince = done.first.map { now.timeIntervalSince($0.endedAt ?? $0.startedAt) / 3600 }
        if recent.count >= 3 {
            score -= 8
            factors.append(.init(name: "Gym sessions", value: "\(recent.count) in the last 3 days", verdict: .bad))
        } else if let last = done.first, let hoursSince, hoursSince < 30, (last.overallEffort ?? 0) >= 8 {
            score -= 6
            factors.append(.init(name: "Last session", value: "Hard (\(last.overallEffort ?? 8)/10), under a day ago", verdict: .bad))
        } else if let hoursSince, hoursSince >= 48 {
            score += 5
            factors.append(.init(name: "Last session", value: "\(Int(hoursSince / 24)) days ago", verdict: .good))
        } else if let hoursSince {
            factors.append(.init(name: "Last session", value: "\(Int(hoursSince)) hours ago", verdict: .neutral))
        }

        // Everything else you did yesterday (runs, sport, a long day on your feet).
        if let yesterday = health.activeEnergyYesterday, let usual = health.dailyActiveEnergy, usual > 0, yesterday > usual * 1.5 {
            score -= 5
            factors.append(.init(name: "Activity yesterday",
                                 value: String(format: "%.0f kcal (usually %.0f)", yesterday, usual), verdict: .bad))
        }

        // How fast your heart has been settling between sets lately (Apple Watch).
        if let trend = HeartStats.recoveryTrend(HeartStats.history(sessions)) {
            let change = trend.recent - trend.before
            if change <= -4 {
                score -= 6
                factors.append(.init(name: "Recovery between sets", value: String(format: "%.0f bpm slower than before", -change), verdict: .bad))
            } else if change >= 3 {
                score += 4
                factors.append(.init(name: "Recovery between sets", value: String(format: "%.0f bpm faster than before", change), verdict: .good))
            }
        }

        let final = Int(min(max(score, 5), 100).rounded())
        let level: Readiness.Level = final >= 80 ? .fresh : final >= 60 ? .normal : final >= 42 ? .tired : .rundown
        let headline: String
        let advice: String
        switch level {
        case .fresh:
            headline = "Fresh — a good day to push"
            advice = "Take the suggested weight increases, and add a set to your first exercise if it's moving well."
        case .normal:
            headline = "Recovered — train as planned"
            advice = "Follow today's targets as written."
        case .tired:
            headline = "A bit run down — hold steady"
            advice = "Keep last session's weights rather than adding more, and stop each set a rep earlier than usual."
        case .rundown:
            headline = "Run down — go light or rest"
            advice = "If you train, take about 10% off the weights and skip the last set of each exercise. A walk and an early night will do more for you than a hard session."
        }
        return Readiness(score: final, level: level, headline: headline, advice: advice, factors: factors)
    }

    private static func verdict(_ change: Double) -> Readiness.Verdict {
        change > 0 ? .good : change < -4 ? .bad : .neutral
    }

    /// A few lines for the AI coach.
    static func coachLines(_ readiness: Readiness?) -> [String] {
        guard let readiness else { return [] }
        return ["Recovery score today: \(readiness.score)/100 — \(readiness.headline)."]
            + readiness.factors.map { "\($0.name): \($0.value)" }
    }
}
