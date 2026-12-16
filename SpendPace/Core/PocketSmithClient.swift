import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A small client for the PocketSmith API (https://developers.pocketsmith.com).
/// It authenticates with a personal developer key. Everything is read-only except
/// planned one-off spends, which are saved as forecast events so they are shared.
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

    // MARK: - Planned one-offs (the only things this app writes)

    func account(id: Int) async throws -> PSAccount {
        let (data, _) = try await get(URL(string: "\(Self.base)/accounts/\(id)")!)
        return try decode(PSAccount.self, from: data, what: "account")
    }

    func createCategory(userID: Int, title: String) async throws -> PSCategory {
        let url = URL(string: "\(Self.base)/users/\(userID)/categories")!
        let (data, _) = try await send("POST", url, body: ["title": title, "is_bill": false, "is_transfer": false])
        return try decode(PSCategory.self, from: data, what: "category")
    }

    /// Adds a one-off forecast event. `amount` is negative for money going out.
    /// PocketSmith's reply isn't read: any success status means the event exists, and
    /// treating an unexpected reply as a failure would make the caller add it again.
    func createEvent(scenarioID: Int, categoryID: Int, day: Day, amount: Double, note: String) async throws {
        let url = URL(string: "\(Self.base)/scenarios/\(scenarioID)/events")!
        let body: [String: Any] = [
            "category_id": categoryID, "date": day.iso, "amount": amount,
            "repeat_type": "once", "repeat_interval": 1, "note": note,
        ]
        _ = try await send("POST", url, body: body)
    }

    /// Changes the amount and note of one forecast event. PocketSmith can't move an event's date.
    func updateEvent(id: String, amount: Double, note: String) async throws {
        _ = try await send("PUT", Self.eventURL(id), body: ["behaviour": "one", "amount": amount, "note": note])
    }

    func deleteEvent(id: String) async throws {
        var components = URLComponents(url: Self.eventURL(id), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "behaviour", value: "one")]
        do {
            _ = try await send("DELETE", components.url!, body: nil)
        } catch APIError.http(404) {
            // Already removed, most likely from the other phone.
        }
    }

    private static func eventURL(_ id: String) -> URL {
        let safe = id.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
        return URL(string: "\(base)/events/\(safe)")!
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
        try await send("GET", url, body: nil)
    }

    private func send(_ method: String, _ url: URL, body: [String: Any]?) async throws -> (Data, HTTPURLResponse) {
        // Changes can take PocketSmith a while (it recalculates the forecast), so give them longer.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: method == "GET" ? 20 : 60)
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "X-Developer-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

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
        // Bills only need this period, but planned one-offs can be months away.
        let horizon = max(period.end.adding(days: -1), today.adding(days: PlannedSync.lookAheadDays))
        let events = try await client.events(userID: userID, from: period.start, to: horizon)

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
