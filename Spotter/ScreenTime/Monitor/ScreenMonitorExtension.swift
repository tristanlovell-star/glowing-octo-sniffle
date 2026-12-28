import DeviceActivity
import Foundation

/// The system starts this when a group's use reaches the next step, or a bedtime begins, whether or
/// not Spotter is running. It has very little memory, so everything it does goes through
/// `ScreenStore.handle`: read the small shared state, apply one event, set the shield, notify.
final class ScreenMonitorExtension: DeviceActivityMonitor {
    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        guard let group = ScreenNames.group(fromActivity: activity.rawValue),
              let minute = ScreenNames.minute(fromEvent: event.rawValue) else { return }
        let sinceRegistered = Date().timeIntervalSince1970 - ScreenStore.registeredAt
        if sinceRegistered < 20 {
            ScreenLog.add("monitor", "catch-up \(group.rawValue) \(minute)")
            ScreenStore.noteUsage(group, minute)
            return
        }
        ScreenLog.add("monitor", "step \(group.rawValue) \(minute)")
        ScreenStore.handle(.usage(group, minute), source: "monitor")
    }

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        ScreenLog.add("monitor", "start \(activity.rawValue)")
        ScreenStore.handle(.tick, source: "monitor")
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        ScreenLog.add("monitor", "end \(activity.rawValue)")
        ScreenStore.handle(.tick, source: "monitor")
    }

    override func intervalWillStartWarning(for activity: DeviceActivityName) {
        super.intervalWillStartWarning(for: activity)
        guard activity.rawValue.hasPrefix("st.bed.") else { return }
        ScreenStore.handle(.bedWarning, source: "monitor")
    }
}
