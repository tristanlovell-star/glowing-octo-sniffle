import SwiftUI

/// Add or change one planned one-off spend.
struct PlannedSpendEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var item: PlannedSpend
    /// The saved item being changed, or nil when adding a new one.
    let original: PlannedSpend?
    private var isNew: Bool { original == nil }
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What it's for", text: $item.title)
                    HStack {
                        Text("Rough cost")
                        Spacer()
                        TextField("Amount", value: $item.amount, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                    }
                    DatePicker("Roughly when", selection: $date, displayedComponents: .date)
                } footer: {
                    Text("The amount is set aside from the pay month that contains this date, up to and including the day itself. If the spending will be spread over several days, use the last day and lower the amount as you go. It's saved to PocketSmith, so it shows on every phone using this PocketSmith login.")
                }

                if !isNew {
                    Section {
                        Toggle("Already paid", isOn: $item.isDone)
                        Button("Delete", role: .destructive) {
                            let doomed = original ?? item
                            dismiss()
                            Task { await model.deletePlanned(doomed) }
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Planned spend" : "Edit planned spend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var saved = item
                        saved.title = saved.title.trimmingCharacters(in: .whitespaces)
                        saved.day = Day(date)
                        dismiss()
                        Task { await model.savePlanned(saved, replacing: original) }
                    }
                    .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty || item.amount <= 0)
                }
            }
            .onAppear { date = item.day.start() }
        }
    }
}
