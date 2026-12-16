import Foundation

/// A one-off cost you know is coming: roughly how much and roughly when.
/// Its amount is set aside from spending money until the day arrives or you tick it off.
///
/// Planned spends are kept in PocketSmith so everyone using the same PocketSmith
/// login sees the same list: each is a one-off forecast event in a category
/// called "Planned one-offs", with the title in the event's note.
struct PlannedSpend: Codable, Equatable, Identifiable {
    /// The PocketSmith event's ID, or a made-up one until it has been saved there.
    var id = UUID().uuidString
    var title: String
    /// A rough figure is fine.
    var amount: Double
    /// The day you expect to pay. The amount is held back up to and including this day.
    var day: Day
    /// Ticked off: already paid (so it now shows up in real spending) or no longer happening.
    var isDone = false

    /// The PocketSmith category that marks a forecast event as a planned spend.
    static let categoryTitle = "Planned one-offs"
    /// Put in front of the note once it's ticked off.
    static let paidPrefix = "[paid]"

    static func isPlanned(_ category: PSCategory?) -> Bool {
        category?.title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(categoryTitle) == .orderedSame
    }

    /// The note saved on the PocketSmith event.
    var note: String { isDone ? "\(Self.paidPrefix) \(title)" : title }
}

extension PlannedSpend {
    /// Reads a planned spend back from a PocketSmith forecast event, or nil if the event isn't one.
    init?(event: PSEvent) {
        guard Self.isPlanned(event.category), let day = event.day, abs(event.value) > 0.005 else { return nil }
        var text = (event.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var done = false
        if text.lowercased().hasPrefix(Self.paidPrefix) {
            done = true
            text = String(text.dropFirst(Self.paidPrefix.count)).trimmingCharacters(in: .whitespaces)
        }
        self.init(id: event.id, title: text.isEmpty ? "Planned spend" : text, amount: abs(event.value), day: day, isDone: done)
    }
}

/// Everything you can change in the app's settings. Stored in the Keychain.
struct SpendSettings: Codable, Equatable {
    /// Monthly spend target used when `useActualPay` is off or no pay has been found yet.
    var fixedTarget: Double = 0
    /// Use the pay that actually landed this month as the 100% target.
    var useActualPay: Bool = true
    /// The day of the month pay is due. Pay that lands up to a week either side still counts.
    var payDayOfMonth: Int = 15
    /// Text that appears in the pay transaction's payee, e.g. "Salary from ACME". Not case sensitive.
    var payPayeeMatch: String = ""
    /// The transaction account pay lands in (nil = any).
    var payAccountID: Int?
    /// Credits smaller than this are never treated as pay.
    var payMinimumAmount: Double = 1000
    /// Transaction accounts whose spending counts. nil = everyday accounts (bank, credit card, cash).
    var includedAccountIDs: [Int]?
    /// Categories (and their subcategories) to leave out of spending and bills.
    var excludedCategoryIDs: [Int] = []
    /// Planned spends that haven't reached PocketSmith yet: ones added by an older
    /// build, which kept them on the phone. They are uploaded on the next refresh.
    var plannedSpends: [PlannedSpend] = []
    /// The PocketSmith forecast scenario new planned spends are added to.
    var plannedScenarioID: Int?
    /// Cached PocketSmith user ID, so each refresh needs one less request.
    var userID: Int?
    var currencyCode: String = "AUD"

    static let defaultAccountTypes: Set<String> = ["bank", "credits", "cash"]

    init() {}

    // Decode leniently so settings saved by an older build still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SpendSettings()
        fixedTarget = try c.decodeIfPresent(Double.self, forKey: .fixedTarget) ?? d.fixedTarget
        useActualPay = try c.decodeIfPresent(Bool.self, forKey: .useActualPay) ?? d.useActualPay
        payDayOfMonth = try c.decodeIfPresent(Int.self, forKey: .payDayOfMonth) ?? d.payDayOfMonth
        payPayeeMatch = try c.decodeIfPresent(String.self, forKey: .payPayeeMatch) ?? d.payPayeeMatch
        payAccountID = try c.decodeIfPresent(Int.self, forKey: .payAccountID)
        payMinimumAmount = try c.decodeIfPresent(Double.self, forKey: .payMinimumAmount) ?? d.payMinimumAmount
        includedAccountIDs = try c.decodeIfPresent([Int].self, forKey: .includedAccountIDs)
        excludedCategoryIDs = try c.decodeIfPresent([Int].self, forKey: .excludedCategoryIDs) ?? d.excludedCategoryIDs
        plannedSpends = try c.decodeIfPresent([PlannedSpend].self, forKey: .plannedSpends) ?? d.plannedSpends
        plannedScenarioID = try c.decodeIfPresent(Int.self, forKey: .plannedScenarioID)
        userID = try c.decodeIfPresent(Int.self, forKey: .userID)
        currencyCode = try c.decodeIfPresent(String.self, forKey: .currencyCode) ?? d.currencyCode
    }

    /// The accounts whose spending counts, given the full account list.
    func includedAccounts(from accounts: [PSTransactionAccount]) -> Set<Int> {
        if let includedAccountIDs { return Set(includedAccountIDs) }
        return Set(accounts.filter { SpendSettings.defaultAccountTypes.contains($0.type ?? "") }.map(\.id))
    }
}
