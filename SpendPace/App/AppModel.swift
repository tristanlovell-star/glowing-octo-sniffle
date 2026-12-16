import LocalAuthentication
import SwiftUI
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
    @Published var isConnected = Store.apiKey != nil
    @Published var snapshot: SpendSnapshot? = Store.snapshot
    @Published var settings = Store.settings
    @Published var isLoading = false
    @Published var errorMessage: String?
    /// True once Face ID has succeeded; reset whenever the app goes to the background.
    @Published private(set) var isUnlocked = false

    // Loaded on demand for the settings screen.
    @Published var accounts: [PSTransactionAccount] = []
    @Published var categories: [PSCategory] = []
    @Published var payCandidates: [PayDetector.Candidate] = []

    var status: SpendStatus? {
        guard let snapshot, snapshot.hasTarget else { return nil }
        return SpendStatus(snapshot)
    }

    // MARK: - Face ID

    /// Asks for Face ID (or Touch ID, or the passcode) before showing dollar amounts.
    func unlock() async {
        guard !isUnlocked else { return }
        let context = LAContext()
        context.localizedCancelTitle = "Keep Hidden"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode on this device at all, so there is nothing to check against.
            isUnlocked = true
            return
        }
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Show dollar amounts")) ?? false
        isUnlocked = ok
    }

    func lock() {
        isUnlocked = false
    }

    // MARK: - Data

    func refresh() async {
        guard isConnected, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await uploadLocalPlanned()
        switch await SnapshotLoader.refresh() {
        case .success(let fresh):
            snapshot = fresh
            errorMessage = nil
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
        settings = Store.settings
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Checks a developer key with PocketSmith, saves it, and pre-fills settings.
    func connect(key: String) async -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        isLoading = true
        defer { isLoading = false }
        let client = PocketSmithClient(apiKey: trimmed)
        do {
            let user = try await client.me()
            var fresh = settings
            fresh.userID = user.id
            if let currency = user.baseCurrencyCode { fresh.currencyCode = currency.uppercased() }

            // Look for a regular monthly salary to use as the pay-day trigger and target.
            let today = Day(Date())
            let credits = (try? await client.transactions(userID: user.id, from: today.adding(days: -100), to: today, creditsOnly: true)) ?? []
            payCandidates = PayDetector.candidates(in: credits, minimumAmount: fresh.payMinimumAmount)
            if fresh.payPayeeMatch.isEmpty, let pay = PayDetector.suggestion(in: credits, minimumAmount: fresh.payMinimumAmount) {
                fresh.payPayeeMatch = pay.payee
                fresh.payAccountID = pay.accountID
                if fresh.fixedTarget <= 0 { fresh.fixedTarget = pay.latestAmount.rounded() }
            }

            Store.apiKey = trimmed
            Store.settings = fresh
            settings = fresh
            errorMessage = nil
            isConnected = true
            isUnlocked = true   // they just typed the key in; let them finish setting up
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        isLoading = false
        await refresh()
        return true
    }

    func disconnect() {
        Store.eraseEverything()
        snapshot = nil
        settings = SpendSettings()
        isConnected = false
        isUnlocked = false
        accounts = []
        categories = []
        payCandidates = []
        WidgetCenter.shared.reloadAllTimelines()
    }

    func save(_ newSettings: SpendSettings) async {
        var merged = newSettings
        merged.userID = settings.userID ?? newSettings.userID
        Store.settings = merged
        settings = merged
        await refresh()
    }

    // MARK: - Planned one-offs (kept in PocketSmith so they are shared)

    /// Adds a planned spend, or changes `original` into `item`, then recalculates.
    func savePlanned(_ item: PlannedSpend, replacing original: PlannedSpend?) async {
        await changePlanned { client, userID, settings in
            try await PlannedSync.save(item, replacing: original, client: client, userID: userID, settings: &settings)
        }
    }

    func deletePlanned(_ item: PlannedSpend) async {
        await changePlanned { client, _, settings in
            try await PlannedSync.delete(item, client: client, settings: &settings)
        }
    }

    private func changePlanned(_ work: (PocketSmithClient, Int, inout SpendSettings) async throws -> Void) async {
        guard let key = Store.apiKey, let userID = settings.userID else {
            errorMessage = "Pull down to refresh, then try again."
            return
        }
        var updated = Store.settings
        var failure: String?
        do {
            try await work(PocketSmithClient(apiKey: key), userID, &updated)
        } catch {
            failure = "Couldn't save that to PocketSmith. \(error.localizedDescription)"
        }
        Store.settings = updated
        settings = updated
        await refresh()
        if let failure { errorMessage = failure }
    }

    /// Planned spends added by an older build live on this phone only. Move them to PocketSmith.
    private func uploadLocalPlanned() async {
        var pending = Store.settings
        guard !pending.plannedSpends.isEmpty, let key = Store.apiKey, let userID = pending.userID else { return }
        try? await PlannedSync.uploadLocal(
            client: PocketSmithClient(apiKey: key), userID: userID, settings: &pending, today: Day(Date())
        ) { Store.settings = $0 }
        Store.settings = pending
        settings = pending
    }

    /// Accounts, categories and likely pay transactions, for the settings pickers.
    func loadSettingsLists() async {
        guard let key = Store.apiKey, let userID = settings.userID else { return }
        let client = PocketSmithClient(apiKey: key)
        let today = Day(Date())
        async let accountsTask = client.transactionAccounts(userID: userID)
        async let categoriesTask = client.categories(userID: userID)
        async let creditsTask = client.transactions(userID: userID, from: today.adding(days: -100), to: today, creditsOnly: true)
        if let loaded = try? await accountsTask { accounts = loaded }
        if let loaded = try? await categoriesTask { categories = loaded }
        if let loaded = try? await creditsTask {
            payCandidates = PayDetector.candidates(in: loaded, minimumAmount: settings.payMinimumAmount)
        }
    }
}
