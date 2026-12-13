import Foundation
import HealthKit

/// Apple Health integration: reads the recovery and body metrics the coach uses,
/// and saves finished sessions as strength-training workouts.
struct HealthKitManager {
    static let shared = HealthKitManager()

    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var readTypes: Set<HKObjectType> {
        [
            HKQuantityType(.bodyMass), HKQuantityType(.height), HKQuantityType(.restingHeartRate),
            HKQuantityType(.heartRate), HKQuantityType(.vo2Max), HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned), HKCategoryType(.sleepAnalysis),
            HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.basalEnergyBurned),
            HKQuantityType(.bodyFatPercentage), HKQuantityType(.appleExerciseTime), HKQuantityType(.appleMoveTime),
            HKObjectType.workoutType(), HKCharacteristicType(.dateOfBirth),
        ]
    }

    private var writeTypes: Set<HKSampleType> {
        [HKObjectType.workoutType()]
    }

    /// Shows the Health permission sheet (only the first time; afterwards it returns immediately).
    func requestAccess() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: writeTypes, read: readTypes)
            return true
        } catch {
            return false
        }
    }

    // MARK: Reading

    /// Active and resting energy for each of the last `days` days, today included (so far).
    func energyHistory(days: Int = 21) async -> [DayEnergy] {
        guard isAvailable else { return [] }
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        var out: [DayEnergy] = []
        for back in (0..<days).reversed() {
            guard let start = calendar.date(byAdding: .day, value: -back, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            let end = min(next, now)
            let active = await sum(.activeEnergyBurned, unit: .kilocalorie(), from: start, to: end) ?? 0
            let resting = await sum(.basalEnergyBurned, unit: .kilocalorie(), from: start, to: end)
            if active > 0 || resting != nil {
                out.append(DayEnergy(day: start, active: active, resting: resting.flatMap { $0 > 0 ? $0 : nil }))
            }
        }
        return out
    }

    /// Weight and body-fat readings for the last `days` days, one point per day (the day's last reading).
    func bodyHistory(days: Int = 180) async -> [BodyPoint] {
        guard isAvailable else { return [] }
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: Date())) ?? Date()
        var byDay: [Date: BodyPoint] = [:]
        for sample in await samples(.bodyMass, from: start) {
            let day = calendar.startOfDay(for: sample.endDate)
            byDay[day, default: BodyPoint(day: day)].weightKg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
        }
        for sample in await samples(.bodyFatPercentage, from: start) {
            let day = calendar.startOfDay(for: sample.endDate)
            // Health stores body fat as a fraction (0.22); some apps write 22. Normalise to a percentage.
            let raw = sample.quantity.doubleValue(for: .percent())
            byDay[day, default: BodyPoint(day: day)].fatPct = raw <= 1 ? raw * 100 : raw
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    /// All samples of a type since a date, oldest first.
    private func samples(_ id: HKQuantityTypeIdentifier, from start: Date) async -> [HKQuantitySample] {
        let range = HKQuery.predicateForSamples(withStart: start, end: nil)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: range)],
            sortDescriptors: [SortDescriptor(\.endDate)])
        return (try? await descriptor.result(for: store)) ?? []
    }

    /// A kid's activity for today: steps, active minutes from the Watch (nil without one), and last night's sleep.
    func kidActivity(now: Date = Date()) async -> (steps: Int, activeMinutes: Int?, sleepHours: Double?) {
        guard isAvailable else { return (0, nil, nil) }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let lastEvening = calendar.date(byAdding: .hour, value: -6, to: today) ?? today
        let steps = await sum(.stepCount, unit: .count(), from: today, to: now) ?? 0
        let exercise = await sum(.appleExerciseTime, unit: .minute(), from: today, to: now)
        // Younger kids' Watches count "move minutes" instead of calories; use whichever is larger.
        let move = await sum(.appleMoveTime, unit: .minute(), from: today, to: now)
        let minutes = [exercise, move].compactMap { $0 }.max()
        let sleep = await asleepHours(from: lastEvening, to: now)
        return (Int(steps.rounded()), minutes.map { Int($0.rounded()) }, sleep)
    }

    func snapshot() async -> HealthSnapshot {
        var snap = HealthSnapshot()
        guard isAvailable else { return snap }
        let now = Date()
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: now)) ?? now

        snap.weightKg = await latest(.bodyMass, unit: .gramUnit(with: .kilo))
        if let metres = await latest(.height, unit: .meter()) { snap.heightCm = metres * 100 }
        snap.vo2Max = await latest(.vo2Max, unit: HKUnit(from: "ml/kg*min"))
        snap.restingHeartRate = await average(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()),
                                              from: weekAgo, to: now)
        if let steps = await sum(.stepCount, unit: .count(), from: weekAgo, to: now) { snap.dailySteps = steps / 7 }
        if let energy = await sum(.activeEnergyBurned, unit: .kilocalorie(), from: weekAgo, to: now) {
            snap.dailyActiveEnergy = energy / 7
        }
        snap.sleepHours = await averageSleepHours(from: weekAgo, to: now)

        // Recovery signals: last night against your own 30-day normal.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let lastEvening = calendar.date(byAdding: .hour, value: -6, to: today) ?? today
        let monthAgo = calendar.date(byAdding: .day, value: -30, to: today) ?? today
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let ms = HKUnit.secondUnit(with: .milli)
        snap.sleepLastNight = await asleepHours(from: lastEvening, to: now)
        // The last 24 hours rather than just overnight, so it also works if the Watch comes off at night.
        let dayAgo = now.addingTimeInterval(-24 * 3600)
        snap.hrvLastNight = await average(.heartRateVariabilitySDNN, unit: ms, from: dayAgo, to: now)
        snap.hrvBaseline = await average(.heartRateVariabilitySDNN, unit: ms, from: monthAgo, to: dayAgo)
        snap.restingHeartRateToday = await average(.restingHeartRate, unit: bpm, from: yesterday, to: now)
        snap.restingHeartRateBaseline = await average(.restingHeartRate, unit: bpm, from: monthAgo, to: yesterday)
        snap.activeEnergyYesterday = await sum(.activeEnergyBurned, unit: .kilocalorie(), from: yesterday, to: today)
        snap.workoutsLast7Days = await workoutCount(from: weekAgo, to: now)
        if let birth = try? store.dateOfBirthComponents(), let date = Calendar.current.date(from: birth) {
            snap.age = Calendar.current.dateComponents([.year], from: date, to: now).year
        }
        return snap
    }

    /// Average heart rate between two times, e.g. over a workout recorded by an Apple Watch.
    func averageHeartRate(from start: Date, to end: Date) async -> Double? {
        await average(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), from: start, to: end)
    }

    private func latest(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1)
        let samples = try? await descriptor.result(for: store)
        return samples?.first?.quantity.doubleValue(for: unit)
    }

    private func average(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> Double? {
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: range),
            options: .discreteAverage)
        let stats = try? await descriptor.result(for: store)
        return stats?.averageQuantity()?.doubleValue(for: unit)
    }

    private func sum(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> Double? {
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: range),
            options: .cumulativeSum)
        let stats = try? await descriptor.result(for: store)
        return stats?.sumQuantity()?.doubleValue(for: unit)
    }

    /// Total time asleep in a window, e.g. last night.
    private func asleepHours(from start: Date, to end: Date) async -> Double? {
        guard let average = await averageSleepHours(from: start, to: end, perNight: false), average > 0.5 else { return nil }
        return average
    }

    private func averageSleepHours(from start: Date, to end: Date, perNight: Bool = true) async -> Double? {
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: range)],
            sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await descriptor.result(for: store), !samples.isEmpty else { return nil }
        let asleep: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
        ]
        // Merge overlapping intervals so a watch and a phone both recording don't double-count.
        // Some sleep apps only record time in bed, not sleep stages. Use that when it's all there is.
        let hasStages = samples.contains { asleep.contains($0.value) }
        let counted = hasStages ? asleep : [HKCategoryValueSleepAnalysis.inBed.rawValue]
        let intervals = samples.filter { counted.contains($0.value) }
            .map { (start: $0.startDate, end: $0.endDate) }
            .sorted { $0.start < $1.start }
        guard var current = intervals.first else { return nil }
        var total: TimeInterval = 0
        var nights: Set<Date> = []
        for interval in intervals.dropFirst() {
            if interval.start <= current.end {
                current.end = max(current.end, interval.end)
            } else {
                total += current.end.timeIntervalSince(current.start)
                nights.insert(Calendar.current.startOfDay(for: current.end))
                current = interval
            }
        }
        total += current.end.timeIntervalSince(current.start)
        nights.insert(Calendar.current.startOfDay(for: current.end))
        return total / 3600 / (perNight ? Double(max(nights.count, 1)) : 1)
    }

    private func workoutCount(from start: Date, to end: Date) async -> Int? {
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(range)],
            sortDescriptors: [SortDescriptor(\.startDate)])
        return try? await descriptor.result(for: store).count
    }

    // MARK: Writing

    /// Saves a finished session to Apple Health as a traditional strength training workout.
    func save(_ session: WorkoutSession) async -> Bool {
        guard isAvailable, let end = session.endedAt, end > session.startedAt else { return false }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: session.startedAt)
            try await builder.addMetadata([
                HKMetadataKeyWorkoutBrandName: "Spotter",
                HKMetadataKeyIndoorWorkout: true,
            ])
            try await builder.endCollection(at: end)
            _ = try await builder.finishWorkout()
            return true
        } catch {
            return false
        }
    }
}
