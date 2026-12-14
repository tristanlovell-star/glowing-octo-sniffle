import SwiftUI

/// Add or change one planned one-off spend.
struct PlannedSpendEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var item: PlannedSpend
    let isNew: Bool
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
                    Text("The amount is set aside from the pay month that contains this date, up to and including the day itself. If the spending will be spread over several days, use the last day and lower the amount as you go.")
                }

                if !isNew {
                    Section {
                        Toggle("Already paid", isOn: $item.isDone)
                        Button("Delete", role: .destructive) {
                            let id = item.id
                            dismiss()
                            Task { await model.updatePlanned { $0.removeAll { $0.id == id } } }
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
                        Task {
                            await model.updatePlanned { list in
                                if let index = list.firstIndex(where: { $0.id == saved.id }) {
                                    list[index] = saved
                                } else {
                                    list.append(saved)
                                }
                            }
                        }
                    }
                    .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty || item.amount <= 0)
                }
            }
            .onAppear { date = item.day.start() }
        }
    }
}
