import DeviceActivity
import FamilyControls
import Foundation

/// Starts and stops the lab's Device Activity experiments. Each is an all-day schedule carrying a
/// set of time thresholds; the monitor extension logs each threshold as the system reports it.
enum LabMonitoring {
    static let center = DeviceActivityCenter()

    /// Returns a line to show on screen saying what happened.
    @discardableResult
    static func start(_ name: String, group: LabAppGroup, minutes: [Int], label: String, includePast: Bool) -> String {
        let selection = LabStore.selection(group)
        if selection.applicationTokens.isEmpty && selection.categoryTokens.isEmpty && selection.webDomainTokens.isEmpty {
            return "Pick the \(group.title) apps first."
        }
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        for minute in minutes {
            let threshold = DateComponents(hour: minute / 60, minute: minute % 60)
            let event: DeviceActivityEvent
            if #available(iOS 17.4, *) {
                event = DeviceActivityEvent(applications: selection.applicationTokens, categories: selection.categoryTokens,
                                            webDomains: selection.webDomainTokens, threshold: threshold,
                                            includesPastActivity: includePast)
            } else {
                event = DeviceActivityEvent(applications: selection.applicationTokens, categories: selection.categoryTokens,
                                            webDomains: selection.webDomainTokens, threshold: threshold)
            }
            events[DeviceActivityEvent.Name(label + "." + String(format: "%02d", minute))] = event
        }
        let schedule = DeviceActivitySchedule(intervalStart: DateComponents(hour: 0, minute: 0),
                                              intervalEnd: DateComponents(hour: 23, minute: 59), repeats: true)
        let activity = DeviceActivityName(name)
        center.stopMonitoring([activity])
        LabStore.markStarted(name)
        do {
            try center.startMonitoring(activity, during: schedule, events: events)
            let list = minutes.map(String.init).joined(separator: ",")
            LabLog.add("app", "started \(name): thresholds at \(list) min on \(group.rawValue); includesPastActivity=\(includePast)")
            return "Started. Thresholds at \(list) minutes."
        } catch {
            LabLog.add("app", "could not start \(name): \(error)")
            return "Could not start: \(error.localizedDescription)"
        }
    }

    static func stopAll() {
        center.stopMonitoring(LabNames.all.map { DeviceActivityName($0) })
        LabLog.add("app", "stopped all experiments")
    }

    static var running: [String] {
        center.activities.map(\.rawValue).filter { LabNames.all.contains($0) }.sorted()
    }
}
