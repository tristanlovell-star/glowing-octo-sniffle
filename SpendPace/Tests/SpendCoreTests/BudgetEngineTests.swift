import XCTest
@testable import SpendCore

final class BudgetEngineTests: XCTestCase {
    let utc = TimeZone(identifier: "UTC")!

    // Categories
    let groceries = PSCategory(id: 1, title: "Groceries", isTransfer: false, isBill: false, refundBehaviour: "credits_are_refunds")
    let power = PSCategory(id: 2, title: "Power", isTransfer: false, isBill: true, refundBehaviour: "credits_are_refunds")
    let insurance = PSCategory(id: 3, title: "Insurance", isTransfer: false, isBill: true, refundBehaviour: "credits_are_refunds")
    let carInsurance = PSCategory(id: 4, title: "Car Insurance", isTransfer: false, isBill: true, refundBehaviour: "credits_are_refunds", parentId: 3)
    let income = PSCategory(id: 5, title: "Income", isTransfer: false, isBill: true, refundBehaviour: "debits_are_deductions")
    let cardPayments = PSCategory(id: 6, title: "Card Payments", isTransfer: true, isBill: false, refundBehaviour: "credits_are_refunds")
    let rates = PSCategory(id: 7, title: "Rates", isTransfer: false, isBill: true, refundBehaviour: "credits_are_refunds")
    let windfall = PSCategory(id: 8, title: "Car Sale", isTransfer: false, isBill: false, refundBehaviour: nil)

    var tree: [PSCategory] {
        var parent = insurance
        parent.children = [carInsurance]
        return [groceries, power, parent, income, cardPayments, rates, windfall]
    }

    let bank = PSTransactionAccount(id: 10, accountId: 100, name: "Everyday", type: "bank")
    let card = PSTransactionAccount(id: 11, accountId: 101, name: "Card", type: "credits")
    let mortgage = PSTransactionAccount(id: 12, accountId: 102, name: "Home Loan", type: "mortgage")

    private var nextID = 0

    func tx(_ date: String, _ amount: Double, _ payee: String = "Shop", _ category: PSCategory? = nil,
            account: PSTransactionAccount? = nil, pending: Bool = false, transfer: Bool = false) -> PSTransaction {
        nextID += 1
        return PSTransaction(
            id: nextID, payee: payee, date: date, amount: amount, isTransfer: transfer,
            status: pending ? "pending" : "posted", category: category, transactionAccount: account ?? card
        )
    }

    func event(_ date: String, _ amount: Double, _ category: PSCategory, account: Int = 101, transfer: Bool = false) -> PSEvent {
        nextID += 1
        return PSEvent(id: "\(nextID)", date: date, amount: amount, isTransfer: transfer, category: category,
                       scenario: PSScenario(id: 1, accountId: account))
    }

    func noon(_ iso: String) -> Date {
        Day(iso: iso)!.start(in: utc).addingTimeInterval(12 * 3600)
    }

    var settings: SpendSettings {
        var s = SpendSettings()
        s.fixedTarget = 10_000
        s.useActualPay = false
        s.payDayOfMonth = 15
        s.payPayeeMatch = "Salary from ACME"
        return s
    }

    func snapshot(today: String, settings: SpendSettings? = nil, transactions: [PSTransaction], events: [PSEvent]) -> SpendSnapshot {
        let settings = settings ?? self.settings
        let now = noon(today)
        let period = PayPeriodCalculator.period(today: Day(now, timeZone: utc), settings: settings, transactions: transactions)
        return BudgetEngine.snapshot(BudgetEngine.Input(
            settings: settings, period: period, transactions: transactions, events: events,
            categories: tree, accounts: [bank, card, mortgage], now: now, timeZone: utc
        ))
    }

    // MARK: - Day

    func testDayMaths() {
        let day = Day(iso: "2026-12-28")!
        XCTAssertEqual(day.adding(days: 5).iso, "2027-01-02")
        XCTAssertEqual(Day(iso: "2026-11-29")!.days(until: Day(iso: "2026-12-15")!), 16)
        XCTAssertEqual(Day.clamped(year: 2027, month: 2, dayOfMonth: 31).iso, "2027-02-28")
        XCTAssertEqual(Day.clamped(year: 2027, month: 0, dayOfMonth: 15).iso, "2026-12-15")
        XCTAssertEqual(Day.clamped(year: 2026, month: 13, dayOfMonth: 15).iso, "2027-01-15")
        XCTAssertNil(Day(iso: "not a date"))
        XCTAssertEqual(Day(iso: "2026-11-29T10:00:00Z")?.iso, "2026-11-29")
    }

