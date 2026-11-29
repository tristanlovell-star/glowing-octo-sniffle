import Foundation

/// A calendar day with no time or time zone, like PocketSmith's "2026-11-29".
/// All pay-period maths is done in whole days so it can't drift with daylight saving.
struct Day: Hashable, Comparable, Codable, CustomStringConvertible {
    let year: Int
    let month: Int
    let day: Int

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses "YYYY-MM-DD" (anything after the first ten characters is ignored).
    init?(iso: String) {
        let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    /// The calendar day that `date` falls on in `timeZone`.
    init(_ date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Day `dayOfMonth` of the given month, clamped to the month's length (31 → 28 in February).
    /// `month` may run outside 1...12 (0 is December of the previous year, 13 is next January).
    static func clamped(year: Int, month: Int, dayOfMonth: Int) -> Day {
        let index = year * 12 + (month - 1)
        let y = index / 12
        let m = index % 12 + 1
        let first = utc.date(from: DateComponents(year: y, month: m, day: 1)) ?? Date(timeIntervalSince1970: 0)
        let length = utc.range(of: .day, in: .month, for: first)?.count ?? 28
        return Day(year: y, month: m, day: min(max(dayOfMonth, 1), length))
    }

    var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }
    var description: String { iso }

    private var utcDate: Date {
        Day.utc.date(from: DateComponents(year: year, month: month, day: day)) ?? Date(timeIntervalSince1970: 0)
    }

    func adding(days: Int) -> Day {
        let moved = Day.utc.date(byAdding: .day, value: days, to: utcDate) ?? utcDate
        return Day(moved, timeZone: Day.utc.timeZone)
    }

    /// Whole days from this day to `other` (negative if `other` is earlier).
    func days(until other: Day) -> Int {
        Int((other.utcDate.timeIntervalSince(utcDate) / 86_400).rounded())
    }

    /// Midnight at the start of this day in `timeZone`.
    func start(in timeZone: TimeZone = .current) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? utcDate
    }

    static func < (lhs: Day, rhs: Day) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}
