import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            List {
                if let snapshot = model.snapshot, let status = model.status {
                    summary(status)
                    breakdown(status)
                    bills(snapshot, status)
                    categories(snapshot, status)
                    transactions(snapshot)
                    footer(snapshot)
                } else if let snapshot = model.snapshot, !snapshot.hasTarget {
                    ContentUnavailableView(
                        "Set a monthly target",
                        systemImage: "target",
                        description: Text("No pay was found for this month and no fixed target is set. Open Settings to choose one.")
                    )
                } else if model.isLoading {
                    HStack { Spacer(); ProgressView("Loading from PocketSmith…"); Spacer() }
                } else {
                    ContentUnavailableView(
                        "Nothing to show yet",
                        systemImage: "wifi.exclamationmark",
                        description: Text(model.errorMessage ?? "Pull down to refresh.")
                    )
                }
            }
            .navigationTitle("Spend Pace")
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task {
                            await model.unlock()
                            if model.isUnlocked { showingSettings = true }
                        }
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if model.isUnlocked {
                            model.lock()
                        } else {
                            Task { await model.unlock() }
                        }
                    } label: {
                        Label(model.isUnlocked ? "Hide amounts" : "Show amounts",
                              systemImage: model.isUnlocked ? "eye.slash" : "faceid")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }
    }

    // MARK: - Formatting

    private var code: String { model.snapshot?.currencyCode ?? "AUD" }

    /// A dollar amount when unlocked, otherwise its share of the monthly target.
    private func figure(_ amount: Double, of status: SpendStatus, fine: Bool = false) -> String {
        if model.isUnlocked { return SpendFormat.money(amount, code: code) }
        let fraction = status.snapshot.target > 0 ? amount / status.snapshot.target : 0
        return fine ? Percent.fine(fraction) : Percent.whole(fraction)
    }

    // MARK: - Sections

    private func summary(_ status: SpendStatus) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(status.caption)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Label(status.headline, systemImage: status.pace.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(status.pace.color)
                }
                Text(figure(status.snapshot.available, of: status))
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(status.pace == .over ? Color.red : Color.primary)
                    .contentTransition(.numericText())
                if model.isUnlocked {
                    Text("\(status.availableText) of your \(SpendFormat.money(status.snapshot.target, code: code)) target")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                SpendBar(status: status).frame(height: 14).padding(.vertical, 4)
                HStack {
                    VStack(alignment: .leading) {
                        Text(status.daysText).font(.headline)
                        Text("until pay day").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(model.isUnlocked ? SpendFormat.money(status.perDayAmount, code: code) : Percent.fine(status.perDayFraction))
                            .font(.headline)
                        Text("a day").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(status.paceText).font(.headline).foregroundStyle(status.pace.color)
                        Text("the tick on the bar is today").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .padding(.vertical, 6)
        } header: {
            Text(SpendFormat.period(status.snapshot.period))
        } footer: {
            if !model.isUnlocked {
                Text("Showing percentages of your monthly target. Tap the Face ID button to see dollar amounts.")
            }
        }
    }

    private func breakdown(_ status: SpendStatus) -> some View {
        let snapshot = status.snapshot
        return Section("This pay month") {
            row("Monthly target", figure(snapshot.target, of: status), detail: snapshot.period.payDetected ? "Pay landed \(SpendFormat.day(snapshot.period.start))" : "No pay found yet: using the usual pay day")
            row("Forecast bills", "− " + figure(snapshot.billsForecast, of: status), detail: "Set aside from day one")
            row("Spending money for the month", figure(snapshot.discretionaryBudget, of: status))
            row("Spent so far", figure(snapshot.spent, of: status),
                detail: snapshot.pendingCount > 0 ? "Includes \(snapshot.pendingCount) pending (\(figure(snapshot.pendingTotal, of: status)))" : "Bills paid and everyday spending",
                color: Color.primary.opacity(0.55))
            row("Bills still to come", figure(snapshot.billsRemaining, of: status), color: Color.primary.opacity(0.25))
            row("Left to spend", figure(snapshot.available, of: status), color: status.pace.color, bold: true)
        }
    }

    @ViewBuilder
    private func bills(_ snapshot: SpendSnapshot, _ status: SpendStatus) -> some View {
        if !snapshot.bills.isEmpty {
            Section {
                ForEach(snapshot.bills) { bill in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bill.title)
                            Text(billDetail(bill, status)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if bill.remaining > 0.005 {
                            Text(figure(bill.remaining, of: status, fine: true)).monospacedDigit()
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            } header: {
                Text("Forecast bills")
            } footer: {
                Text("Bills are the forecast events in PocketSmith whose category is marked as a bill. The amount shown is what's still being held back for each.")
            }
        }
    }

    private func billDetail(_ bill: SpendSnapshot.BillLine, _ status: SpendStatus) -> String {
        var parts: [String] = []
        if bill.paid > 0.005 { parts.append("\(figure(bill.paid, of: status, fine: true)) paid") }
        parts.append("\(figure(bill.forecast, of: status, fine: true)) forecast")
        if let due = bill.nextDue, bill.remaining > 0.005 {
            parts.append("next \(SpendFormat.day(due))")
        } else if bill.remaining > 0.005 {
            parts.append("due")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func categories(_ snapshot: SpendSnapshot, _ status: SpendStatus) -> some View {
        if !snapshot.categories.isEmpty {
            Section("Where it's gone") {
                ForEach(snapshot.categories.prefix(12)) { category in
                    HStack {
                        Text(category.title).lineLimit(1)
                        if category.isBill {
                            Text("BILL").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(figure(category.spent, of: status, fine: true)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func transactions(_ snapshot: SpendSnapshot) -> some View {
        Section("Latest spending") {
            if model.isUnlocked {
                ForEach(snapshot.recent.prefix(40)) { line in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.payee).lineLimit(1)
                            Text([SpendFormat.day(line.day), line.category ?? "Uncategorised", line.isPending ? "Pending" : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(line.isPending ? Color.orange : Color.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(SpendFormat.money(line.spent, code: code, cents: true))
                            .monospacedDigit()
                            .foregroundStyle(line.spent < 0 ? Color.green : Color.primary)
                    }
                }
            } else {
                Button {
                    Task { await model.unlock() }
                } label: {
                    Label("Unlock to see transactions", systemImage: "faceid")
                }
            }
        }
    }

    private func footer(_ snapshot: SpendSnapshot) -> some View {
        Section {
            if let error = model.errorMessage {
                Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.red).font(.footnote)
            }
            Text("Updated \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened)). PocketSmith's bank feeds decide how soon new and pending transactions appear.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ value: String, detail: String? = nil, color: Color? = nil, bold: Bool = false) -> some View {
        HStack {
            if let color {
                RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(bold ? .semibold : .regular)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(value).fontWeight(bold ? .bold : .regular).monospacedDigit()
        }
    }
}
