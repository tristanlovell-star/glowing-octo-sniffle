import Foundation
import HealthKit
import WatchKit

/// Runs the workout on the Apple Watch: records heart rate and energy, mirrors the session to the
/// iPhone, shows what the phone is up to, and taps the wrist when rest is over.
@MainActor
final class WatchWorkout: NSObject, ObservableObject {
    static let shared = WatchWorkout()

    @Published private(set) var running = false
    @Published private(set) var startDate: Date?
    @Published private(set) var heartRate: Double?
    @Published private(set) var activeEnergy: Double?
    @Published private(set) var state: PhoneState?
    @Published private(set) var finishedSummary: String?

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var saveWhenStopped = true
    private var lastSent = Date.distantPast
    private var restTask: Task<Void, Never>?

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    override init() {
        super.init()
        if ProcessInfo.processInfo.arguments.contains("-demo") { loadDemo() }
    }

    // MARK: Lifecycle

    func requestAccess() async {
        guard HKHealthStore.isHealthDataAvailable(), !ProcessInfo.processInfo.arguments.contains("-demo") else { return }
        let share: Set<HKSampleType> = [HKObjectType.workoutType()]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned),
                                       HKObjectType.workoutType()]
        try? await store.requestAuthorization(toShare: share, read: read)
    }

    func start(_ configuration: HKWorkoutConfiguration) async {
        guard session == nil else { return }
        await requestAccess()
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            saveWhenStopped = true
            finishedSummary = nil
            // Mirror first so the iPhone is listening by the time data starts to flow.
            try? await session.startMirroringToCompanionDevice()
            let now = Date()
            session.startActivity(with: now)
            try await builder.beginCollection(at: now)
            startDate = now
            running = true
            WKInterfaceDevice.current().play(.start)
        } catch {
            session = nil
            builder = nil
            running = false
        }
    }

    func recover() async {
        guard session == nil else { return }
        guard let recovered = try? await store.recoverActiveWorkoutSession() else { return }
        let builder = recovered.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store,
                                                     workoutConfiguration: recovered.workoutConfiguration)
        recovered.delegate = self
        builder.delegate = self
        session = recovered
        self.builder = builder
        startDate = builder.startDate ?? Date()
        running = true
        try? await recovered.startMirroringToCompanionDevice()
    }

    /// Ends the workout. Also reachable from the wrist, so a session can never be left running.
    func end(save: Bool) {
        guard let session else { return }
        saveWhenStopped = save
        restTask?.cancel()
        session.stopActivity(with: Date())
    }

    private func finishAfterStop(at date: Date) async {
        guard let session, let builder else { return }
        self.session = nil
        self.builder = nil
        if saveWhenStopped {
            do {
                try await builder.addMetadata([HKMetadataKeyWorkoutBrandName: "Spotter", HKMetadataKeyIndoorWorkout: true])
                try await builder.endCollection(at: date)
                _ = try await builder.finishWorkout()
                let minutes = Int(date.timeIntervalSince(startDate ?? date) / 60)
                finishedSummary = "\(minutes) min saved to Health"
            } catch {
                finishedSummary = "Couldn't save to Health"
            }
        } else {
            builder.discardWorkout()
            finishedSummary = nil
        }
        session.end()
        running = false
        state = nil
        heartRate = nil
        startDate = nil
        WKInterfaceDevice.current().play(.stop)
    }

    // MARK: Talking to the phone

    func logSet(reps: Int, effort: Int) {
        send(LinkMessage(log: WatchSetLog(reps: reps, effort: effort)))
        WKInterfaceDevice.current().play(.success)
    }

    /// Controls Apple Music on the phone: "toggle", "next" or "previous".
    func music(_ action: String) {
        if action == "toggle", let playing = state?.playing { state?.playing = !playing }
        send(LinkMessage(music: action))
        WKInterfaceDevice.current().play(.click)
    }

    func skipRest() {
        restTask?.cancel()
        state?.restEnds = nil
        send(LinkMessage(skipRest: true))
    }

    private func send(_ message: LinkMessage) {
        guard let session, let data = message.encoded() else { return }
        Task { try? await session.sendToRemoteWorkoutSession(data: data) }
    }

    private func receive(_ data: Data) {
        guard let message = LinkMessage.decode(data) else { return }
        if let incoming = message.state {
            let restChanged = incoming.restEnds != state?.restEnds
            state = incoming
            if restChanged { scheduleRestTap(incoming.restEnds) }
        }
        switch message.command {
        case .end: end(save: true)
        case .discard: end(save: false)
        case nil: break
        }
    }

    /// Taps the wrist when the rest period finishes.
    private func scheduleRestTap(_ ends: Date?) {
        restTask?.cancel()
        guard let ends, ends > Date() else { return }
        restTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(ends.timeIntervalSinceNow, 0) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
            if self?.state?.restEnds == ends { self?.state?.restEnds = nil }
        }
    }

    private func collected() {
        guard let builder else { return }
        if let rate = builder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: Self.bpm) {
            heartRate = rate
        }
        if let energy = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) {
            activeEnergy = energy
        }
        // Every few seconds is plenty for the phone's timeline.
        let now = Date()
        guard now.timeIntervalSince(lastSent) >= 4 else { return }
        lastSent = now
        send(LinkMessage(metrics: WatchMetrics(heartRate: heartRate, activeEnergy: activeEnergy, at: now)))
    }

    private func loadDemo() {
        running = true
        startDate = Date().addingTimeInterval(-754)
        heartRate = 132
        activeEnergy = 96
        state = PhoneState(dayName: "Full Body A", exercise: "Barbell Bench Press", load: "40 kg", setNumber: 2,
                           targetSets: 3, reps: 10, unit: "reps", restEnds: nil, allDone: false,
                           track: "Lose Yourself to Dance — Daft Punk", playing: true)
    }
}

extension WatchWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .stopped else { return }
        Task { @MainActor in await self.finishAfterStop(at: date) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in
            for item in data { self.receive(item) }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didDisconnectFromRemoteDeviceWithError error: Error?) {}
}

extension WatchWorkout: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder,
                                    didCollectDataOf collectedTypes: Set<HKSampleType>) {
        Task { @MainActor in self.collected() }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
