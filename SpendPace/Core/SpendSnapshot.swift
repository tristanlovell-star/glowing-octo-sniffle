import Foundation

/// The result of one refresh: everything the widget and app show.
/// Holds dollar amounts, so it is only ever stored in the Keychain.
struct SpendSnapshot: Codable, Equatable {
    struct BillLine: Codable, Equatable, Identifiable {
        var id: Int
        var title: String
        /// Total forecast for this bill in the pay period.
        var forecast: Double
        /// What has actually been paid towards it so far.
        var paid: Double
        /// What is still held back for it.
        var remaining: Double
        /// The next forecast date that hasn't passed yet.
        var nextDue: Day?
    }

    struct CategoryLine: Codable, Equatable, Identifiable {
        var id: Int
        var title: String
        var spent: Double
        var isBill: Bool
    }

    struct TransactionLine: Codable, Equatable, Identifiable {
        var id: Int
        var day: Day
        var payee: String
        var category: String?
        /// Positive = money spent, negative = a refund.
        var spent: Double
        var isPending: Bool
    }

    var period: PayPeriod
    /// The monthly spend target: this is "100%".
    var target: Double
    /// Net spending so far this period, bills included, pending included.
    var spent: Double
    /// Every forecast bill in the period, paid or not.
    var billsForecast: Double
    /// Forecast bills that haven't been paid yet.
    var billsRemaining: Double
    var pendingTotal: Double
    var pendingCount: Int
    var bills: [BillLine]
    var categories: [CategoryLine]
    var recent: [TransactionLine]
    var fetchedAt: Date
    var currencyCode: String

    /// What can still be spent without going over the target, after unpaid bills are set aside.
    var available: Double { target - spent - billsRemaining }
    /// What was free to spend on day one: the target less every forecast bill.
    var discretionaryBudget: Double { target - billsForecast }
    var hasTarget: Bool { target > 0 }
}

/// A snapshot read at a particular moment: the day-dependent numbers
/// (days left, pace) change at midnight even when the data hasn't.
struct SpendStatus {
    enum Pace: Equatable {
        case onTrack, watch, behind, over, noTarget
    }

    let snapshot: SpendSnapshot
    let today: Day
    let daysRemaining: Int
    /// How far through the pay period we are, 0...1.
    let elapsed: Double

    init(_ snapshot: SpendSnapshot, at now: Date = Date(), timeZone: TimeZone = .current) {
        self.snapshot = snapshot
        today = Day(now, timeZone: timeZone)
        daysRemaining = snapshot.period.daysRemaining(on: today)
        elapsed = snapshot.period.elapsedFraction(at: now, timeZone: timeZone)
    }

    private func share(_ amount: Double) -> Double {
        snapshot.target > 0 ? amount / snapshot.target : 0
    }

    // Everything below is a fraction of the monthly target, so the widget never needs a dollar figure.
    var availableFraction: Double { share(snapshot.available) }
    var spentFraction: Double { share(snapshot.spent) }
    var billsFraction: Double { share(snapshot.billsRemaining) }
    var billsForecastFraction: Double { share(snapshot.billsForecast) }
    var discretionaryFraction: Double { share(snapshot.discretionaryBudget) }
    var pendingFraction: Double { share(snapshot.pendingTotal) }
    var perDayAmount: Double { max(0, snapshot.available) / Double(daysRemaining) }
    var perDayFraction: Double { share(perDayAmount) }

    /// What should still be available right now if the day-one amount were spent evenly.
    var idealAvailable: Double { snapshot.discretionaryBudget * (1 - elapsed) }
    /// Ahead of (+) or behind (−) an even pace, as a fraction of the target.
    var paceDelta: Double { share(snapshot.available - idealAvailable) }
    /// Where the bar's filled part should have reached by now, 0...1.
    var paceMarker: Double { min(1, max(0, 1 - share(idealAvailable))) }
    var isPeriodOver: Bool { today >= snapshot.period.end }

    var pace: Pace {
        guard snapshot.hasTarget else { return .noTarget }
        if snapshot.available < 0 { return .over }
        if paceDelta < -0.05 { return .behind }
        if paceDelta < -0.005 { return .watch }
        return .onTrack
    }

    var headline: String {
        switch pace {
        case .onTrack: return "On track"
        case .watch: return "Slow down a little"
        case .behind: return "Spending too fast"
        case .over: return "Over budget"
        case .noTarget: return "Set a target"
        }
    }

    /// e.g. "4% ahead of pace".
    var paceText: String {
        switch pace {
        case .noTarget: return "Set a target"
        case .over: return "Over by \(Percent.whole(-availableFraction))"
        default:
            let points = Int((abs(paceDelta) * 100).rounded())
            if points == 0 { return "Right on pace" }
            return "\(points)% \(paceDelta >= 0 ? "ahead of" : "behind") pace"
        }
    }

    var daysText: String { daysRemaining == 1 ? "1 day" : "\(daysRemaining) days" }
}

/// Percent text with a real minus sign and no locale surprises.
enum Percent {
    /// 0.234 → "23%"
    static func whole(_ fraction: Double) -> String {
        let value = Int((fraction * 100).rounded())
        return value < 0 ? "−\(-value)%" : "\(value)%"
    }

    /// 0.0143 → "1.4%". Drops the decimal at 10% and above.
    static func fine(_ fraction: Double) -> String {
        let value = fraction * 100
        if abs(value) >= 10 { return whole(fraction) }
        let tenths = (abs(value) * 10).rounded() / 10
        let text = String(format: "%.1f%%", tenths)
        return value < 0 && tenths > 0 ? "−" + text : text
    }
}
