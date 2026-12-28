import DeviceActivity
import FamilyControls
import SwiftUI
import UserNotifications

/// The app's side of the screen time coach: permission, telling the system what to watch, and a
/// live copy of the settings and today's state for the screens to show.
@MainActor
final class ScreenCoach: ObservableObject {
    static let shared = ScreenCoach()

    @Published var settings = ScreenStore.settings
    @Published var state = ScreenStore.state
    /// A screen the coach wants shown: "break", "unlock", "ask" or "movie".
    @Published var open: String?

    private let center = DeviceActivityCenter()
    private let local = UserDefaults.standard

    /// True once a parent has been through setup on this device.
    var isSetUp: Bool {
        get { local.bool(forKey: "screen.setUp") }
        set { local.set(newValue, forKey: "screen.setUp"); objectWillChange.send() }
    }

    /// A stable name for this device on the family server.
    var deviceID: String {
        if let id = local.string(forKey: "screen.device") { return id }
        let id = UUID().uuidString
        local.set(id, forKey: "screen.device")
        return id
    }

    var isApproved: Bool { AuthorizationCenter.shared.authorizationStatus == .approved }

    // MARK: Permission

    /// Asks for Screen Time access. Returns a message if it didn't work.
    func requestAccess(asChild: Bool) async -> String? {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: asChild ? .child : .individual)
            ScreenLog.add("app", "access asked as \(asChild ? "child" : "individual"): \(AuthorizationCenter.shared.authorizationStatus)")
            objectWillChange.send()
            return nil
        } catch {
            ScreenLog.add("app", "access failed: \(error)")
            return asChild
                ? "That didn't work. A parent needs to approve with their own Apple Account, and this device's account must be a child in Family Sharing. (\(error.localizedDescription))"
                : "That didn't work. (\(error.localizedDescription))"
        }
    }

    // MARK: Watching usage

    /// Tells the system what to watch: a ladder of usage steps for each group, and bedtimes.
    /// Safe to call again whenever the app groups or the bedtimes change.
    func register() {
        guard isSetUp, isApproved else { return }
        center.stopMonitoring()
        ScreenStore.registeredAt = Date().timeIntervalSince1970
        let allDay = DeviceActivitySchedule(intervalStart: DateComponents(hour: 0, minute: 0),
                                            intervalEnd: DateComponents(hour: 23, minute: 59), repeats: true)
        var problems: [String] = []
        for group in ScreenGroup.allCases {
            let picked = ScreenStore.selection(group)
            guard ScreenStore.count(group) > 0 else { continue }
            var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
            for minute in ScreenNames.ladder(group) {
                let threshold = DateComponents(hour: minute / 60, minute: minute % 60)
                let event: DeviceActivityEvent
                if #available(iOS 17.4, *) {
                    // Counting today's earlier use means re-registering mid-day doesn't lose it.
                    event = DeviceActivityEvent(applications: picked.applicationTokens, categories: picked.categoryTokens,
                                                webDomains: picked.webDomainTokens, threshold: threshold, includesPastActivity: true)
                } else {
                    event = DeviceActivityEvent(applications: picked.applicationTokens, categories: picked.categoryTokens,
                                                webDomains: picked.webDomainTokens, threshold: threshold)
                }
                events[DeviceActivityEvent.Name(ScreenNames.event(minute))] = event
            }
            do {
                try center.startMonitoring(DeviceActivityName(ScreenNames.activity(group)), during: allDay, events: events)
            } catch {
                problems.append("\(group.rawValue): \(error)")
            }
        }
        if settings.rulesOn {
            // One bedtime per weekday, so school nights and weekends can differ. The engine also
            // checks the clock itself, so these only make the block land on time.
            for weekday in 1...7 {
                let kind: ScreenDayKind = settings.holiday ? .holiday : (weekday == 6 || weekday == 7) ? .weekend : .school
                let bed = min(settings.bedtime[kind], 23 * 60 + 40)
                let schedule = DeviceActivitySchedule(
                    intervalStart: DateComponents(hour: bed / 60, minute: bed % 60, weekday: weekday),
                    intervalEnd: DateComponents(hour: 23, minute: 59, weekday: weekday),
                    repeats: true, warningTime: DateComponents(minute: 5))
                do { try center.startMonitoring(DeviceActivityName(ScreenNames.bed(weekday)), during: schedule) }
                catch { problems.append("bed \(weekday): \(error)") }
            }
            let wake = max(settings.wake, 20)
            let morning = DeviceActivitySchedule(intervalStart: DateComponents(hour: 0, minute: 0),
                                                 intervalEnd: DateComponents(hour: wake / 60, minute: wake % 60), repeats: true)
            do { try center.startMonitoring(DeviceActivityName(ScreenNames.wake), during: morning) }
            catch { problems.append("wake: \(error)") }
        }
        ScreenLog.add("app", "watching \(center.activities.count) activities" + (problems.isEmpty ? "" : "; problems: " + problems.joined(separator: "; ")))
    }

    /// Makes sure the system is still watching (an update or restore can drop it).
    func ensureRegistered() {
        guard isSetUp, isApproved else { return }
        let names = Set(center.activities.map(\.rawValue))
        let wanted = ScreenGroup.allCases.filter { ScreenStore.count($0) > 0 }.map { ScreenNames.activity($0) }
        if !wanted.allSatisfy(names.contains) || (settings.rulesOn && !names.contains(ScreenNames.wake)) { register() }
    }

    func stopEverything() {
        guard isSetUp else { return }
        center.stopMonitoring()
        var off = settings
        off.rulesOn = false
        apply(off, reregister: false)
        isSetUp = false
        ScreenLog.add("app", "coach switched off on this device")
    }

    // MARK: State

    /// Brings the state up to the clock and reloads what the screens show.
    func refresh() {
        settings = ScreenStore.settings
        if isSetUp { ScreenStore.handle(.tick, source: "app") }
        state = ScreenStore.state
    }

    /// Counts a request to a parent for the day's totals.
    func noteRequest() {
        var current = ScreenStore.state
        current.counts.requests += 1
        ScreenStore.state = current
        state = current
    }

    func send(_ event: ScreenEngine.Event) {
        ScreenStore.handle(event, source: "app")
        state = ScreenStore.state
    }

    /// Saves new settings on this device. Bedtime changes need the system told again.
    func apply(_ new: ScreenSettings, reregister: Bool = true) {
        let old = ScreenStore.settings
        ScreenStore.settings = new
        settings = new
        if reregister, old.bedtime != new.bedtime || old.wake != new.wake || old.holiday != new.holiday || old.rulesOn != new.rulesOn {
            register()
        }
        ScreenStore.handle(.tick, source: "app")
        state = ScreenStore.state
    }
}