    // MARK: - Pay period

    func testPeriodStartsWhenPayActuallyLands() {
        let pay = tx("2026-11-12", 15_000, "Salary from ACME PTY LTD - 123456", income, account: bank)
        let period = PayPeriodCalculator.period(today: Day(iso: "2026-11-29")!, settings: settings, transactions: [pay])
        XCTAssertEqual(period.start.iso, "2026-11-12")
        XCTAssertEqual(period.end.iso, "2026-12-15", "the nominal pay day three days after an early pay is skipped")
        XCTAssertEqual(period.payAmount, 15_000)
        XCTAssertEqual(period.daysRemaining(on: Day(iso: "2026-11-29")!), 16)
    }

    func testPeriodResetsAsSoonAsNextPayLands() {
        let transactions = [
            tx("2026-11-12", 15_000, "Salary from ACME", income, account: bank),
            tx("2026-12-14", 15_100, "Salary from ACME", income, account: bank),
        ]
        let before = PayPeriodCalculator.period(today: Day(iso: "2026-12-13")!, settings: settings, transactions: [transactions[0]])
        XCTAssertEqual(before.start.iso, "2026-11-12")
        XCTAssertEqual(before.daysRemaining(on: Day(iso: "2026-12-13")!), 2)

        let after = PayPeriodCalculator.period(today: Day(iso: "2026-12-14")!, settings: settings, transactions: transactions)
        XCTAssertEqual(after.start.iso, "2026-12-14")
        XCTAssertEqual(after.end.iso, "2027-01-15")
        XCTAssertEqual(after.payAmount, 15_100)
    }

    func testPeriodFallsBackToNominalDayWithoutPay() {
        let period = PayPeriodCalculator.period(today: Day(iso: "2026-12-16")!, settings: settings, transactions: [])
        XCTAssertEqual(period.start.iso, "2026-12-15")
        XCTAssertEqual(period.end.iso, "2027-01-15")
        XCTAssertNil(period.payAmount)
    }

    func testMidMonthBonusDoesNotResetPeriod() {
        let transactions = [
            tx("2026-11-12", 15_000, "Salary from ACME", income, account: bank),
            tx("2026-11-27", 4_000, "Salary from ACME", income, account: bank),
        ]
        let period = PayPeriodCalculator.period(today: Day(iso: "2026-11-29")!, settings: settings, transactions: transactions)
        XCTAssertEqual(period.start.iso, "2026-11-12")
    }

    func testOtherIncomeIsNotPay() {
        var s = settings
        s.payAccountID = bank.id
        let transactions = [
            tx("2026-11-12", 15_000, "Salary from ACME", income, account: bank),
            tx("2026-11-18", 6_500, "Salary from OTHER EMPLOYER", income, account: mortgage),
            tx("2026-11-18", 5_000, "Salary from ACME", income, account: mortgage),
        ]
        let period = PayPeriodCalculator.period(today: Day(iso: "2026-11-20")!, settings: s, transactions: transactions)
        XCTAssertEqual(period.start.iso, "2026-11-12")
    }

    func testPayDetectorPrefersMonthlyIncome() {
        let transactions = [
            tx("2026-09-14", 15_000, "Salary from ACME PTY LTD - 111", income, account: bank),
            tx("2026-10-14", 15_100, "Salary from ACME PTY LTD - 222", income, account: bank),
            tx("2026-11-12", 14_900, "Salary from ACME PTY LTD - 333", income, account: bank),
            tx("2026-10-21", 6_500, "Fortnightly Pay", income, account: mortgage),
            tx("2026-11-04", 6_500, "Fortnightly Pay", income, account: mortgage),
            tx("2026-11-18", 6_500, "Fortnightly Pay", income, account: mortgage),
            tx("2026-11-07", 20_000, "From A Buyer - Car", windfall, account: bank),
            tx("2026-11-18", 5_000, "Card payment", cardPayments, account: card),
        ]
        let best = PayDetector.suggestion(in: transactions, minimumAmount: 1000)
        XCTAssertEqual(best?.payee, "Salary from ACME PTY LTD")
        XCTAssertEqual(best?.accountID, bank.id)
        XCTAssertEqual(best?.latestAmount, 14_900)
        XCTAssertEqual(PayDetector.candidates(in: transactions, minimumAmount: 1000).count, 3, "transfers are never candidates")
    }

