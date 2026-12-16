import Foundation

/// Turns raw PocketSmith data into a `SpendSnapshot`. No networking, no storage:
/// the same inputs always give the same answer, which is what the unit tests check.
enum BudgetEngine {
    struct Input {
        var settings: SpendSettings
        var period: PayPeriod
        /// Transactions from every account, from at least `period.start` to today.
        var transactions: [PSTransaction]
        /// Forecast events from the start of the period onwards. Bills are taken from
        /// those inside the period; planned one-offs can be dated later.
        var events: [PSEvent]
        /// The category tree (top-level categories with their children).
        var categories: [PSCategory]
        var accounts: [PSTransactionAccount]
        var now: Date
        var timeZone: TimeZone = .current
    }

    /// Unflagged transfers are matched to their other half within this many days.
    static let transferPairingDays = 4

    static func snapshot(_ input: Input) -> SpendSnapshot {
        let settings = input.settings
        let period = input.period
        let today = Day(input.now, timeZone: input.timeZone)

        // Which accounts count. Forecast events hang off the parent account, so map those too.
        let accounts = input.accounts
        let included = settings.includedAccounts(from: accounts)
        let countAll = accounts.isEmpty && settings.includedAccountIDs == nil
        let includedParents = Set(accounts.filter { included.contains($0.id) }.compactMap(\.accountId))

        // Category tree → parent lookup, so subcategories can roll up.
        var parentOf: [Int: Int] = [:]
        func walk(_ categories: [PSCategory], parent: Int?) {
            for category in categories {
                if let parent { parentOf[category.id] = parent }
                walk(category.children ?? [], parent: category.id)
            }
        }
        walk(input.categories, parent: nil)

        func lineage(_ category: PSCategory?) -> [Int] {
            guard let category else { return [] }
            var chain = [category.id]
            var next = parentOf[category.id] ?? category.parentId
            while let id = next, !chain.contains(id) {
                chain.append(id)
                next = parentOf[id]
            }
            return chain
        }

        let excluded = Set(settings.excludedCategoryIDs)
        func isExcluded(_ category: PSCategory?) -> Bool {
            !excluded.isEmpty && lineage(category).contains(where: excluded.contains)
        }

        // Transfers. PocketSmith flags most, but one side of a card payment is often
        // left uncategorised ("From AMERICAN EXPRESS"). If an uncategorised transaction
        // is the exact mirror of a flagged transfer in another account a few days
        // either side, it is the other half, not spending.
        var flaggedByCents: [Int: [PSTransaction]] = [:]
        for transaction in input.transactions where transaction.flaggedTransfer {
            flaggedByCents[cents(transaction.value), default: []].append(transaction)
        }
        func isTransfer(_ transaction: PSTransaction) -> Bool {
            if transaction.flaggedTransfer { return true }
            guard transaction.category == nil, let day = transaction.day else { return false }
            return (flaggedByCents[-cents(transaction.value)] ?? []).contains { other in
                guard other.accountID != transaction.accountID, let otherDay = other.day else { return false }
                return abs(day.days(until: otherDay)) <= transferPairingDays
            }
        }

        /// What a transaction adds to spending: positive for a purchase, negative
        /// for a refund, nil if it isn't spending at all (income, transfers, deposits).
        func spend(_ transaction: PSTransaction) -> Double? {
            if isTransfer(transaction) || transaction.category?.isIncome == true { return nil }
            if transaction.value < 0 { return -transaction.value }
            return transaction.category?.creditsAreRefunds == true ? -transaction.value : nil
        }

        // Forecast bills in this period, grouped by category.
        struct Bill {
            var title: String
            var forecast = 0.0
            var past = 0.0
            var future = 0.0
            var nextDue: Day?
            var paid = 0.0
        }
        var bills: [Int: Bill] = [:]
        for event in input.events {
            guard let category = event.category, let day = event.day else { continue }
            guard day >= period.start, day < period.end else { continue }
            guard event.value < 0, event.isTransfer != true, category.isTransfer != true else { continue }
            guard category.isBill == true, !category.isIncome, !isExcluded(category) else { continue }
            guard !PlannedSpend.isPlanned(category) else { continue }
            if let parent = event.scenario?.accountId, !countAll, !includedParents.contains(parent) { continue }
            var bill = bills[category.id] ?? Bill(title: category.title)
            let amount = -event.value
            bill.forecast += amount
            if day > today {
                bill.future += amount
                bill.nextDue = min(bill.nextDue ?? day, day)
            } else {
                bill.past += amount
            }
            bills[category.id] = bill
        }

        // Spending in this period.
        var spent = 0.0
        var pendingTotal = 0.0
        var pendingCount = 0
        var categoryTotals: [Int: SpendSnapshot.CategoryLine] = [:]
        var lines: [SpendSnapshot.TransactionLine] = []
        for transaction in input.transactions {
            guard let day = transaction.day, day >= period.start, day < period.end else { continue }
            if let account = transaction.accountID, !countAll, !included.contains(account) { continue }
            guard !isExcluded(transaction.category), let amount = spend(transaction) else { continue }

            spent += amount
            if transaction.isPending {
                pendingTotal += amount
                pendingCount += 1
            }
            // A payment counts towards a bill if its category, or a parent of it, has a forecast.
            if let billID = lineage(transaction.category).first(where: { bills[$0] != nil }) {
                bills[billID]?.paid += amount
            }
            let categoryID = transaction.category?.id ?? 0
            var line = categoryTotals[categoryID] ?? SpendSnapshot.CategoryLine(
                id: categoryID,
                title: transaction.category?.title ?? "Uncategorised",
                spent: 0,
                isBill: transaction.category?.isBill == true
            )
            line.spent += amount
            categoryTotals[categoryID] = line
            lines.append(SpendSnapshot.TransactionLine(
                id: transaction.id,
                day: day,
                payee: transaction.payee ?? "Unknown",
                category: transaction.category?.title,
                spent: amount,
                isPending: transaction.isPending
            ))
        }

        // What is still held back for each bill. Forecast dates that have passed are
        // treated as settled once anything has been paid (the bill came in under
        // forecast); if nothing has been paid yet, the bill is late and still owed.
        let billLines = bills.map { id, bill -> SpendSnapshot.BillLine in
            let paid = max(0, bill.paid)
            let owed = bill.future + (paid > 0.005 ? 0 : bill.past)
            let remaining = min(max(0, bill.forecast - paid), owed)
            return SpendSnapshot.BillLine(
                id: id, title: bill.title, forecast: bill.forecast,
                paid: bill.paid, remaining: remaining, nextDue: bill.nextDue
            )
        }
        .sorted { ($0.remaining, $0.forecast, $0.title) > ($1.remaining, $1.forecast, $1.title) }

        // Planned one-off costs dated in this period. Each is held back up to and
        // including its day; after that the real transaction is in "spent" instead.
        // They come from PocketSmith (shared), plus any still waiting on this phone to be uploaded.
        let plannedItems = (input.events.compactMap(PlannedSpend.init(event:)) + settings.plannedSpends)
            .filter { $0.day >= period.start && $0.amount > 0 }
            .sorted { ($0.day, $0.title, $0.id) < ($1.day, $1.title, $1.id) }
        let plannedLines = plannedItems
            .filter { $0.day < period.end }
            .map { item in
                SpendSnapshot.PlannedLine(
                    id: item.id, title: item.title, amount: item.amount, day: item.day,
                    remaining: item.isDone || item.day < today ? 0 : item.amount
                )
            }

        let target: Double
        if settings.useActualPay, let pay = period.payAmount, pay > 0 {
            target = pay
        } else {
            target = max(0, settings.fixedTarget)
        }

        return SpendSnapshot(
            period: period,
            target: target,
            spent: spent,
            billsForecast: billLines.reduce(0) { $0 + $1.forecast },
            billsRemaining: billLines.reduce(0) { $0 + $1.remaining },
            plannedForecast: plannedLines.reduce(0) { $0 + $1.amount },
            plannedRemaining: plannedLines.reduce(0) { $0 + $1.remaining },
            pendingTotal: pendingTotal,
            pendingCount: pendingCount,
            bills: billLines,
            planned: plannedLines,
            plannedItems: plannedItems,
            categories: categoryTotals.values.sorted { ($0.spent, $0.title) > ($1.spent, $1.title) },
            recent: Array(lines.sorted { ($0.day, $0.id) > ($1.day, $1.id) }.prefix(60)),
            fetchedAt: input.now,
            currencyCode: settings.currencyCode
        )
    }

    private static func cents(_ value: Double) -> Int {
        Int((value * 100).rounded())
    }
}
