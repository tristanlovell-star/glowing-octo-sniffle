import Foundation

/// Saves planned one-off spends to PocketSmith, so every phone signed in with the
/// same developer key sees the same list. Each one is a one-off forecast event in
/// the "Planned one-offs" category (created the first time it's needed).
enum PlannedSync {
    /// How far ahead planned spends are read back.
    static let lookAheadDays = 365

    enum SyncError: LocalizedError {
        case noScenario
        var errorDescription: String? {
            "Couldn't find a PocketSmith account to add the planned spend to."
        }
    }

    /// Adds a new planned spend, or changes `original` into `item`.
    /// `settings` is updated in place (the caller saves it).
    static func save(
        _ item: PlannedSpend,
        replacing original: PlannedSpend?,
        client: PocketSmithClient,
        userID: Int,
        settings: inout SpendSettings
    ) async throws {
        let originalIsLocal = original.map { old in settings.plannedSpends.contains { $0.id == old.id } } ?? false

        // Same day: PocketSmith can change the event where it is.
        if let original, !originalIsLocal, original.day == item.day {
            try await client.updateEvent(id: original.id, amount: -abs(item.amount), note: item.note)
            return
        }

        // New, moved to another day, or still only on this phone: add it, then drop the old one.
        try await create(item, client: client, userID: userID, settings: &settings)
        if let original {
            if originalIsLocal {
                settings.plannedSpends.removeAll { $0.id == original.id }
            } else {
                try await client.deleteEvent(id: original.id)
            }
        }
    }

    static func delete(_ item: PlannedSpend, client: PocketSmithClient, settings: inout SpendSettings) async throws {
        if settings.plannedSpends.contains(where: { $0.id == item.id }) {
            settings.plannedSpends.removeAll { $0.id == item.id }
        } else {
            try await client.deleteEvent(id: item.id)
        }
    }

    /// Moves planned spends an older build kept on this phone into PocketSmith.
    /// Each is removed from `settings` as soon as it has been saved, so a failure
    /// part-way through never uploads the same one twice.
    static func uploadLocal(
        client: PocketSmithClient,
        userID: Int,
        settings: inout SpendSettings,
        today: Day,
        saved: (SpendSettings) -> Void
    ) async throws {
        // Anything long past isn't worth carrying over.
        let stale = settings.plannedSpends.filter { $0.day < today.adding(days: -60) || $0.amount <= 0 }
        if !stale.isEmpty {
            settings.plannedSpends.removeAll { old in stale.contains { $0.id == old.id } }
            saved(settings)
        }
        guard let first = settings.plannedSpends.map(\.day).min(),
              let last = settings.plannedSpends.map(\.day).max() else { return }

        // Never add one that is already there: if an earlier upload reached PocketSmith
        // but the phone didn't hear back, it must not be sent again.
        var existing = try await client.events(userID: userID, from: first, to: last).compactMap(PlannedSpend.init(event:))
        for item in settings.plannedSpends {
            if !existing.contains(where: { isSame($0, item) }) {
                try await create(item, client: client, userID: userID, settings: &settings)
                existing.append(item)
            }
            settings.plannedSpends.removeAll { $0.id == item.id }
            saved(settings)
        }
    }

    /// Same thing on the same day for the same amount, whatever its ID or paid state.
    static func isSame(_ a: PlannedSpend, _ b: PlannedSpend) -> Bool {
        a.day == b.day
            && Int((a.amount * 100).rounded()) == Int((b.amount * 100).rounded())
            && a.title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.title.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    // MARK: - Pieces

    private static func create(
        _ item: PlannedSpend,
        client: PocketSmithClient,
        userID: Int,
        settings: inout SpendSettings
    ) async throws {
        let categoryID = try await categoryID(client: client, userID: userID)
        let remembered = settings.plannedScenarioID
        let scenarioID: Int
        if let remembered {
            scenarioID = remembered
        } else {
            scenarioID = try await findScenario(client: client, userID: userID, settings: settings)
        }
        settings.plannedScenarioID = scenarioID
        do {
            try await client.createEvent(
                scenarioID: scenarioID, categoryID: categoryID, day: item.day, amount: -abs(item.amount), note: item.note
            )
        } catch PocketSmithClient.APIError.http(let code) where remembered != nil && (code == 404 || code == 422) {
            // The remembered scenario may be gone (account closed or re-linked). Look again, once.
            settings.plannedScenarioID = nil
            let fresh = try await findScenario(client: client, userID: userID, settings: settings)
            try await client.createEvent(
                scenarioID: fresh, categoryID: categoryID, day: item.day, amount: -abs(item.amount), note: item.note
            )
            settings.plannedScenarioID = fresh
        }
    }

    /// The "Planned one-offs" category, created if it doesn't exist yet. Looked up
    /// by name every time so both phones always agree on it.
    private static func categoryID(client: PocketSmithClient, userID: Int) async throws -> Int {
        func find(_ categories: [PSCategory]) -> PSCategory? {
            for category in categories {
                if PlannedSpend.isPlanned(category) { return category }
                if let match = find(category.children ?? []) { return match }
            }
            return nil
        }
        if let existing = find(try await client.categories(userID: userID)) { return existing.id }
        return try await client.createCategory(userID: userID, title: PlannedSpend.categoryTitle).id
    }

    /// Planned spends go on the forecast of the account pay lands in, or failing
    /// that the first everyday account.
    private static func findScenario(client: PocketSmithClient, userID: Int, settings: SpendSettings) async throws -> Int {
        let accounts = try await client.transactionAccounts(userID: userID)
        let included = settings.includedAccounts(from: accounts)
        let ordered = accounts.filter { $0.id == settings.payAccountID }
            + accounts.filter { included.contains($0.id) && $0.type == "bank" }
            + accounts.filter { included.contains($0.id) }
            + accounts
        var tried = Set<Int>()
        for parent in ordered.compactMap(\.accountId) where tried.insert(parent).inserted {
            if let scenario = try? await client.account(id: parent).primaryScenario { return scenario.id }
        }
        throw SyncError.noScenario
    }
}