    // MARK: - Budget

    func testDayOneShowsTargetLessAllForecastBills() {
        let snap = snapshot(
            today: "2026-11-15",
            transactions: [],
            events: [
                event("2026-11-20", -300, power),
                event("2026-11-16", -72, rates), event("2026-11-23", -72, rates),
                event("2026-12-01", -500, groceries),          // a budget, not a bill
                event("2026-12-15", 15_000, income),           // next pay
                event("2026-11-18", -2000, cardPayments, transfer: true),
                event("2026-12-15", -72, rates),               // belongs to the next period
            ]
        )
        XCTAssertEqual(snap.period.start.iso, "2026-11-15")
        XCTAssertEqual(snap.billsForecast, 444, accuracy: 0.001)
        XCTAssertEqual(snap.billsRemaining, 444, accuracy: 0.001)
        XCTAssertEqual(snap.available, 9_556, accuracy: 0.001)
        XCTAssertEqual(snap.discretionaryBudget, 9_556, accuracy: 0.001)

        let status = SpendStatus(snap, at: noon("2026-11-15"), timeZone: utc)
        XCTAssertEqual(status.daysRemaining, 30)
        XCTAssertEqual(Percent.whole(status.availableFraction), "96%")
        XCTAssertEqual(status.pace, .onTrack)
    }

    func testPayingABillDoesNotChangeWhatIsAvailable() {
        let events = [event("2026-11-20", -300, power)]
        let before = snapshot(today: "2026-11-19", transactions: [tx("2026-11-16", -1000, "Shop", groceries)], events: events)
        let after = snapshot(today: "2026-11-21", transactions: [
            tx("2026-11-16", -1000, "Shop", groceries),
            tx("2026-11-20", -300, "Power Co", power),
        ], events: events)
        XCTAssertEqual(before.available, 8_700, accuracy: 0.001)
        XCTAssertEqual(after.available, 8_700, accuracy: 0.001)
        XCTAssertEqual(after.billsRemaining, 0, accuracy: 0.001)
        XCTAssertEqual(after.spent, 1_300, accuracy: 0.001)
    }

    func testBillOverAndUnderForecast() {
        let events = [event("2026-11-20", -300, power)]
        let over = snapshot(today: "2026-11-21", transactions: [tx("2026-11-20", -380, "Power Co", power)], events: events)
        XCTAssertEqual(over.available, 9_620, accuracy: 0.001, "the extra $80 comes out of spending money")

        let under = snapshot(today: "2026-11-21", transactions: [tx("2026-11-20", -250, "Power Co", power)], events: events)
        XCTAssertEqual(under.billsRemaining, 0, accuracy: 0.001, "the bill's date has passed, so the $50 saved is released")
        XCTAssertEqual(under.available, 9_750, accuracy: 0.001)
    }

    func testLateAndRecurringBillsStayReserved() {
        let events = [
            event("2026-11-17", -300, power),                                   // due, nothing paid yet
            event("2026-11-16", -72, rates), event("2026-11-23", -72, rates),
            event("2026-11-30", -72, rates), event("2026-12-07", -72, rates),
        ]
        let snap = snapshot(today: "2026-11-24", transactions: [tx("2026-11-18", -100, "Council", rates)], events: events)
        let byTitle = Dictionary(uniqueKeysWithValues: snap.bills.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["Power"]?.remaining ?? -1, 300, accuracy: 0.001, "an unpaid bill past its date is still owed")
        XCTAssertEqual(byTitle["Rates"]?.remaining ?? -1, 144, accuracy: 0.001, "only the instalments still to come")
        XCTAssertEqual(byTitle["Rates"]?.nextDue?.iso, "2026-11-30")
    }

    func testSubcategoryPaymentCountsTowardsParentBill() {
        let snap = snapshot(
            today: "2026-11-25",
            transactions: [tx("2026-11-17", -102.15, "Insurer", carInsurance)],
            events: [event("2026-11-17", -102.15, insurance)]
        )
        XCTAssertEqual(snap.billsRemaining, 0, accuracy: 0.001)
        XCTAssertEqual(snap.available, 10_000 - 102.15, accuracy: 0.001)
    }

