import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A small read-only client for the PocketSmith API (https://developers.pocketsmith.com).
/// It authenticates with a personal developer key and only ever makes GET requests.
struct PocketSmithClient {
    enum APIError: LocalizedError {
        case unauthorized
        case http(Int)
        case network(String)
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .unauthorized: return "PocketSmith didn't accept the developer key."
            case .http(let code): return "PocketSmith returned an error (\(code))."
            case .network(let message): return message
            case .unreadable(let what): return "Couldn't read PocketSmith's reply (\(what))."
            }
        }
    }

    var apiKey: String
    var session: URLSession = .shared

    static let base = "https://api.pocketsmith.com/v2"
    private static let pageSize = 100
    private static let maxPages = 40

    func me() async throws -> PSUser {
        let (data, _) = try await get(URL(string: "\(Self.base)/me")!)
        return try decode(PSUser.self, from: data, what: "user")
    }

    /// Every transaction (posted and pending) between two days, across all accounts.
    func transactions(userID: Int, from: Day, to: Day, creditsOnly: Bool = false) async throws -> [PSTransaction] {
        var query = ["start_date": from.iso, "end_date": to.iso]
        if creditsOnly { query["type"] = "credit" }
        return try await all("users/\(userID)/transactions", query: query, what: "transactions")
    }

    /// Forecast events between two days (inclusive), across all scenarios.
    func events(userID: Int, from: Day, to: Day) async throws -> [PSEvent] {
        try await all("users/\(userID)/events", query: ["start_date": from.iso, "end_date": to.iso], what: "forecast")
    }

    func categories(userID: Int) async throws -> [PSCategory] {
        try await all("users/\(userID)/categories", query: [:], what: "categories")
    }

    func transactionAccounts(userID: Int) async throws -> [PSTransactionAccount] {
        try await all("users/\(userID)/transaction_accounts", query: [:], what: "accounts")
    }

    // MARK: - Plumbing

    /// Fetches every page of a list endpoint by following the `Link: rel="next"` header.
    private func all<T: Decodable>(_ path: String, query: [String: String], what: String) async throws -> [T] {
        var components = URLComponents(string: "\(Self.base)/\(path)")!
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "per_page", value: String(Self.pageSize)))
        components.queryItems = items.sorted { $0.name < $1.name }

        var results: [T] = []
        var next = components.url
        var pages = 0
        while let url = next, pages < Self.maxPages {
            let (data, response) = try await get(url)
            results += try decode([T].self, from: data, what: what)
            next = Self.nextPage(from: response.value(forHTTPHeaderField: "Link"))
            pages += 1
        }
        return results
    }

    /// Pulls the `rel="next"` URL out of a Link header.
    static func nextPage(from link: String?) -> URL? {
        guard let link else { return nil }
        for part in link.split(separator: ",") where part.contains("rel=\"next\"") || part.contains("rel='next'") {
            guard let open = part.firstIndex(of: "<"), let close = part.firstIndex(of: ">"), open < close else { continue }
            return URL(string: String(part[part.index(after: open)..<close]))
        }
        return nil
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data, what: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw APIError.unreadable(what)
        }
    }

    private func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(apiKey, forHTTPHeaderField: "X-Developer-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response): (Data, HTTPURLResponse) = try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let data, let http = response as? HTTPURLResponse {
                    continuation.resume(returning: (data, http))
                } else {
                    continuation.resume(throwing: APIError.network(error?.localizedDescription ?? "No connection to PocketSmith."))
                }
            }.resume()
        }
        switch response.statusCode {
        case 200..<300: return (data, response)
        case 401, 403: throw APIError.unauthorized
        default: throw APIError.http(response.statusCode)
        }
    }
}

/// One full refresh: fetch what's needed and run it through the engine.
enum SpendService {
    static func fetchSnapshot(
        client: PocketSmithClient,
        settings: SpendSettings,
        userID: Int,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) async throws -> SpendSnapshot {
        let today = Day(now, timeZone: timeZone)
        let searchStart = PayPeriodCalculator.searchStart(today: today, settings: settings)

        async let transactionsTask = client.transactions(userID: userID, from: searchStart, to: today)
        async let categoriesTask = client.categories(userID: userID)
        async let accountsTask = client.transactionAccounts(userID: userID)
        let (transactions, categories, accounts) = try await (transactionsTask, categoriesTask, accountsTask)

        let period = PayPeriodCalculator.period(today: today, settings: settings, transactions: transactions)
        let events = try await client.events(userID: userID, from: period.start, to: period.end.adding(days: -1))

        return BudgetEngine.snapshot(BudgetEngine.Input(
            settings: settings,
            period: period,
            transactions: transactions,
            events: events,
            categories: categories,
            accounts: accounts,
            now: now,
            timeZone: timeZone
        ))
    }
}
