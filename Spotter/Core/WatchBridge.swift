import Foundation
import HealthKit

/// The iPhone's end of the Apple Watch link.
///
/// When a workout starts, the phone asks the watch to launch Spotter and run the workout there,
/// because the watch has the heart-rate sensor. The watch mirrors its workout session back, and
/// the two apps trade small messages over it: the phone sends what's on screen, the watch sends
/// heart rate and any sets logged from the wrist.
@MainActor
final class WatchBridge: NSObject, ObservableObject {
    static let shared = WatchBridge()

    @Published private(set) var connected = false
    @Published private(set) var heartRate: Int?

    /// Called when a set is logged on the watch: reps, then the raw effort value.
    var onLogSet: ((Int, Int) -> Void)?
    var onSkipRest: (() -> Void)?

    private weak var appStore: AppStore?
    private let health = HKHealthStore()
    private var mirrored: HKWorkoutSession?
    private var lastState: PhoneState?
    private var lastStoredSample = Date.distantPast

    /// Must run at every launch: the watch can start mirroring while the app is in the background.
    func activate(store: AppStore) {
        appStore = store
        guard HKHealthStore.isHealthDataAvailable() else { return }
        health.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor in self?.adopt(session) }
        }
    }

    /// Asks the paired watch to open Spotter and start the workout. False if there's no watch app to ask.
    func launchWatch() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        do {
            try await health.startWatchApp(toHandle: configuration)
            return true
        } catch {
            return false
        }
    }

    private func adopt(_ session: HKWorkoutSession) {
        mirrored = session
        session.delegate = self
        connected = true
        // The watch is the better recorder; drop the phone's own live workout if one got going first.
        LiveWorkout.shared.discard()
        if appStore?.data.activeSession == nil {
            // The watch is running a workout the phone no longer has (it was cancelled here). Stop it.
            send(LinkMessage(command: .discard))
        } else if let lastState {
            send(LinkMessage(state: lastState))
        }
    }

    /// Tells the watch what to show. Remembered, so a watch that connects late still gets it.
    func update(_ state: PhoneState) {
        guard state != lastState else { return }
        lastState = state
        send(LinkMessage(state: state))
    }

    /// Ends the watch's workout. Returns true if a watch was recording it.
    @discardableResult
    func finish(save: Bool) -> Bool {
        let wasConnected = connected
        send(LinkMessage(command: save ? .end : .discard))
        mirrored = nil
        connected = false
        heartRate = nil
        lastState = nil
        return wasConnected
    }

    private func send(_ message: LinkMessage) {
        guard let mirrored, let data = message.encoded() else { return }
        Task { try? await mirrored.sendToRemoteWorkoutSession(data: data) }
    }

    private func receive(_ data: Data) {
        guard let message = LinkMessage.decode(data) else { return }
        if let metrics = message.metrics {
            if let bpm = metrics.heartRate, bpm > 0 {
                heartRate = Int(bpm.rounded())
                store(bpm: bpm, at: metrics.at)
            }
            if let energy = metrics.activeEnergy { appStore?.data.activeSession?.activeEnergy = energy }
        }
        if let log = message.log { onLogSet?(log.reps, log.effort) }
        if message.skipRest == true { onSkipRest?() }
        switch message.music {
        case "toggle": MusicController.shared.togglePlay()
        case "next": MusicController.shared.next()
        case "previous": MusicController.shared.previous()
        default: break
        }
    }

    /// Keeps a heart-rate timeline with the workout: one point every five seconds or so.
    private func store(bpm: Double, at date: Date) {
        guard let appStore, let session = appStore.data.activeSession,
              date.timeIntervalSince(lastStoredSample) >= 5 else { return }
        lastStoredSample = date
        let point = HeartPoint(t: Int(date.timeIntervalSince(session.startedAt)), b: Int(bpm.rounded()))
        appStore.data.activeSession?.heart = (session.heart ?? []) + [point]
        appStore.data.activeSession?.usedWatch = true
    }

    private func dropped() {
        mirrored = nil
        connected = false
        heartRate = nil
    }
}

extension WatchBridge: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        Task { @MainActor in self.dropped() }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in
            for item in data { self.receive(item) }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.dropped() }
    }
}

/// Decides where the Apple Health workout is recorded: on the watch when there is one, else on the phone.
enum WorkoutHealth {
    @MainActor
    static func begin(at date: Date, store: AppStore) async {
        if await WatchBridge.shared.launchWatch() {
            // Give the watch a moment to wake, start its session and mirror it back.
            for _ in 0..<30 where !WatchBridge.shared.connected {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        guard !WatchBridge.shared.connected, store.data.activeSession != nil,
              store.data.saveWorkoutsToHealth else { return }
        await LiveWorkout.shared.start(at: date)
        if WatchBridge.shared.connected || store.data.activeSession == nil { LiveWorkout.shared.discard() }
    }
}