    func testTransfersIncomeRefundsAndPending() {
        let snap = snapshot(
            today: "2026-11-25",
            transactions: [
                tx("2026-11-12", 15_000, "Salary from ACME", income, account: bank),
                tx("2026-11-16", -200, "Supermarket", groceries),
                tx("2026-11-17", 50, "Supermarket refund", groceries),
                tx("2026-11-24", -40, "Cafe", nil, pending: true),
                // Card payment: flagged on the card side, uncategorised on the bank side.
                tx("2026-11-18", 5_000, "PAYMENT - THANK YOU", cardPayments, account: card),
                tx("2026-11-19", -5_000, "From CREDIT CARD CO", nil, account: bank),
                // Not spending: a deposit, a windfall, and anything in an account that doesn't count.
                tx("2026-11-18", 1_470, "From A Builder", nil, account: bank),
                tx("2026-11-20", 20_000, "From A Buyer", windfall, account: bank),
                tx("2026-11-13", -3_900, "Interest Charged", nil, account: mortgage),
                // Before the period started.
                tx("2026-11-10", -999, "Old purchase", groceries),
            ],
            events: []
        )
        XCTAssertEqual(snap.period.start.iso, "2026-11-12")
        XCTAssertEqual(snap.spent, 190, accuracy: 0.001)
        XCTAssertEqual(snap.pendingTotal, 40, accuracy: 0.001)
        XCTAssertEqual(snap.pendingCount, 1)
        XCTAssertEqual(snap.recent.count, 3)
        XCTAssertEqual(snap.recent.first?.payee, "Cafe")
    }

    func testCoincidentalAmountIsNotTreatedAsTransfer() {
        let snap = snapshot(
            today: "2026-11-25",
            transactions: [
                tx("2026-11-18", 500, "PAYMENT - THANK YOU", cardPayments, account: card),
                tx("2026-11-19", -500, "Furniture", groceries, account: bank),   // categorised, so real spending
                tx("2026-11-19", -500, "Mystery", nil, account: card),          // same account as the transfer
                tx("2026-11-27", -500, "Late mystery", nil, account: bank),     // too many days apart
            ],
            events: []
        )
        XCTAssertEqual(snap.spent, 1_500, accuracy: 0.001)
    }

    func testExcludedCategoriesAndAccounts() {
        var s = settings
        s.excludedCategoryIDs = [insurance.id]
        s.includedAccountIDs = [card.id]
        let snap = snapshot(
            today: "2026-11-25",
            settings: s,
            transactions: [
                tx("2026-11-17", -100, "Insurer", carInsurance),
                tx("2026-11-17", -60, "Shop", groceries),
                tx("2026-11-17", -70, "Shop", groceries, account: bank),
            ],
            events: [event("2026-11-28", -100, insurance), event("2026-11-28", -300, power, account: 100)]
        )
        XCTAssertEqual(snap.spent, 60, accuracy: 0.001)
        XCTAssertEqual(snap.billsForecast, 0, accuracy: 0.001)
    }

    func testTargetFollowsActualPayWhenAsked() {
        var s = settings
        s.useActualPay = true
        let pay = tx("2026-11-12", 14_955.26, "Salary from ACME", income, account: bank)
        XCTAssertEqual(snapshot(today: "2026-11-20", settings: s, transactions: [pay], events: []).target, 14_955.26)
        XCTAssertEqual(snapshot(today: "2026-11-20", settings: s, transactions: [], events: []).target, 10_000, "falls back to the fixed target")
    }

    // MARK: - Planned one-offs

