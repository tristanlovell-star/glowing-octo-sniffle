import Foundation

/// One pay cycle: from the day pay landed up to (not including) the next pay day.
struct PayPeriod: Codable, Equatable {
    var start: Day
    /// The next expected pay day. The period covers `start ..< end`.
    var end: Day
    /// The pay transaction that started this period, if one was found.
    var payAmount: Double?

    var payDetected: Bool { payAmount != nil }
    var length: Int { max(1, start.days(until: end)) }

    /// Days left to cover, counting today.
    func daysRemaining(on today: Day) -> Int {
        max(1, today.days(until: end))
    }

    /// How far through the period `now` is, from 0 to 1.
    func elapsedFraction(at now: Date, timeZone: TimeZone = .current) -> Double {
        let from = start.start(in: timeZone)
        let to = end.start(in: timeZone)
        let total = to.timeIntervalSince(from)
        guard total > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(from) / total))
    }
}

enum PayPeriodCalculator {
    /// Pay can land this many days either side of the nominal pay day and still start a period.
    static let tolerance = 7

    static func nominalPayDay(onOrBefore today: Day, dayOfMonth: Int) -> Day {
        let thisMonth = Day.clamped(year: today.year, month: today.month, dayOfMonth: dayOfMonth)
        return thisMonth <= today ? thisMonth : Day.clamped(year: today.year, month: today.month - 1, dayOfMonth: dayOfMonth)
    }

    static func nominalPayDay(after day: Day, dayOfMonth: Int) -> Day {
        let thisMonth = Day.clamped(year: day.year, month: day.month, dayOfMonth: dayOfMonth)
        return thisMonth > day ? thisMonth : Day.clamped(year: day.year, month: day.month + 1, dayOfMonth: dayOfMonth)
    }

    /// The earliest day transactions are needed from to work out the current period.
    static func searchStart(today: Day, settings: SpendSettings) -> Day {
        nominalPayDay(onOrBefore: today, dayOfMonth: settings.payDayOfMonth).adding(days: -tolerance)
    }

    static func isPay(_ transaction: PSTransaction, settings: SpendSettings) -> Bool {
        guard transaction.value >= max(settings.payMinimumAmount, 0.01), !transaction.flaggedTransfer else { return false }
        if let account = settings.payAccountID, transaction.accountID != account { return false }
        let match = settings.payPayeeMatch.trimmingCharacters(in: .whitespaces)
        if match.isEmpty { return transaction.category?.isIncome == true }
        return (transaction.payee ?? "").range(of: match, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The current pay period.
    ///
    /// It starts on the day the latest pay actually landed, as long as that was
    /// within a week of a nominal pay day (so a mid-month bonus or back-pay doesn't
    /// reset the month). If no pay is found, it falls back to the nominal pay day.
    static func period(today: Day, settings: SpendSettings, transactions: [PSTransaction]) -> PayPeriod {
        let dayOfMonth = settings.payDayOfMonth
        let nominalStart = nominalPayDay(onOrBefore: today, dayOfMonth: dayOfMonth)
        let nominalNext = nominalPayDay(after: nominalStart, dayOfMonth: dayOfMonth)
        let earliest = nominalStart.adding(days: -tolerance)

        let pay = transactions
            .compactMap { transaction -> (day: Day, amount: Double)? in
                guard isPay(transaction, settings: settings), let day = transaction.day else { return nil }
                guard day >= earliest, day <= today else { return nil }
                let nearCurrent = day <= nominalStart.adding(days: tolerance)
                let nearNext = day >= nominalNext.adding(days: -tolerance)
                guard nearCurrent || nearNext else { return nil }
                return (day, transaction.value)
            }
            .max { ($0.day, $0.amount) < ($1.day, $1.amount) }

        let start = pay?.day ?? nominalStart
        // Skip a nominal pay day that falls right after an early pay (paid on the 12th, due the 15th).
        let end = nominalPayDay(after: start.adding(days: 2 * tolerance), dayOfMonth: dayOfMonth)
        return PayPeriod(start: start, end: end, payAmount: pay?.amount)
    }
}

/// Finds which regular credit looks like monthly pay, to pre-fill settings.
enum PayDetector {
    struct Candidate: Equatable, Identifiable {
        /// The payee with any trailing reference number removed.
        var payee: String
        var accountID: Int?
        var accountName: String?
        var count: Int
        var latestAmount: Double
        var latestDay: Day
        var looksMonthly: Bool
        var isIncomeCategory: Bool

        var id: String { "\(accountID ?? 0)|\(payee)" }
    }

    /// "Salary from ACME PTY LTD - 6562500298" → "Salary from ACME PTY LTD".
    static func stem(_ payee: String) -> String {
        var text = payee.trimmingCharacters(in: .whitespaces)
        if let dash = text.range(of: " - ", options: .backwards) {
            let tail = text[dash.upperBound...]
            if tail.contains(where: \.isNumber) { text = String(text[..<dash.lowerBound]) }
        }
        while let last = text.last, last.isNumber || last == " " || last == "#" { text.removeLast() }
        return text
    }

    /// Larger credits grouped by payee, most pay-like first.
    static func candidates(in transactions: [PSTransaction], minimumAmount: Double) -> [Candidate] {
        var groups: [String: [PSTransaction]] = [:]
        for transaction in transactions where transaction.value >= minimumAmount && !transaction.flaggedTransfer {
            let name = stem(transaction.payee ?? "")
            guard !name.isEmpty else { continue }
            groups["\(transaction.accountID ?? 0)|\(name.lowercased())", default: []].append(transaction)
        }
        let candidates = groups.values.compactMap { group -> Candidate? in
            let dated = group.compactMap { t in t.day.map { (day: $0, transaction: t) } }.sorted { $0.day < $1.day }
            guard let latest = dated.last else { return nil }
            let gaps = zip(dated, dated.dropFirst()).map { $0.day.days(until: $1.day) }
            return Candidate(
                payee: stem(latest.transaction.payee ?? ""),
                accountID: latest.transaction.accountID,
                accountName: latest.transaction.transactionAccount?.name,
                count: dated.count,
                latestAmount: latest.transaction.value,
                latestDay: latest.day,
                looksMonthly: !gaps.isEmpty && gaps.allSatisfy { (25...36).contains($0) },
                isIncomeCategory: group.contains { $0.category?.isIncome == true }
            )
        }
        func score(_ c: Candidate) -> Int { (c.looksMonthly ? 2 : 0) + (c.isIncomeCategory ? 1 : 0) }
        return candidates.sorted {
            (score($0), $0.latestAmount, $0.payee) > (score($1), $1.latestAmount, $1.payee)
        }
    }

    /// The single best guess, only when it is clearly regular monthly income.
    static func suggestion(in transactions: [PSTransaction], minimumAmount: Double) -> Candidate? {
        candidates(in: transactions, minimumAmount: minimumAmount).first { $0.looksMonthly && $0.isIncomeCategory }
    }
}
