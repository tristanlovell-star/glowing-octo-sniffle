import Foundation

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
        userID = try c.decodeIfPresent(Int.self, forKey: .userID)
        currencyCode = try c.decodeIfPresent(String.self, forKey: .currencyCode) ?? d.currencyCode
    }

    /// The accounts whose spending counts, given the full account list.
    func includedAccounts(from accounts: [PSTransactionAccount]) -> Set<Int> {
        if let includedAccountIDs { return Set(includedAccountIDs) }
        return Set(accounts.filter { SpendSettings.defaultAccountTypes.contains($0.type ?? "") }.map(\.id))
    }
}