    func testPlannedSpendIsSetAsideUntilItsDay() {
        var s = settings
        let presents = PlannedSpend(title: "Christmas presents", amount: 1_000, day: Day(iso: "2026-12-05")!)
        let dance = PlannedSpend(title: "Dance fees", amount: 400, day: Day(iso: "2027-01-28")!)   // a later pay month
        s.plannedSpends = [presents, dance]
        let events = [event("2026-11-20", -300, power)]

        let before = snapshot(today: "2026-11-16", settings: s, transactions: [], events: events)
        XCTAssertEqual(before.plannedForecast, 1_000, accuracy: 0.001)
        XCTAssertEqual(before.plannedRemaining, 1_000, accuracy: 0.001)
        XCTAssertEqual(before.available, 8_700, accuracy: 0.001)
        XCTAssertEqual(before.discretionaryBudget, 8_700, accuracy: 0.001)
        XCTAssertEqual(before.planned.map(\.title), ["Christmas presents"])

        // Still held on the day itself; released the day after, when the real purchase is in "spent".
        let onTheDay = snapshot(today: "2026-12-05", settings: s, transactions: [], events: events)
        XCTAssertEqual(onTheDay.plannedRemaining, 1_000, accuracy: 0.001)
        let after = snapshot(today: "2026-12-06", settings: s, transactions: [tx("2026-12-05", -950, "Toy shop", groceries)], events: events)
        XCTAssertEqual(after.plannedRemaining, 0, accuracy: 0.001)
        XCTAssertEqual(after.spent, 950, accuracy: 0.001)
        XCTAssertEqual(after.discretionaryBudget, 8_700, accuracy: 0.001, "pace still treats it as planned")

        // Ticked off early: no longer held, so an early payment isn't counted twice.
        s.plannedSpends[0].isDone = true
        let done = snapshot(today: "2026-11-20", settings: s, transactions: [tx("2026-11-19", -1_000, "Toy shop", groceries)], events: events)
        XCTAssertEqual(done.plannedRemaining, 0, accuracy: 0.001)
        XCTAssertEqual(done.available, 8_700, accuracy: 0.001)
    }

    func testPlannedSpendsComeFromPocketSmithEvents() {
        let plannedCategory = PSCategory(id: 9, title: "Planned one-offs", isTransfer: false, isBill: false, refundBehaviour: "credits_are_refunds")
        func plannedEvent(_ id: String, _ date: String, _ amount: Double, _ note: String?) -> PSEvent {
            PSEvent(id: id, date: date, amount: amount, note: note, category: plannedCategory, scenario: PSScenario(id: 1, accountId: 100))
        }
        let events = [
            event("2026-11-20", -300, power),
            plannedEvent("77-1", "2026-12-05", -1_000, "Christmas presents"),
            plannedEvent("78-1", "2026-11-25", -200, "[paid] School camp"),
            plannedEvent("79-1", "2027-01-28", -400, nil),                      // a later pay month
        ]
        // One more that an older build left on this phone and hasn't uploaded yet.
        var s = settings
        s.plannedSpends = [PlannedSpend(id: "local", title: "Car service", amount: 150, day: Day(iso: "2026-12-01")!)]

        let snap = snapshot(today: "2026-11-16", settings: s, transactions: [], events: events)
        XCTAssertEqual(snap.billsForecast, 300, accuracy: 0.001, "planned events are not bills")
        XCTAssertEqual(snap.planned.map(\.title), ["School camp", "Car service", "Christmas presents"])
        XCTAssertEqual(snap.plannedForecast, 1_350, accuracy: 0.001)
        XCTAssertEqual(snap.plannedRemaining, 1_150, accuracy: 0.001, "the paid one is no longer held")
        XCTAssertEqual(snap.available, 8_550, accuracy: 0.001)

        // The app lists everything from this pay month on, with the PocketSmith event ID to edit by.
        XCTAssertEqual(snap.plannedItems.map(\.id), ["78-1", "local", "77-1", "79-1"])
        XCTAssertEqual(snap.plannedItems.last?.title, "Planned spend")
        XCTAssertEqual(snap.plannedItems.last?.amount ?? 0, 400, accuracy: 0.001)
        XCTAssertEqual(snap.plannedItems.first?.isDone, true)

        // What gets written back to PocketSmith.
        XCTAssertEqual(PlannedSpend(title: "Dance fees", amount: 400, day: Day(iso: "2027-01-28")!, isDone: true).note, "[paid] Dance fees")
        XCTAssertNil(PlannedSpend(event: event("2026-11-20", -300, power)))

        // An item still on the phone that is already in PocketSmith must not be uploaded again.
        let local = PlannedSpend(id: "old-uuid", title: "christmas presents ", amount: 1_000, day: Day(iso: "2026-12-05")!)
        XCTAssertTrue(PlannedSync.isSame(local, snap.plannedItems[2]))
        XCTAssertFalse(PlannedSync.isSame(local, snap.plannedItems[0]))
    }

