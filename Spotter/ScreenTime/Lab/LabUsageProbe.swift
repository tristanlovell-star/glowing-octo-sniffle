import DeviceActivity
import Foundation
import ManagedSettings

/// Question 3: the direct usage reading Apple added in iOS 26.4. Outside the EU this is for
/// development builds only, so it's here to see what the data looks like, not as something to build on.
/// App names and times are returned for showing on screen only; the log gets counts.
enum LabUsageProbe {
    struct Result {
        var summary: String
        var lines: [String] = []
    }

    private actor Tally {
        var devices = 0, segments = 0, apps = 0, withBundleID = 0, pickups = 0
        var total: TimeInterval = 0
        var longest: TimeInterval = 0
        var perApp: [String: TimeInterval] = [:]

        func device() { devices += 1 }
        func segment(pickupsWithoutApp: Int, longestRun: TimeInterval) {
            segments += 1
            pickups += pickupsWithoutApp
            longest = max(longest, longestRun)
        }
        func app(_ name: String, hasBundleID: Bool, seconds: TimeInterval, pickups count: Int) {
            apps += 1
            if hasBundleID { withBundleID += 1 }
            total += seconds
            pickups += count
            perApp[name, default: 0] += seconds
        }
        func result(ended: String) -> Result {
            let summary = "devices=\(devices) dailySegments=\(segments) appRows=\(apps) rowsWithBundleID=\(withBundleID) "
                + "totalMinutes=\(Int(total / 60)) pickups=\(pickups) longestRunMinutes=\(Int(longest / 60)) ended=\(ended)"
            let lines = perApp.sorted { $0.value > $1.value }.prefix(15).map { "\($0.key): \(Int($0.value / 60)) min" }
            return Result(summary: summary, lines: lines)
        }
    }

    @available(iOS 26.4, *)
    static func read(live: Bool) async -> Result {
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: end)) ?? end
        let filter = DeviceActivityFilter(segment: .daily(during: DateInterval(start: start, end: end)))
        let tally = Tally()
        LabLog.add("app", "direct usage read started; policy=\(live ? "live" : "cached")")

        let work = Task { () -> String in
            do {
                for try await data in DeviceActivityData.activityData(filteredBy: filter, using: live ? .live : .cached) {
                    await tally.device()
                    for await segment in data.activitySegments {
                        await tally.segment(pickupsWithoutApp: segment.totalPickupsWithoutApplicationActivity,
                                            longestRun: segment.longestActivity?.duration ?? 0)
                        for await category in segment.categories {
                            for await app in category.applications {
                                let id = app.application.bundleIdentifier
                                await tally.app(app.application.localizedDisplayName ?? id ?? "Unnamed app", hasBundleID: id != nil,
                                                seconds: app.totalActivityDuration, pickups: app.numberOfPickups)
                            }
                        }
                    }
                }
                return "finished"
            } catch is CancellationError {
                return "stoppedAfter30s"
            } catch {
                return "error: \(error)"
            }
        }
        // It isn't documented whether this stream ends by itself, so give it 30 seconds.
        let timer = Task {
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            work.cancel()
        }
        let ended = await work.value
        timer.cancel()
        let result = await tally.result(ended: ended)
        LabLog.add("app", "direct usage read: " + result.summary)
        return result
    }
}
