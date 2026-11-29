import AppIntents
import WidgetKit

struct SpendEntry: TimelineEntry {
    let date: Date
    let snapshot: SpendSnapshot?
    /// Shown instead of numbers when there is nothing to show yet.
    let message: String?
    /// True when the last refresh failed and these are older numbers.
    var isStale = false

    var status: SpendStatus? {
        guard let snapshot, snapshot.hasTarget else { return nil }
        return SpendStatus(snapshot, at: date)
    }

    /// Made-up numbers for the widget gallery. Never your real data.
    static var preview: SpendEntry {
        let today = Day(Date())
        let period = PayPeriod(start: today.adding(days: -12), end: today.adding(days: 18), payAmount: nil)
        let snapshot = SpendSnapshot(
            period: period, target: 100, spent: 34, billsForecast: 28, billsRemaining: 17,
            pendingTotal: 2, pendingCount: 3, bills: [], categories: [], recent: [],
            fetchedAt: Date(), currencyCode: "AUD"
        )
        return SpendEntry(date: Date(), snapshot: snapshot, message: nil)
    }
}

struct SpendProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpendEntry {
        .preview
    }

    func getSnapshot(in context: Context, completion: @escaping (SpendEntry) -> Void) {
        if context.isPreview {
            completion(.preview)
            return
        }
        completion(Self.entry(from: Store.snapshot, failed: false))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SpendEntry>) -> Void) {
        Task {
            let result = await SnapshotLoader.refresh()
            let failed: Bool
            if case .failure = result { failed = true } else { failed = false }
            let entry = Self.entry(from: Store.snapshot, failed: failed)

            // Days left and pace move on at midnight even if no new data arrives,
            // so line up entries for the next two midnights as well.
            var entries = [entry]
            let today = Day(entry.date)
            for offset in 1...2 {
                let midnight = today.adding(days: offset).start()
                entries.append(SpendEntry(date: midnight, snapshot: entry.snapshot, message: entry.message, isStale: entry.isStale))
            }

            // Ask for fresh data every 15 minutes, the most WidgetKit allows in practice.
            // iOS decides when to actually run it (each widget gets a daily budget).
            let minutes: Double = failed ? 5 : 15
            completion(Timeline(entries: entries, policy: .after(entry.date.addingTimeInterval(minutes * 60))))
        }
    }

    private static func entry(from snapshot: SpendSnapshot?, failed: Bool) -> SpendEntry {
        let now = Date()
        guard Store.apiKey != nil else {
            return SpendEntry(date: now, snapshot: nil, message: "Open Spend Pace to connect PocketSmith")
        }
        guard let snapshot else {
            return SpendEntry(date: now, snapshot: nil, message: failed ? "Couldn't reach PocketSmith" : "Loading…")
        }
        guard snapshot.hasTarget else {
            return SpendEntry(date: now, snapshot: snapshot, message: "Open Spend Pace to set your monthly target")
        }
        return SpendEntry(date: now, snapshot: snapshot, message: nil, isStale: failed)
    }
}

/// The refresh button on the Home Screen widget. Running any app intent from a
/// widget makes WidgetKit reload its timeline, which fetches fresh data.
struct RefreshSpendIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Spend Pace"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
