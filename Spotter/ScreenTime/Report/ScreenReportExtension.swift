import DeviceActivity
import ManagedSettings
import SwiftUI

/// Draws the seven-day usage review. It runs inside Apple's privacy sandbox: app names and times
/// are shown on screen here and nowhere else.
@main
struct ScreenReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        ScreenWeekReport { summary in ScreenWeekView(summary: summary) }
    }
}

struct ScreenWeekSummary {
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
}

struct ScreenWeekReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .screenWeek
    let content: (ScreenWeekSummary) -> ScreenWeekView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> ScreenWeekSummary {
        var byApp: [String: ScreenWeekSummary.Row] = [:]
        var days = Set<Date>()
        var summary = ScreenWeekSummary()
        for await device in data {
            for await segment in device.activitySegments {
                let day = Calendar.current.startOfDay(for: segment.dateInterval.start)
                days.insert(day)
                for await category in segment.categories {
                    for await app in category.applications {
                        let name = app.application.localizedDisplayName ?? app.application.bundleIdentifier ?? "Unnamed app"
                        var row = byApp[name] ?? ScreenWeekSummary.Row(id: byApp.count, name: name, total: 0, days: [:])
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
        return summary
    }
}

struct ScreenWeekView: View {
    let summary: ScreenWeekSummary

    var body: some View {
        List {
            Section {
                LabeledContent("All apps, last 7 days", value: Self.text(summary.total))
            }
            Section("Per app, minutes each day") {
                if summary.rows.isEmpty {
                    Text("Nothing to show yet. Check back after a day of use.").foregroundStyle(.secondary)
                }
                ForEach(summary.rows.prefix(40)) { row in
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
