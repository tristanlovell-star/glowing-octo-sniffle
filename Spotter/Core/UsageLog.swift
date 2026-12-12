import Foundation

/// One call to the AI coach, for the usage summary in Settings.
struct UsageRecord: Codable, Hashable {
    var at: Date
    var feature: String
    var inputTokens: Int
    var outputTokens: Int
    /// True when the call used the key built into the app rather than the user's own.
    var shared: Bool

    /// Rough cost in US dollars at Claude Opus 5.5 list prices ($4 per million tokens in, $20 out).
    var estimatedCost: Double {
        Double(inputTokens) * 4 / 1_000_000 + Double(outputTokens) * 20 / 1_000_000
    }
}

/// Keeps a record of AI usage on this phone, in a small file next to the app's data.
final class UsageLog: @unchecked Sendable {
    static let shared = UsageLog()

    private let lock = NSLock()
    private var records: [UsageRecord] = []
    private let url: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Spotter", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("ai-usage.json")
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([UsageRecord].self, from: data) {
            records = saved
        }
    }

    func add(_ record: UsageRecord) {
        lock.lock()
        defer { lock.unlock() }
        records.append(record)
        // A year is plenty; keeps the file small.
        let cutoff = Date().addingTimeInterval(-366 * 86400)
        records.removeAll { $0.at < cutoff }
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: url, options: .atomic) }
    }

    func all() -> [UsageRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    struct Summary: Hashable {
        struct Row: Identifiable, Hashable {
            var feature: String
            var requests: Int
            var cost: Double
            var id: String { feature }
        }
        var requests = 0
        var inputTokens = 0
        var outputTokens = 0
        var cost = 0.0
        var sharedCost = 0.0
        var rows: [Row] = []
    }

    /// Usage in the calendar month containing `date`.
    static func summarise(_ records: [UsageRecord], month date: Date = Date()) -> Summary {
        let calendar = Calendar.current
        let inMonth = records.filter { calendar.isDate($0.at, equalTo: date, toGranularity: .month) }
        var summary = Summary()
        summary.requests = inMonth.count
        summary.inputTokens = inMonth.map(\.inputTokens).reduce(0, +)
        summary.outputTokens = inMonth.map(\.outputTokens).reduce(0, +)
        summary.cost = inMonth.map(\.estimatedCost).reduce(0, +)
        summary.sharedCost = inMonth.filter(\.shared).map(\.estimatedCost).reduce(0, +)
        var groups: [String: [UsageRecord]] = [:]
        for record in inMonth { groups[record.feature, default: []].append(record) }
        summary.rows = groups.map { feature, group in
            Summary.Row(feature: feature, requests: group.count, cost: group.map(\.estimatedCost).reduce(0, +))
        }
        .sorted { ($0.cost, $1.feature) > ($1.cost, $0.feature) }
        return summary
    }

    func thisMonth() -> Summary { Self.summarise(all()) }
}
