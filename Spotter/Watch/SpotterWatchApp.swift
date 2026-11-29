import SwiftUI
import HealthKit
import WatchKit

@main
struct SpotterWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @StateObject private var workout = WatchWorkout.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(workout)
                .tint(.orange)
                .task { await workout.requestAccess() }
        }
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    /// The iPhone app started a workout and asked the watch to record it.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in await WatchWorkout.shared.start(workoutConfiguration) }
    }

    /// The watch app was closed mid-workout; pick the session back up.
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in await WatchWorkout.shared.recover() }
    }
}
