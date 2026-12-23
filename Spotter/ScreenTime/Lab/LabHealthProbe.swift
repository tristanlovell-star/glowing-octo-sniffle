import HealthKit
import UIKit

/// Question 7: how quickly a Watch walk or workout shows up on the phone, with the app open, in the
/// background and while locked. Watches steps, exercise minutes and workouts, and logs each time
/// Health tells the app there is something new, with how old the newest sample was by then.
final class LabHealthProbe {
    static let shared = LabHealthProbe()

    private let store = HKHealthStore()
    private var queries: [HKQuery] = []
    private let defaults = UserDefaults.standard

    private var types: [(name: String, type: HKSampleType)] {
        [("steps", HKQuantityType(.stepCount)), ("exerciseMinutes", HKQuantityType(.appleExerciseTime)),
         ("workouts", HKObjectType.workoutType())]
    }

    var isOn: Bool { defaults.bool(forKey: "lab.health.on") }

    /// Called at every launch, including when Health starts the app in the background: the watchers
    /// have to be set up again each time for background delivery to keep arriving.
    func startIfOn() {
        guard isOn, HKHealthStore.isHealthDataAvailable(), queries.isEmpty else { return }
        for (name, type) in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, done, error in
                guard let self else { return done() }
                if let error {
                    LabLog.add("health", "\(name): watcher error: \(error.localizedDescription)")
                    return done()
                }
                self.fetchNew(name, type, then: done)
            }
            store.execute(query)
            queries.append(query)
        }
    }

    func turnOn() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            LabLog.add("health", "Health isn't available on this device")
            return
        }
        do {
            try await store.requestAuthorization(toShare: [], read: Set(types.map { $0.type as HKObjectType }))
        } catch {
            LabLog.add("health", "permission request failed: \(error.localizedDescription)")
        }
        defaults.set(true, forKey: "lab.health.on")
        defaults.set(Date().timeIntervalSince1970, forKey: "lab.health.since")
        for (name, type) in types {
            defaults.removeObject(forKey: "lab.health.anchor." + name)
            do {
                try await store.enableBackgroundDelivery(for: type, frequency: .immediate)
                LabLog.add("health", "\(name): background delivery enabled (asked for immediate)")
            } catch {
                LabLog.add("health", "\(name): background delivery refused: \(error.localizedDescription)")
            }
        }
        startIfOn()
    }

    func turnOff() async {
        defaults.set(false, forKey: "lab.health.on")
        queries.forEach(store.stop)
        queries = []
        try? await store.disableAllBackgroundDelivery()
        LabLog.add("health", "watching stopped")
    }

    /// Reads what arrived since the last look and logs counts and timings, never the samples.
    private func fetchNew(_ name: String, _ type: HKSampleType, then done: @escaping () -> Void) {
        let since = Date(timeIntervalSince1970: defaults.double(forKey: "lab.health.since"))
        let key = "lab.health.anchor." + name
        let anchor = defaults.data(forKey: key).flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let query = HKAnchoredObjectQuery(type: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil),
                                          anchor: anchor, limit: HKObjectQueryNoLimit) { [defaults] _, samples, _, newAnchor, error in
            DispatchQueue.main.async {
                let app = UIApplication.shared
                let state = app.applicationState == .active ? "open" : app.applicationState == .background ? "background" : "inactive"
                var line = "\(name): told of new data; app=\(state) unlockedData=\(app.isProtectedDataAvailable)"
                if let error {
                    line += " readFailed=\(error.localizedDescription)"
                } else {
                    let found = samples ?? []
                    line += " newSamples=\(found.count)"
                    if let newest = found.map(\.endDate).max() {
                        line += " newestSampleAge=\(LabLog.span(Date().timeIntervalSince(newest)))"
                    }
                    if let newAnchor, let data = try? NSKeyedArchiver.archivedData(withRootObject: newAnchor, requiringSecureCoding: true) {
                        defaults.set(data, forKey: key)
                    }
                }
                LabLog.add("health", line)
                done()
            }
        }
        store.execute(query)
    }

    /// Today's totals read on demand, for the "app open" case.
    func readNow() async {
        let start = Calendar.current.startOfDay(for: Date())
        for (name, id, unit) in [("steps", HKQuantityTypeIdentifier.stepCount, HKUnit.count()),
                                 ("exerciseMinutes", .appleExerciseTime, .minute())] {
            let total: Double? = await withCheckedContinuation { next in
                let query = HKStatisticsQuery(quantityType: HKQuantityType(id),
                                              quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: nil),
                                              options: .cumulativeSum) { _, stats, _ in
                    next.resume(returning: stats?.sumQuantity()?.doubleValue(for: unit))
                }
                store.execute(query)
            }
            LabLog.add("health", "read now: \(name) today=\(total.map { String(Int($0)) } ?? "nothing readable")")
        }
    }
}
