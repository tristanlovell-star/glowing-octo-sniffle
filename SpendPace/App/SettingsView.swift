import SwiftUI

/// Settings sit behind Face ID because they show your target in dollars.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = SpendSettings()
    @State private var confirmingDisconnect = false

    var body: some View {
        NavigationStack {
            Form {
                targetSection
                paySection
                accountsSection
                categoriesSection
                Section {
                    Button("Disconnect PocketSmith", role: .destructive) { confirmingDisconnect = true }
                } footer: {
                    Text("Removes the developer key, your settings and the saved numbers from this iPhone.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let saved = draft
                        dismiss()
                        Task { await model.save(saved) }
                    }
                }
            }
            .confirmationDialog("Disconnect PocketSmith?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) {
                    dismiss()
                    model.disconnect()
                }
            }
            .task {
                draft = model.settings
                await model.loadSettingsLists()
            }
        }
    }

    // MARK: - Target

    private var targetSection: some View {
        Section {
            Toggle("Use my actual pay as the target", isOn: $draft.useActualPay)
            HStack {
                Text(draft.useActualPay ? "If no pay is found" : "Monthly target")
                Spacer()
                TextField("Amount", value: $draft.fixedTarget, format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 140)
            }
        } header: {
            Text("Monthly spend target")
        } footer: {
            Text("This is the 100% the widget measures against. With the switch on, it is whatever pay actually landed this month; otherwise it is the fixed amount.")
        }
    }

    // MARK: - Pay

    private var paySection: some View {
        Section {
            Stepper(value: $draft.payDayOfMonth, in: 1...31) {
                HStack {
                    Text("Pay is due on day")
                    Spacer()
                    Text("\(draft.payDayOfMonth)").foregroundStyle(.secondary)
                }
            }
            ForEach(model.payCandidates.prefix(6)) { candidate in
                Button {
                    draft.payPayeeMatch = candidate.payee
                    draft.payAccountID = candidate.accountID
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.payee).foregroundStyle(Color.primary).lineLimit(1)
                            Text(candidateDetail(candidate)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if isSelected(candidate) {
                            Image(systemName: "checkmark").fontWeight(.semibold)
                        }
                    }
                }
            }
            HStack {
                Text("Payee contains")
                Spacer()
                TextField("Any income", text: $draft.payPayeeMatch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
            }
            if draft.payAccountID != nil {
                Button("Look for pay in any account") { draft.payAccountID = nil }
            }
        } header: {
            Text("Pay day")
        } footer: {
            Text("The month resets the moment a matching pay lands, as long as it's within a week of the due day. Until then the due day is used to count the days left. Pick your salary above, or type part of its payee.")
        }
    }

    private func isSelected(_ candidate: PayDetector.Candidate) -> Bool {
        !draft.payPayeeMatch.isEmpty
            && candidate.payee.localizedCaseInsensitiveContains(draft.payPayeeMatch)
            && (draft.payAccountID == nil || draft.payAccountID == candidate.accountID)
    }

    private func candidateDetail(_ candidate: PayDetector.Candidate) -> String {
        var parts = [SpendFormat.money(candidate.latestAmount, code: draft.currencyCode), SpendFormat.day(candidate.latestDay)]
        if let account = candidate.accountName { parts.append(account) }
        if candidate.looksMonthly { parts.append("monthly") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        Section {
            if model.accounts.isEmpty {
                ProgressView()
            }
            ForEach(model.accounts, id: \.id) { account in
                Toggle(isOn: accountBinding(account.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name ?? "Account \(account.id)").lineLimit(1)
                        Text(accountType(account.type)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Accounts that count")
        } footer: {
            Text("Spending and forecast bills are counted in these accounts. Transfers between your accounts, such as paying off a credit card, are never counted.")
        }
    }

    private func accountBinding(_ id: Int) -> Binding<Bool> {
        Binding(
            get: { draft.includedAccounts(from: model.accounts).contains(id) },
            set: { isOn in
                var included = draft.includedAccounts(from: model.accounts)
                if isOn { included.insert(id) } else { included.remove(id) }
                draft.includedAccountIDs = included.sorted()
            }
        )
    }

    private func accountType(_ type: String?) -> String {
        switch type {
        case "bank": return "Bank"
        case "credits": return "Credit card"
        case "cash": return "Cash"
        case "loans": return "Loan"
        case "mortgage": return "Mortgage"
        case "stocks": return "Investments"
        case "property": return "Property"
        case "vehicle": return "Vehicle"
        default: return (type ?? "Other").replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    // MARK: - Categories

    private var categoriesSection: some View {
        Section {
            NavigationLink {
                List(flatCategories, id: \.category.id) { item in
                    Button {
                        toggleCategory(item.category.id)
                    } label: {
                        HStack {
                            Text(item.category.title)
                                .foregroundStyle(Color.primary)
                                .padding(.leading, CGFloat(item.depth) * 16)
                            if item.category.isBill == true {
                                Text("BILL").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if draft.excludedCategoryIDs.contains(item.category.id) {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            }
                        }
                    }
                }
                .navigationTitle("Leave out")
            } label: {
                HStack {
                    Text("Categories to leave out")
                    Spacer()
                    Text(draft.excludedCategoryIDs.isEmpty ? "None" : "\(draft.excludedCategoryIDs.count)")
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("For spending that doesn't come out of the monthly pay, such as a renovation or a holiday paid from savings. Leaving out a category leaves out its subcategories too.")
        }
    }

    private var flatCategories: [(category: PSCategory, depth: Int)] {
        var result: [(category: PSCategory, depth: Int)] = []
        func add(_ categories: [PSCategory], depth: Int) {
            let visible = categories
                .filter { $0.isTransfer != true && !$0.isIncome }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            for category in visible {
                result.append((category: category, depth: depth))
                add(category.children ?? [], depth: depth + 1)
            }
        }
        add(model.categories, depth: 0)
        return result
    }

    private func toggleCategory(_ id: Int) {
        if let index = draft.excludedCategoryIDs.firstIndex(of: id) {
            draft.excludedCategoryIDs.remove(at: index)
        } else {
            draft.excludedCategoryIDs.append(id)
        }
    }
}
