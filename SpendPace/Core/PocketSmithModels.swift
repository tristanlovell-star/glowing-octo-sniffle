import Foundation

// The parts of PocketSmith's API (v2) responses this app reads.
// Decoded with `.convertFromSnakeCase`, so `is_transfer` arrives as `isTransfer`.

struct PSUser: Decodable {
    let id: Int
    let name: String?
    let login: String?
    let baseCurrencyCode: String?
}

struct PSCategory: Decodable {
    let id: Int
    let title: String
    var isTransfer: Bool?
    var isBill: Bool?
    /// "credits_are_refunds" for expense categories, "debits_are_deductions" for income.
    var refundBehaviour: String?
    var parentId: Int?
    var children: [PSCategory]?

    var isIncome: Bool { refundBehaviour == "debits_are_deductions" }
    var creditsAreRefunds: Bool { refundBehaviour == "credits_are_refunds" }
}

struct PSTransactionAccount: Decodable {
    let id: Int
    /// The parent "account" that forecast scenarios hang off.
    var accountId: Int?
    var name: String?
    /// "bank", "credits" (credit cards), "cash", "loans", "mortgage", "stocks", "property", ...
    var type: String?
    var currencyCode: String?
}

struct PSTransaction: Decodable {
    let id: Int
    var payee: String?
    let date: String
    let amount: Double
    var amountInBaseCurrency: Double?
    var isTransfer: Bool?
    /// "pending" or "posted".
    var status: String?
    var category: PSCategory?
    var transactionAccount: PSTransactionAccount?

    var day: Day? { Day(iso: date) }
    /// Positive for money in, negative for money out.
    var value: Double { amountInBaseCurrency ?? amount }
    var isPending: Bool { status == "pending" }
    var accountID: Int? { transactionAccount?.id }
    var flaggedTransfer: Bool { isTransfer == true || category?.isTransfer == true }
}

struct PSScenario: Decodable {
    let id: Int
    var accountId: Int?
}

/// The parent of one or more transaction accounts. Forecast scenarios hang off it.
struct PSAccount: Decodable {
    let id: Int
    var primaryScenario: PSScenario?
}

/// One occurrence of a forecast ("budget") event on the PocketSmith calendar.
struct PSEvent: Decodable {
    let id: String
    let date: String
    let amount: Double
    var amountInBaseCurrency: Double?
    var note: String?
    var isTransfer: Bool?
    var category: PSCategory?
    var scenario: PSScenario?

    var day: Day? { Day(iso: date) }
    var value: Double { amountInBaseCurrency ?? amount }
}