    func testSettingsAndSnapshotsFromOlderBuildsStillLoad() throws {
        let settings = try JSONDecoder().decode(SpendSettings.self, from: Data(#"{"fixedTarget": 5000}"#.utf8))
        XCTAssertEqual(settings.plannedSpends, [])

        // Planned spends saved on the phone by the previous build (IDs were UUIDs).
        let legacy = #"{"plannedSpends": [{"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "title": "Dance", "amount": 400, "day": DAY, "isDone": false}]}"#
            .replacingOccurrences(of: "DAY", with: String(decoding: try JSONEncoder().encode(Day(iso: "2027-01-28")!), as: UTF8.self))
        XCTAssertEqual(try JSONDecoder().decode(SpendSettings.self, from: Data(legacy.utf8)).plannedSpends.first?.title, "Dance")
        XCTAssertEqual(settings.fixedTarget, 5000)

        let snap = snapshot(today: "2026-11-16", transactions: [], events: [])
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snap)) as! [String: Any]
        for key in ["plannedForecast", "plannedRemaining", "planned", "plannedItems"] { object.removeValue(forKey: key) }
        let old = try JSONDecoder().decode(SpendSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old.plannedRemaining, 0)
        XCTAssertEqual(old.available, snap.available, accuracy: 0.001)
    }

    // MARK: - Status

    func testPaceAndOverBudget() {
        // Halfway through a 30-day period with nothing forecast.
        func status(spent: Double) -> SpendStatus {
            let snap = snapshot(today: "2026-11-30", transactions: [tx("2026-11-16", -spent, "Shop", groceries)], events: [])
            return SpendStatus(snap, at: Day(iso: "2026-11-30")!.start(in: utc), timeZone: utc)
        }
        XCTAssertEqual(status(spent: 4_000).pace, .onTrack)
        XCTAssertEqual(status(spent: 4_000).paceText, "10% ahead of pace")
        XCTAssertEqual(status(spent: 5_300).pace, .watch)
        XCTAssertEqual(status(spent: 6_000).pace, .behind)
        XCTAssertEqual(status(spent: 6_000).paceText, "10% behind pace")
        XCTAssertEqual(status(spent: 11_000).pace, .over)
        XCTAssertEqual(status(spent: 11_000).paceText, "Over by 10%")
        XCTAssertEqual(status(spent: 11_000).perDayFraction, 0)

        let onTrack = status(spent: 4_000)
        XCTAssertEqual(onTrack.daysRemaining, 15)
        XCTAssertEqual(onTrack.perDayAmount, 400, accuracy: 0.001)
        XCTAssertEqual(Percent.fine(onTrack.perDayFraction), "4.0%")
        XCTAssertEqual(onTrack.paceMarker, 0.5, accuracy: 0.001)
    }

    func testPercentFormatting() {
        XCTAssertEqual(Percent.whole(0.234), "23%")
        XCTAssertEqual(Percent.whole(-0.071), "−7%")
        XCTAssertEqual(Percent.fine(0.0143), "1.4%")
        XCTAssertEqual(Percent.fine(0.123), "12%")
        XCTAssertEqual(Percent.fine(0), "0.0%")
    }

    // MARK: - API plumbing

    func testDecodesPocketSmithJSON() throws {
        let json = """
        [{"id": 7, "payee": "COLES", "date": "2026-11-28", "amount": -11.5, "amount_in_base_currency": -11.5,
          "is_transfer": false, "status": "pending", "type": "debit",
          "category": {"id": 1, "title": "Groceries", "is_transfer": false, "is_bill": false,
                       "refund_behaviour": "credits_are_refunds", "parent_id": null, "children": []},
          "transaction_account": {"id": 11, "account_id": 101, "name": "Card", "type": "credits", "currency_code": "aud"}}]
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let decoded = try decoder.decode([PSTransaction].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.first?.isPending, true)
        XCTAssertEqual(decoded.first?.category?.creditsAreRefunds, true)
        XCTAssertEqual(decoded.first?.transactionAccount?.accountId, 101)
        XCTAssertEqual(decoded.first?.day?.iso, "2026-11-28")
    }

    func testFollowsLinkHeaderPagination() {
        let link = "<https://api.pocketsmith.com/v2/users/1/transactions?page=1>; rel=\"first\", <https://api.pocketsmith.com/v2/users/1/transactions?page=3>; rel=\"next\""
        XCTAssertEqual(PocketSmithClient.nextPage(from: link)?.absoluteString, "https://api.pocketsmith.com/v2/users/1/transactions?page=3")
        XCTAssertNil(PocketSmithClient.nextPage(from: "<https://example.com?page=1>; rel=\"first\""))
        XCTAssertNil(PocketSmithClient.nextPage(from: nil))
    }
}
