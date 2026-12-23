import DeviceActivity
import ManagedSettings
import SwiftUI

/// Runs inside Apple's privacy sandbox and draws the usage review the app embeds. App names and
/// times are only ever shown on screen here. The one thing it tries to write out is a line of
/// counts, to learn whether anything at all can leave this extension (question 6).
@main
struct LabReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        LabWeekReport { summary in LabWeekView(summary: summary) }
    }
}

struct LabWeekSummary {
    struct Row: Identifiable {
        let id: Int
        var name: String
        var total: TimeInterval
        /// Seconds per day, keyed by the day's start.
        var days: [Date: TimeInterval]
    }

    var rows: [Row] = []
    var days: [Date] = []
    var total: TimeInterval = 0
    var devices = 0
}

struct LabWeekReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .labWeek
    let content: (LabWeekSummary) -> LabWeekView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> LabWeekSummary {
        var byApp: [String: LabWeekSummary.Row] = [:]
        var days = Set<Date>()
        var summary = LabWeekSummary()
        for await device in data {
            summary.devices += 1
            for await segment in device.activitySegments {
                let day = Calendar.current.startOfDay(for: segment.dateInterval.start)
                days.insert(day)
                for await category in segment.categories {
                    for await app in category.applications {
                        let name = app.application.localizedDisplayName ?? app.application.bundleIdentifier ?? "Unnamed app"
                        var row = byApp[name] ?? LabWeekSummary.Row(id: byApp.count, name: name, total: 0, days: [:])
                        row.total += app.totalActivityDuration
                        row.days[day, default: 0] += app.totalActivityDuration
                        byApp[name] = row
                        summary.total += app.totalActivityDuration
                    }
                }
            }
        }
        summary.rows = byApp.values.sorted { $0.total > $1.total }
        summary.days = days.sorted()

        // Question 6: can anything leave? Counts only, never names or per-app times.
        LabLog.add("report", "report built: devices=\(summary.devices) days=\(summary.days.count) apps=\(summary.rows.count)")
        LabGroup.defaults.set(Int(summary.total / 60), forKey: "report.totalMinutes")
        LabGroup.defaults.set(Date().timeIntervalSince1970, forKey: "report.writtenAt")
        return summary
    }
}

struct LabWeekView: View {
    let summary: LabWeekSummary

    var body: some View {
        List {
            Section {
                LabeledContent("All apps, 7 days", value: Self.text(summary.total))
                LabeledContent("Devices in the data", value: "\(summary.devices)")
            }
            Section("Per app") {
                if summary.rows.isEmpty {
                    Text("No usage came back.").foregroundStyle(.secondary)
                }
                ForEach(summary.rows.prefix(25)) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(row.name)
                            Spacer()
                            Text(Self.text(row.total)).foregroundStyle(.secondary)
                        }
                        Text(summary.days.map { day in
                            day.formatted(.dateTime.weekday(.narrow)) + " " + String(Int((row.days[day] ?? 0) / 60))
                        }.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    static func text(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}
