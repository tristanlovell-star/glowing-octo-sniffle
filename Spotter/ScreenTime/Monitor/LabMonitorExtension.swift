import DeviceActivity
import Foundation

/// The system starts this when a lab experiment's time threshold is reached, whether or not Spotter
/// is running. It has very little memory, so it only writes one log line and, for the learning
/// experiment, lifts the lab shield.
final class LabMonitorExtension: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        LabLog.add("monitor", "intervalDidStart \(activity.rawValue)")
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        LabLog.add("monitor", "intervalDidEnd \(activity.rawValue)")
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        let now = Date().timeIntervalSince1970
        let started = LabStore.started(activity.rawValue)
        let last = LabStore.lastCallback(activity.rawValue)
        LabStore.setLastCallback(activity.rawValue, now)

        var line = "threshold \(activity.rawValue) \(event.rawValue)"
        if started > 0 { line += " sinceStart=\(LabLog.span(now - started))" }
        if last > 0 { line += " sinceLastCallback=\(LabLog.span(now - last))" }
        LabLog.add("monitor", line)

        if activity.rawValue == LabNames.learn {
            LabShields.lift()
            LabLog.add("monitor", "shield lifted from the monitor; shieldStillOn=\(LabShields.isOn)")
        }
    }

    override func intervalWillStartWarning(for activity: DeviceActivityName) {
        super.intervalWillStartWarning(for: activity)
        LabLog.add("monitor", "intervalWillStartWarning \(activity.rawValue)")
    }

    override func intervalWillEndWarning(for activity: DeviceActivityName) {
        super.intervalWillEndWarning(for: activity)
        LabLog.add("monitor", "intervalWillEndWarning \(activity.rawValue)")
    }

    override func eventWillReachThresholdWarning(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventWillReachThresholdWarning(event, activity: activity)
        LabLog.add("monitor", "thresholdWarning \(activity.rawValue) \(event.rawValue)")
    }
}
