import Foundation
import HealthKit

/// Reads the movement that lifts a block: active minutes, steps and workouts since it began.
/// Health can't be read while the device is locked, so this runs when Spotter is opened, and
/// when the system wakes the app for new Health data.
enum ScreenHealth {
    private static let store = HKHealthStore()
    private static var observing = false

    struct Evidence {
        var exercise = 0
        var steps = 0
        var longestWorkout = 0
    }

    struct Day {
        var steps = 0
        var exercise = 0
        var recentWorkout = false
    }

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static func evidence(since: Date, now: Date = Date()) async -> Evidence {
        guard isAvailable, since < now else { return Evidence() }
        async let exercise = sum(.appleExerciseTime, unit: .minute(), from: since, to: now)
        async let move = sum(.appleMoveTime, unit: .minute(), from: since, to: now)
        async let steps = sum(.stepCount, unit: .count(), from: since, to: now)
        async let workout = longestWorkout(from: since, to: now)
        // Younger kids' Watches count move minutes instead; use whichever is larger.
        let minutes = await max(exercise, move)
        return await Evidence(exercise: Int(minutes.rounded()), steps: Int(steps.rounded()), longestWorkout: workout)
    }

    static func today(now: Date = Date()) async -> Day {
        guard isAvailable else { return Day() }
        let start = Calendar.current.startOfDay(for: now)
        async let exercise = sum(.appleExerciseTime, unit: .minute(), from: start, to: now)
        async let move = sum(.appleMoveTime, unit: .minute(), from: start, to: now)
        async let steps = sum(.stepCount, unit: .count(), from: start, to: now)
        async let recent = longestWorkout(from: now.addingTimeInterval(-2 * 3600), to: now)
        let minutes = await max(exercise, move)
        return await Day(steps: Int(steps.rounded()), exercise: Int(minutes.rounded()), recentWorkout: recent > 0)
    }

    private static func sum(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> Double {
        await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKStatisticsQuery(quantityType: HKQuantityType(id), quantitySamplePredicate: predicate, options: .cumulativeSum) { _, result, _ in
                continuation.resume(returning: result?.sumQuantity()?.doubleValue(for: unit) ?? 0)
            }
            store.execute(query)
        }
    }

    /// Minutes of the longest workout that started in the window, or 0.
    private static func longestWorkout(from start: Date, to end: Date) async -> Int {
        await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate, limit: 20, sortDescriptors: nil) { _, samples, _ in
                let longest = (samples as? [HKWorkout])?.map(\.duration).max() ?? 0
                continuation.resume(returning: Int(longest / 60))
            }
            store.execute(query)
        }
    }

    /// Asks the system to wake the app when new movement arrives, so a block can lift without
    /// Spotter being opened. How promptly it does is up to iOS.
    static func startObserving(_ changed: @escaping @Sendable () async -> Void) {
        guard isAvailable, !observing else { return }
        observing = true
        let types: [HKSampleType] = [HKQuantityType(.appleExerciseTime), HKQuantityType(.stepCount), HKObjectType.workoutType()]
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                if error != nil {
                    done()
                    return
                }
                Task {
                    await changed()
                    done()
                }
            }
            store.execute(query)
            store.enableBackgroundDelivery(for: type, frequency: .immediate) { ok, error in
                if !ok { ScreenLog.add("health", "background delivery not enabled: \(error?.localizedDescription ?? "unknown")") }
            }
        }
    }
}
