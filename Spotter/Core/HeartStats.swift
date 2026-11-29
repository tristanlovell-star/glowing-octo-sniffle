import Foundation

/// One heart-rate reading during a workout: seconds since the start, and beats per minute.
struct HeartPoint: Codable, Hashable {
    var t: Int
    var b: Int
}

/// Turns the heart-rate timeline from the Apple Watch into things worth knowing:
/// how hard each set drove the heart, and how fast it came back down afterwards.
enum HeartStats {
    /// Fills in the session's average and peak heart rate, and each set's peak and one-minute recovery.
    static func annotate(_ session: inout WorkoutSession) {
        guard let heart = session.heart, heart.count >= 6 else { return }
        session.averageHeartRate = Double(heart.map(\.b).reduce(0, +)) / Double(heart.count)
        session.maxHeartRate = Double(heart.map(\.b).max() ?? 0)

        func reading(near t: Int, within tolerance: Int) -> Int? {
            heart.filter { abs($0.t - t) <= tolerance }.min { abs($0.t - t) < abs($1.t - t) }?.b
        }

        for e in session.exercises.indices {
            for s in session.exercises[e].sets.indices {
                // A set is logged when it ends, so the effort shows up in the minute or so before that.
                let t = Int(session.exercises[e].sets[s].at.timeIntervalSince(session.startedAt))
                guard let peak = heart.filter({ $0.t >= t - 75 && $0.t <= t + 15 }).map(\.b).max() else { continue }
                session.exercises[e].sets[s].peakHR = peak
                if let after = reading(near: t + 60, within: 12) {
                    session.exercises[e].sets[s].recovery = max(peak - after, 0)
                }
            }
        }
    }

    struct SessionHeart: Identifiable, Hashable {
        var date: Date
        var average: Double
        var peak: Double
        /// Average drop in bpm over the first minute of rest after a set.
        var recovery: Double?
        var id: Date { date }
    }

    /// Completed sessions that have watch heart-rate data, oldest first.
    static func history(_ sessions: [WorkoutSession]) -> [SessionHeart] {
        sessions.filter { $0.endedAt != nil && $0.heart != nil }
            .sorted { $0.startedAt < $1.startedAt }
            .compactMap { session in
                guard let average = session.averageHeartRate, let peak = session.maxHeartRate else { return nil }
                let drops = session.exercises.flatMap(\.sets).compactMap(\.recovery)
                let recovery = drops.count >= 3 ? Double(drops.reduce(0, +)) / Double(drops.count) : nil
                return SessionHeart(date: session.startedAt, average: average, peak: peak, recovery: recovery)
            }
    }

    /// Recent recovery compared with the sessions before: positive means the heart is settling faster.
    static func recoveryTrend(_ history: [SessionHeart]) -> (recent: Double, before: Double)? {
        let values = history.compactMap(\.recovery)
        guard values.count >= 6 else { return nil }
        let recent = values.suffix(3).reduce(0, +) / 3
        let earlier = values.dropLast(3).suffix(3)
        return (recent, earlier.reduce(0, +) / Double(earlier.count))
    }

    /// The exercises that push the heart rate highest, from recent sessions.
    static func exercisePeaks(_ sessions: [WorkoutSession], library: ExerciseLibrary = .shared) -> [(name: String, peak: Double)] {
        var groups: [String: [Int]] = [:]
        for session in sessions.filter({ $0.endedAt != nil }).sorted(by: { $0.startedAt > $1.startedAt }).prefix(8) {
            for item in session.exercises {
                groups[item.exerciseID, default: []].append(contentsOf: item.sets.compactMap(\.peakHR))
            }
        }
        return groups.compactMap { id, peaks -> (name: String, peak: Double)? in
            guard peaks.count >= 3 else { return nil }
            return (library.name(id), Double(peaks.reduce(0, +)) / Double(peaks.count))
        }
        .sorted { $0.peak > $1.peak }
    }

    /// A few lines for the AI coach.
    static func coachLines(_ sessions: [WorkoutSession], library: ExerciseLibrary = .shared) -> [String] {
        let past = history(sessions)
        guard !past.isEmpty else { return [] }
        var lines: [String] = []
        if let trend = recoveryTrend(past) {
            lines.append(String(format: "One-minute heart-rate recovery after sets: %.0f bpm over the last 3 sessions vs %.0f bpm in the 3 before (higher is fitter / fresher).", trend.recent, trend.before))
        } else if let latest = past.last?.recovery {
            lines.append(String(format: "One-minute heart-rate recovery after sets, last session: %.0f bpm.", latest))
        }
        let peaks = exercisePeaks(sessions, library: library).prefix(6)
        if !peaks.isEmpty {
            lines.append("Average peak heart rate by exercise: " + peaks.map { String(format: "%@ %.0f", $0.name, $0.peak) }.joined(separator: ", "))
        }
        return lines
    }
}
